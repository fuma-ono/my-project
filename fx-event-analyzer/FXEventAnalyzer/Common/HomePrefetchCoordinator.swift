import Foundation

/// Splashの認証復元直後に`/home`・`/entitlements`を先行して取得し、`HomeViewModel`・
/// `PlanStore`がその結果を一度だけ再利用できるようにする(HQ指示 2026-11-05
/// 「Splash先行通信・Home Cache起動高速化」)。
///
/// ユーザーIDごとに1組のTaskだけを保持する。`consumeHome`/`consumeEntitlements`は、
/// 未消費のTaskがあれば返して消費済みにする(以後は`nil`)。呼び出し元
/// (`HomeViewModel.fetch()`・`PlanStore.load()`)は、`nil`が返れば従来どおり自分で
/// `apiClient.send(...)`を呼ぶ — 先行取得が無い・既に消費済み・ユーザーが違う、の
/// いずれでも安全にフォールバックする(認証復元前・未ログイン・先行取得を使わない
/// 既存の呼び出し元は、このコーディネーターに一切触れないため影響を受けない)。
///
/// Taskそのものはコーディネーターが保持し続ける。消費された後も、Splashが表示時間の
/// 上限(4秒)に達して先に進んだ場合でも、Taskはバックグラウンドで完了まで走り続け、
/// `HomeViewModel`・`PlanStore`が後から結果を受け取れる(この関数自体はTaskを
/// キャンセルしない)。
///
/// `FavoritesStore`/`PlanStore`/`HomeCacheStore`と同じ、`.shared`シングルトン+素の
/// `init()`(テストでは個別インスタンスを作って使う)というこのコードベースの既存
/// パターンに合わせる。
@MainActor
final class HomePrefetchCoordinator {
    static let shared = HomePrefetchCoordinator()

    private struct Prefetch {
        let userID: UUID
        /// `/home`の先行取得に使った`date`・`timezone`(`consumeHome`で、受け取る側の値と比べる)。
        let homeDate: String
        let homeTimezone: String
        let homeTask: Task<HomeResponse, Error>
        let entitlementsTask: Task<EntitlementsResponse, Error>
        var homeConsumed = false
        var entitlementsConsumed = false
        /// `/home`が成功して終わっていれば、その結果(Homeが初回表示で同期的に受け取る用)。
        var homeResponse: HomeResponse?
        /// お気に入り(先頭3件)の先行取得。`/home`が成功し、お気に入りがあるときだけ始まる。
        var favoritesEntries: [FavoritesStore.Entry]?
        var favoritesTask: Task<[HomeFavoriteItem], Never>?
        var favoritesResult: [HomeFavoriteItem]?
        var favoritesConsumed = false
    }

    private var prefetch: Prefetch?

    init() {}

    /// Splashの`authService.currentSession()`が成功して`userID`が分かった直後に呼ぶ
    /// (fire-and-forget — 呼び出し元は返り値の`Task`を、早期終了の判定にだけ使い、
    /// 結果そのものは待たない)。
    ///
    /// 同じユーザーIDで既に開始済みなら、新しいTaskは作らずその既存のTaskを返す
    /// (`SplashViewModel.retry()`からの再呼び出しに対する冪等性 — 二重に`/home`・
    /// `/entitlements`を叩かない)。別のユーザーID(ログイン切り替え)なら、古い
    /// Task・結果への参照は破棄して新しく始める — 前のユーザーの結果を新しい
    /// ユーザーに渡さない(古いTask自体はキャンセルしない。参照を手放すだけ)。
    @discardableResult
    func start(userID: UUID, apiClient: APIClient, now: () -> Date = Date.init) -> Task<HomeResponse, Error> {
        if let prefetch, prefetch.userID == userID {
            return prefetch.homeTask
        }
        DiagnosticsStore.shared.recordPrefetchStarted()
        let homeDate = Self.isoDateFormatter.string(from: now())
        let homeTimezone = TimeZone.current.identifier
        let endpoint = Self.homeEndpoint(date: homeDate, timezone: homeTimezone)
        let homeTask = Task<HomeResponse, Error> {
            // `HomeViewModel.fetch()`と同じ起動診断フックを、実際に通信を始める
            // この時点で呼ぶ — `HomeViewModel`側が後から消費したときに呼び直すと、
            // 通信開始時刻がSplash中の実際の時点ではなく消費時点にずれてしまう。
            await DiagnosticsStore.shared.beginHomeRequest()
            let response: HomeResponse = try await apiClient.send(endpoint)
            // このTaskはMainActorで動く(`start`がMainActor)。完了を観測する側(Splashの進捗)
            // より先に結果を置くので、進捗が終わった時点でHomeは同期的に結果を読める。
            self.recordHome(response, userID: userID)
            return response
        }
        let entitlementsTask = Task<EntitlementsResponse, Error> {
            try await EntitlementsService(apiClient: apiClient).fetchEntitlements(timezone: TimeZone.current.identifier)
        }
        prefetch = Prefetch(
            userID: userID, homeDate: homeDate, homeTimezone: homeTimezone,
            homeTask: homeTask, entitlementsTask: entitlementsTask
        )
        return homeTask
    }

    /// `/home`の先行取得結果を一度だけ返す。2回目以降・別ユーザー・未開始なら`nil`
    /// (呼び出し元は従来どおり自分で取得する)。
    ///
    /// `date`・`timezone`は、呼び出し元がこれから表示・保存に使う値。先行取得に使った値と
    /// 違えば(Splash中に日付が変わった・バックグラウンドから翌日に戻った・端末のタイム
    /// ゾーンが変わった)、別の日の`/home`を今日の最新として出さないよう`nil`を返し、
    /// 先行取得は消費済みにする。
    func consumeHome(for userID: UUID, date: String, timezone: String) -> Task<HomeResponse, Error>? {
        guard var current = prefetch, current.userID == userID, !current.homeConsumed else { return nil }
        current.homeConsumed = true
        prefetch = current
        guard current.homeDate == date, current.homeTimezone == timezone else { return nil }
        return current.homeTask
    }

    /// `/entitlements`の先行取得結果を一度だけ返す。2回目以降・別ユーザー・未開始
    /// なら`nil`。
    func consumeEntitlements(for userID: UUID) -> Task<EntitlementsResponse, Error>? {
        guard var current = prefetch, current.userID == userID, !current.entitlementsConsumed else { return nil }
        current.entitlementsConsumed = true
        prefetch = current
        return current.entitlementsTask
    }

    /// `/home`の先行取得が**成功して既に終わっている**ときだけ、その結果を同期的に返して
    /// 消費済みにする(Homeが初回表示でスピナーを挟まないため)。未完了・失敗・消費済み・
    /// 別ユーザーなら、消費せずに`nil`(呼び出し元は`consumeHome`の非同期経路へ)。日付・
    /// タイムゾーンが違えば、`consumeHome`と同じく消費済みにして`nil`。
    func consumeFinishedHome(for userID: UUID, date: String, timezone: String) -> HomeResponse? {
        guard var current = prefetch, current.userID == userID, !current.homeConsumed,
              let response = current.homeResponse else { return nil }
        current.homeConsumed = true
        prefetch = current
        guard current.homeDate == date, current.homeTimezone == timezone else { return nil }
        return response
    }

    /// Splashの進捗の4つ目のステップ: お気に入り(`entries`、先頭3件まで)を先行して取得する。
    /// 同じユーザー・同じ`entries`で開始済みなら既存のTaskを返す(`retry()`に対する冪等性)。
    /// 結果は完了時に保持し、`consumeFinishedFavorites`で一度だけ同期的に渡せる。
    /// 先行取得が無い(`start`前・別ユーザー)ときは`nil`。
    @discardableResult
    func startFavorites(
        for userID: UUID, entries: [FavoritesStore.Entry], apiClient: APIClient
    ) -> Task<[HomeFavoriteItem], Never>? {
        guard var current = prefetch, current.userID == userID else { return nil }
        let target = Array(entries.prefix(3))
        if let task = current.favoritesTask, current.favoritesEntries == target { return task }
        let task = Task<[HomeFavoriteItem], Never> {
            let items = await FavoriteItemLoader(apiClient: apiClient).load(target)
            self.recordFavorites(items, entries: target, userID: userID)
            return items
        }
        current.favoritesEntries = target
        current.favoritesTask = task
        current.favoritesResult = nil
        current.favoritesConsumed = false
        prefetch = current
        return task
    }

    /// お気に入りの先行取得が終わっていて、`entries`(先頭3件)が取得時と同じときだけ、
    /// 結果を同期的に返して消費済みにする。それ以外は`nil`(Homeは自分で取得する)。
    func consumeFinishedFavorites(for userID: UUID, entries: [FavoritesStore.Entry]) -> [HomeFavoriteItem]? {
        guard var current = prefetch, current.userID == userID, !current.favoritesConsumed,
              let items = current.favoritesResult, current.favoritesEntries == Array(entries.prefix(3)) else { return nil }
        current.favoritesConsumed = true
        prefetch = current
        return items
    }

    private func recordHome(_ response: HomeResponse, userID: UUID) {
        guard var current = prefetch, current.userID == userID else { return }
        current.homeResponse = response
        prefetch = current
    }

    private func recordFavorites(_ items: [HomeFavoriteItem], entries: [FavoritesStore.Entry], userID: UUID) {
        guard var current = prefetch, current.userID == userID, current.favoritesEntries == entries else { return }
        current.favoritesResult = items
        prefetch = current
    }

    /// 進捗表示用: `/entitlements`の先行取得Taskを、消費せずに(完了の観測だけのために)返す。
    func entitlementsTaskForObservation(for userID: UUID) -> Task<EntitlementsResponse, Error>? {
        guard let current = prefetch, current.userID == userID else { return nil }
        return current.entitlementsTask
    }

    /// テスト用・ログアウト時用: 保持している内容を消す(以後`start`は新規として扱う)。
    func reset() {
        prefetch = nil
    }

    private static func homeEndpoint(date: String, timezone: String) -> Endpoint {
        Endpoint(
            path: "home",
            queryItems: [
                URLQueryItem(name: "date", value: date),
                URLQueryItem(name: "timezone", value: timezone),
            ]
        )
    }

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        return formatter
    }()
}

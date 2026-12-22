import Foundation

/// 起動Splashの進捗モデル。Homeの初回表示に必要な通信(実際の取得ステップ)を数え、
/// 1ステップ終わるごとに等しい重みで進捗が進む(HQ指示 2026-12-22「Splashのloadingで
/// ホーム画面の情報取得状況を表示」)。
///
/// ステップ(`Step`)は実際に走る通信と1対1:
/// - `.session`: 認証セッションの復元
/// - `.home`: `/home`の先行取得(`HomePrefetchCoordinator`)
/// - `.entitlements`: `/entitlements`の先行取得(同上)
/// - `.favorites`: お気に入り(最大3件)の個別取得(`/home`の後)
///
/// 失敗したステップも「終わった」として数える(失敗しても残りを進め、Home側の既存の
/// エラー表示・リトライに委ねる)。進捗は単調増加で、全ステップが終わったときだけ100%。
/// `waitUntilFinished(timeout:)`は全ステップ終了か上限(既定60秒)の早い方で返る。
@MainActor
final class LaunchProgress: ObservableObject {
    enum Step: CaseIterable, Hashable {
        case session
        case home
        case entitlements
        /// Home「お気に入り」(先頭3件)の取得。`/home`が成功し、お気に入りがあるときだけ通信する
        /// (無い・`/home`が失敗したときは即座に済み)。
        case favorites
    }

    enum Status: Equatable {
        case connecting
        case fetching(done: Int, total: Int)
        case wakingServer
    }

    @Published private(set) var finishedSteps: Set<Step> = []
    @Published private(set) var failedSteps: Set<Step> = []
    @Published private(set) var isSlow = false
    @Published private(set) var timedOut = false

    let slowThreshold: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private var slowTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    private var started = false

    init(
        slowThreshold: Duration = .seconds(8),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.slowThreshold = slowThreshold
        self.sleep = sleep
    }

    var totalSteps: Int { Step.allCases.count }
    var isFinished: Bool { finishedSteps.count >= totalSteps }

    /// 0...1。完了ステップ数 / 全ステップ数。全ステップ終了まで1にならない。
    var fraction: Double {
        Double(min(finishedSteps.count, totalSteps)) / Double(totalSteps)
    }

    var percent: Int { Int((fraction * 100).rounded()) }

    var status: Status {
        if isSlow && !isFinished { return .wakingServer }
        if finishedSteps.contains(.session) { return .fetching(done: finishedSteps.count, total: totalSteps) }
        return .connecting
    }

    var statusText: String {
        switch status {
        case .connecting: return "サーバーに接続しています…"
        case .fetching(let done, let total): return "データを取得しています… \(done)/\(total)"
        case .wakingServer: return "サーバーを起動しています…(最大1分ほどかかります)"
        }
    }

    /// 計測開始(8秒の遅延ヒントの起点)。2回目以降は何もしない。
    func begin() {
        guard !started else { return }
        started = true
        let threshold = slowThreshold
        let sleep = sleep
        slowTask = Task { [weak self] in
            try? await sleep(threshold)
            guard !Task.isCancelled else { return }
            self?.markSlow()
        }
    }

    /// ステップの完了を記録する(`failed`でも「終わった」として数える)。同じステップの
    /// 2回目以降は無視する(進捗が戻る・二重に進むことはない)。
    func finish(_ step: Step, failed: Bool = false) {
        guard !finishedSteps.contains(step) else { return }
        finishedSteps.insert(step)
        if failed { failedSteps.insert(step) }
        if isFinished { complete() }
    }

    /// 通信が要らない(未ログイン・セッション切れ)とき、残りのステップを済みにする。
    func skipRemaining() {
        for step in Step.allCases { finish(step) }
    }

    /// `task`の完了(成功・失敗どちらでも)を`step`として記録する。`task`自体は
    /// キャンセルしない(Home側が後から結果を受け取る)。
    func observe<T>(_ step: Step, task: Task<T, Error>) {
        Task { [weak self] in
            do {
                _ = try await task.value
                self?.finish(step)
            } catch {
                self?.finish(step, failed: true)
            }
        }
    }

    /// 全ステップ終了、または`timeout`経過のどちらか早い方で返る(上限に達した場合は
    /// `timedOut`が立つ)。
    func waitUntilFinished(timeout: Duration) async {
        if isFinished { return }
        let sleep = sleep
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiter = continuation
            timeoutTask = Task { [weak self] in
                try? await sleep(timeout)
                guard !Task.isCancelled else { return }
                self?.expire()
            }
        }
    }

    private func markSlow() {
        guard !isFinished else { return }
        isSlow = true
    }

    private func expire() {
        guard !isFinished else { return }
        timedOut = true
        resumeWaiter()
    }

    private func complete() {
        slowTask?.cancel()
        isSlow = false
        resumeWaiter()
    }

    private func resumeWaiter() {
        timeoutTask?.cancel()
        timeoutTask = nil
        let continuation = waiter
        waiter = nil
        continuation?.resume()
    }
}

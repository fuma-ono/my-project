import Combine
import Foundation

/// 投稿の流れの段階。
enum CommunityPostFlowStep: Equatable {
    /// アクセス判定・同意の状況を確認中。
    case checking
    /// 同意の状況を確認できなかった(再試行できる)。
    case checkFailed(CommunityTermsFailure)
    /// 投稿できない(招待外・停止・制限・判定の読み込み失敗)。閲覧は続けられる。
    case blocked(CommunityAccessGuidance)
    /// 1. ガイドラインと規約への同意。
    case consent
    /// 2. 表示名の設定。
    case displayName
    /// 3. 投稿の作成(4. 投稿は作成画面の送信)。
    case compose
    /// 同意しなかった(閲覧専用。投稿はできないまま)。
    case declined
}

/// 表示名の画面で起きた失敗(画面にその場で出す。画面は閉じない)。
enum CommunityPostFlowNameFailure: Equatable {
    /// 表示名の保存(PUT /community/me)の失敗(使えない名前を含む)。
    case profile(CommunityMeProfileFailure)
    /// 規約の同意の記録(POST /community/terms/accept)の失敗。
    case terms(CommunityTermsFailure)
}

/// 投稿の流れの結果(呼び出し側 = フィードへ返す)。
enum CommunityPostFlowResult: Equatable {
    /// 公開された。
    case posted(CommunityPost)
    /// 確認中として受け付けられた(公開は確認のあと)。
    case held(CommunityPost)
    /// 同意しなかった(閲覧専用のまま)。
    case declined
    /// 途中で閉じた。
    case cancelled
}

/// 初めての投稿の流れの状態機械。順序(オーナー決定): 1) ガイドライン・規約への同意 → 2) 表示名 → 3) 作成 → 4) 投稿。
///
/// backend の順序の制約: 作者の行は `PUT /community/me`(表示名の保存)で作られ、`POST /community/terms/accept` は
/// 作者の行と最新の規約の版(`latest_terms_version`。PUT / GET の応答にある)が要る。画面の順序は同意が先だが、
/// 同意の画面の「同意する」は端末内の記録だけで、通信は表示名の保存のとき(PUT のあとに続けて accept)に行う。
/// - 同意しない: `.declined`(閲覧専用。投稿はできないまま。通信なし)。
/// - 表示名の保存に失敗: `.displayName` のまま。失敗は `nameFailure` に入り、入力欄のそばに出す。
/// - 保存は成功・同意の記録が失敗: `.displayName` のまま。再試行では PUT を繰り返さず、accept だけやり直す。
/// - 規約が更新された(再同意)ときは同意の画面で直接 accept(表示名は変えない)。失敗は `consentFailure`。
/// - 同意の記録が TERMS_VERSION_MISMATCH(規約がさらに更新された): 最新の版を取り直して `.consent` に戻す。
/// - 完了後はアクセス判定を読み直し、投稿できれば `.compose`(できなければ `.blocked`)。
@MainActor
final class CommunityPostFlowViewModel: ObservableObject {
    @Published private(set) var step: CommunityPostFlowStep = .checking
    /// 表示名の入力。入力が変わると、表示名の画面の失敗の表示は消える。
    @Published var draftName: String = "" {
        didSet { if draftName != oldValue { nameFailure = nil } }
    }
    @Published private(set) var nameFailure: CommunityPostFlowNameFailure?
    @Published private(set) var consentFailure: CommunityTermsFailure?
    /// 通信中(同意の送信・表示名の保存)。
    @Published private(set) var isWorking = false

    private let access: CommunityAccessViewModel
    private let meService: CommunityMeProfileService
    private let termsService: CommunityTermsService
    private var me: CommunityMeProfileResponse?
    private var latestVersion: Int?
    private var needsReconsent = false
    private var hasStarted = false

    init(access: CommunityAccessViewModel, apiClient: APIClient) {
        self.access = access
        self.meService = CommunityMeProfileService(apiClient: apiClient)
        self.termsService = CommunityTermsService(apiClient: apiClient)
    }

    // MARK: - 派生の値

    /// 表示名の検証(前後の空白を除いた 1〜24 文字)。
    var nameValidation: CommunityMeProfileValidation {
        CommunityMeProfileValidation.validate(draftName)
    }

    var nameCounterText: String {
        CommunityMeProfileStrings.counter(CommunityMeProfileValidation.count(of: CommunityMeProfileValidation.trimmed(draftName)))
    }

    /// 表示名の画面のエラー文(長さの超過は入力中から。保存・同意の失敗はその場で)。空欄は押せないだけで文は出さない。
    var nameErrorMessage: String? {
        if case .tooLong = nameValidation { return CommunityMeProfileStrings.tooLongError }
        guard let failure = nameFailure else { return nil }
        switch failure {
        case .profile(let profileFailure): return profileFailure.message
        case .terms(let termsFailure): return CommunityPostFlowText.message(for: termsFailure).text
        }
    }

    var canSaveName: Bool {
        step == .displayName && !isWorking && nameValidation.isValid
    }

    /// 同意の画面のエラー文。
    var consentErrorMessage: String? {
        guard let failure = consentFailure else { return nil }
        return CommunityPostFlowText.message(for: failure).text
    }

    /// 再同意の流れか(規約が更新された。文言の出し分けに使う)。
    var isReconsent: Bool { needsReconsent }

    /// 作者の行が既にあり、今の名前のまま進める(自動の名前を含む)。
    var canKeepCurrentName: Bool { me != nil && step == .displayName && !isWorking }

    // MARK: - 操作

    /// 画面が出たとき 1 回だけ始める(再描画で繰り返さない)。
    func startIfNeeded() async {
        guard !hasStarted else { return }
        hasStarted = true
        await start()
    }

    /// 最初から確認し直す(再試行・同意が要ると言われたとき)。
    func start() async {
        guard !isWorking else { return }
        step = .checking
        nameFailure = nil
        consentFailure = nil
        await access.load()
        if access.canPost {
            step = .compose
            return
        }
        let guidance = access.guidance ?? .unavailable
        if guidance == .termsNotAccepted {
            await checkTerms()
        } else {
            step = .blocked(guidance)
        }
    }

    /// 同意の画面の「同意する」。初回は端末内の記録だけで表示名へ進む。再同意は直接 accept する。
    func agree() async {
        guard step == .consent, !isWorking else { return }
        consentFailure = nil
        guard needsReconsent else {
            step = .displayName
            return
        }
        isWorking = true
        defer { isWorking = false }
        if let failure = await acceptLatest() {
            consentFailure = failure
            if failure == .versionMismatch { await refreshLatestVersion() }
            return
        }
        await finishAfterAccept()
    }

    /// 同意しない。閲覧専用のまま(通信しない)。
    func decline() {
        guard step == .consent, !isWorking else { return }
        step = .declined
    }

    /// 表示名を保存して(必要なら)同意を記録する。
    func saveName() async {
        guard step == .displayName, !isWorking else { return }
        guard case .valid(let name) = nameValidation else { return }
        isWorking = true
        nameFailure = nil
        defer { isWorking = false }
        if me == nil || me?.displayName != name {
            do {
                let updated = try await meService.updateDisplayName(name)
                me = updated
                if let latest = updated.latestTermsVersion { latestVersion = latest }
                draftName = updated.displayName
            } catch {
                nameFailure = .profile(CommunityMeProfileFailure.from(error))
                return
            }
        }
        await acceptAfterName()
    }

    /// 今の名前のまま進む(作者の行が既にあるとき。名前は変えない)。
    func keepCurrentName() async {
        guard canKeepCurrentName, let current = me?.displayName else { return }
        draftName = current
        await saveName()
    }

    // MARK: - 内部

    private func checkTerms() async {
        do {
            apply(try await meService.fetchMe())
        } catch {
            if CommunityMeProfileFailure.from(error) == .profileNotFound {
                apply(nil)
            } else {
                step = .checkFailed(CommunityTermsFailure.from(error))
            }
        }
    }

    private func apply(_ profile: CommunityMeProfileResponse?) {
        me = profile
        let status = CommunityTermsStatus.evaluate(profile)
        latestVersion = status.versionToAccept
        if case .reconsentRequired = status {
            needsReconsent = true
        } else {
            needsReconsent = false
        }
        draftName = profile?.displayName ?? ""
        // 同意済みなのにアクセス判定が未同意と言う(食い違い)ときは、作成へ進める。最終の判断はサーバー。
        step = status.requiresConsent ? .consent : .compose
    }

    private func acceptAfterName() async {
        if let failure = await acceptLatest() {
            if failure == .versionMismatch {
                await refreshLatestVersion()
                consentFailure = failure
                step = .consent
            } else {
                nameFailure = .terms(failure)
            }
            return
        }
        await finishAfterAccept()
    }

    /// 最新の版で同意を記録する。成功なら nil、失敗はその分類。
    private func acceptLatest() async -> CommunityTermsFailure? {
        guard let version = latestVersion else { return .versionUnknown }
        do {
            me = try await termsService.accept(version: version)
            return nil
        } catch {
            return CommunityTermsFailure.from(error)
        }
    }

    private func refreshLatestVersion() async {
        if let fresh = try? await meService.fetchMe() {
            me = fresh
            latestVersion = fresh.latestTermsVersion
        }
    }

    private func finishAfterAccept() async {
        await access.load()
        if access.canPost {
            step = .compose
        } else {
            step = .blocked(access.guidance ?? .unavailable)
        }
    }
}

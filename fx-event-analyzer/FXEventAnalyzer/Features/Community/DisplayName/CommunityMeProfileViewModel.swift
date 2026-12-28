import Combine
import Foundation

/// 表示名の読み込みの状態。
enum CommunityMeProfileLoadState: Equatable {
    case idle
    case loading
    /// 読み込めた(自動生成の名前、または変更済みの名前が入力欄に入っている)。
    case loaded
    /// 作者の行がまだ無い(GET が 404)。入力欄は空。保存すると作られる。
    case noProfileYet
    case failed(CommunityMeProfileFailure)
}

/// 表示名の保存の状態。
enum CommunityMeProfileSaveState: Equatable {
    case idle
    case saving
    case saved
    case failed(CommunityMeProfileFailure)
}

/// 表示名の変更(`GET/PUT /community/me`)。名前の入力・検証・保存の状態機械。
/// 【仮】フェーズ1・I7。画面の最終仕様は未確定のため、状態と判定だけを持つ。
@MainActor
final class CommunityMeProfileViewModel: ObservableObject {
    /// 入力欄の中身。保存の結果の表示(保存済み・失敗)は、入力が変わると消える。
    @Published var draftName: String = "" {
        didSet {
            guard draftName != oldValue else { return }
            switch saveState {
            case .saved, .failed: saveState = .idle
            case .idle, .saving: break
            }
        }
    }
    /// 「ひとこと」の入力欄(80 文字まで。空にして保存すると削除)。表示名と同じく、入力が変わると保存の結果の表示は消える。
    @Published var draftBio: String = "" {
        didSet {
            guard draftBio != oldValue else { return }
            switch saveState {
            case .saved, .failed: saveState = .idle
            case .idle, .saving: break
            }
        }
    }
    @Published private(set) var loadState: CommunityMeProfileLoadState = .idle
    @Published private(set) var saveState: CommunityMeProfileSaveState = .idle
    /// サーバーに保存されている名前。未取得・作者の行が無いときは nil。
    @Published private(set) var savedName: String?
    /// サーバーに保存されているひとこと(無いときは空文字)。
    @Published private(set) var savedBio: String = ""

    private let service: CommunityMeProfileService

    init(apiClient: APIClient) {
        self.service = CommunityMeProfileService(apiClient: apiClient)
    }

    // MARK: - 派生の値

    var validation: CommunityMeProfileValidation {
        CommunityMeProfileValidation.validate(draftName)
    }

    /// 入力欄に出す「9 / 24」。前後の空白を除いた文字数。
    var counterText: String {
        CommunityMeProfileStrings.counter(CommunityMeProfileValidation.count(of: CommunityMeProfileValidation.trimmed(draftName)))
    }

    var bioValidation: CommunityMeProfileBioValidation {
        CommunityMeProfileBioValidation.validate(draftBio)
    }

    var bioCounterText: String {
        CommunityMeProfileStrings.bioCounter(CommunityMeProfileValidation.count(of: CommunityMeProfileValidation.trimmed(draftBio)))
    }

    /// ひとことが保存済みの値から変わっているか(前後の空白を除いて比べる)。
    var isBioChanged: Bool {
        CommunityMeProfileValidation.trimmed(draftBio) != savedBio
    }

    /// 入力欄の下に出すエラー文。長さの超過は入力中から、それ以外は保存の失敗のとき。空欄は保存を押せないだけで文は出さない。
    var errorMessage: String? {
        if case .tooLong = validation { return CommunityMeProfileStrings.tooLongError }
        if case .tooLong = bioValidation { return CommunityMeProfileStrings.bioTooLongError }
        if case .failed(let failure) = saveState {
            if failure == .nameNotAvailable && isBioChanged { return CommunityMeProfileStrings.bioNotAvailableError }
            return failure.message
        }
        return nil
    }

    /// 入力欄を触れる状態か(読み込みの失敗中・読み込み中は触れない)。
    var isEditable: Bool {
        switch loadState {
        case .loaded, .noProfileYet: return saveState != .saving
        case .idle, .loading, .failed: return false
        }
    }

    var canSave: Bool {
        isEditable && validation.isValid && bioValidation.isValid
    }

    /// 「自動の名前のままにする」を出せるか。名前が既にあるとき(= 読み込めたとき)だけ。
    /// 作者の行が無いときは、保存するまで名前が存在しない。
    var canKeepAutoName: Bool {
        loadState == .loaded && saveState != .saving
    }

    // MARK: - 操作

    func load() async {
        guard loadState != .loading else { return }
        loadState = .loading
        do {
            let me = try await service.fetchMe()
            savedName = me.displayName
            draftName = me.displayName
            savedBio = me.bio ?? ""
            draftBio = me.bio ?? ""
            loadState = .loaded
        } catch {
            let failure = CommunityMeProfileFailure.from(error)
            if failure == .profileNotFound {
                savedName = nil
                savedBio = ""
                loadState = .noProfileYet
            } else {
                loadState = .failed(failure)
            }
        }
    }

    /// 保存する。成功したら新しいプロフィールを返す(画面側で閉じる)。名前もひとことも変わっていなければ通信しない(その場合は nil を返し、状態は .saved)。
    /// 変えた項目だけを送る(`display_name` と `bio` はどちらも省略できる。ひとことを空にして保存すると削除)。
    @discardableResult
    func save() async -> CommunityMeProfileResponse? {
        guard canSave, case .valid(let name) = validation, case .valid(let bio) = bioValidation else { return nil }
        let nameChanged = name != savedName
        let bioChanged = bio != savedBio
        if !nameChanged && !bioChanged {
            saveState = .saved
            return nil
        }
        saveState = .saving
        do {
            let updated = try await service.update(CommunityMeProfileUpdate(
                displayName: nameChanged ? name : nil,
                bio: bioChanged ? bio : nil
            ))
            savedName = updated.displayName
            draftName = updated.displayName
            savedBio = updated.bio ?? ""
            draftBio = updated.bio ?? ""
            saveState = .saved
            return updated
        } catch {
            saveState = .failed(CommunityMeProfileFailure.from(error))
            return nil
        }
    }

    /// 読み込みに失敗したあとの再試行。
    func retryLoad() async {
        await load()
    }
}

import Combine
import Foundation

/// 通報シート(s1_12)の送信の状態。理由の選択は `CommunityReportViewModel.selectedReason` が持つ。
enum CommunityReportState: Equatable {
    /// 入力中(理由を選ぶ前・選んだ後、送信前)。
    case idle
    case submitting
    /// 受け付けた(トースト相当の確認を出す)。
    case submitted
    /// すでに通報済み(409 CONFLICT)。二重には送れない。
    case duplicate
    case failed(CommunityModerationFailure)
}

/// 通報シートの状態機械: 未選択 → 選択済み → 送信中 → 送信済み / 重複 / 失敗。
/// 失敗のあとは理由を選び直す・そのまま再送できる(行き止まりにしない)。
@MainActor
final class CommunityReportViewModel: ObservableObject {
    @Published private(set) var state: CommunityReportState = .idle
    @Published private(set) var selectedReason: CommunityReportReason?

    let targetType: CommunityReportTargetType
    let targetId: String

    private let service: CommunityModerationService

    init(service: CommunityModerationService, targetType: CommunityReportTargetType, targetId: String) {
        self.service = service
        self.targetType = targetType
        self.targetId = targetId
    }

    /// 送信できる条件: 理由を選んでいて、送信中・送信済み・重複ではない。
    var canSubmit: Bool {
        guard selectedReason != nil else { return false }
        switch state {
        case .idle, .failed:
            return true
        case .submitting, .submitted, .duplicate:
            return false
        }
    }

    func select(_ reason: CommunityReportReason) {
        switch state {
        case .submitting, .submitted, .duplicate:
            return
        case .idle, .failed:
            selectedReason = reason
            state = .idle
        }
    }

    func submit() async {
        guard canSubmit, let reason = selectedReason else { return }
        state = .submitting
        let request = CommunityReportRequest(targetType: targetType, targetId: targetId, reason: reason, note: nil)
        do {
            try await service.report(request)
            state = .submitted
        } catch {
            let failure = CommunityModerationFailure.from(error)
            if failure == .conflict {
                state = .duplicate
            } else {
                state = .failed(failure)
            }
        }
    }
}

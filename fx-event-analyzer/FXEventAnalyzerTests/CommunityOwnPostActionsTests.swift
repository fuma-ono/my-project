import XCTest
@testable import FXEventAnalyzer

// 自分の投稿の「・・・」メニューの出し分け(編集の 15 分の窓・削除・他人の投稿)。未実行(CI で初めて実行される)。
final class CommunityOwnPostActionsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func post(state: CommunityPostState = .published, isMine: Bool? = true, ageMinutes: Double) -> CommunityPost {
        CommunityPost(
            id: "p1", state: state, kind: .analysis, title: "t", body: "b",
            author: CommunityPostAuthor(id: "u1", handle: nil, displayName: "名前"),
            isMine: isMine, fxPair: nil, event: nil, prediction: nil,
            likeCount: 0, commentCount: 0, saveCount: 0, likedByMe: false, savedByMe: false,
            createdAt: now.addingTimeInterval(-ageMinutes * 60), editedAt: nil, attachments: nil
        )
    }

    func testOwnWithinWindowAllowsEditAndDelete() {
        let actions = CommunityOwnPostActions(post: post(ageMinutes: 5), now: now)
        XCTAssertTrue(actions.showsEdit)
        XCTAssertTrue(actions.isEditEnabled)
        XCTAssertTrue(actions.showsDelete)
        XCTAssertEqual(actions.editTitle, CommunityViewText.menuEdit.text)
    }

    func testOwnAfterWindowDisablesEditKeepsDelete() {
        let actions = CommunityOwnPostActions(post: post(ageMinutes: 16), now: now)
        XCTAssertTrue(actions.showsEdit)
        XCTAssertFalse(actions.isEditEnabled)
        XCTAssertTrue(actions.showsDelete)
        XCTAssertEqual(actions.editTitle, CommunityViewText.menuEditExpired.text)
    }

    func testExactlyFifteenMinutesIsExpired() {
        XCTAssertFalse(CommunityOwnPostActions(post: post(ageMinutes: 15), now: now).isEditEnabled)
    }

    func testOthersPostHasNoOwnActions() {
        let actions = CommunityOwnPostActions(post: post(isMine: false, ageMinutes: 1), now: now)
        XCTAssertFalse(actions.isAvailable)
        XCTAssertFalse(CommunityOwnPostActions(post: post(isMine: nil, ageMinutes: 1), now: now).isAvailable)
    }

    func testHeldOwnPostHasActions() {
        XCTAssertTrue(CommunityOwnPostActions(post: post(state: .held, ageMinutes: 1), now: now).isAvailable)
    }

    func testFramedOwnPostHasNoActions() {
        XCTAssertFalse(CommunityOwnPostActions(post: post(state: .deletedByAuthor, ageMinutes: 1), now: now).isAvailable)
        XCTAssertFalse(CommunityOwnPostActions(post: post(state: .moderated, ageMinutes: 1), now: now).isAvailable)
    }
}

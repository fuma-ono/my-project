import XCTest
@testable import FXEventAnalyzer

// 『みんなの分析』I1 の失敗の分類(CommunityPostsFailure.from)と文言テーブルの単体テスト。未実行(コンパイラ無し)。

final class CommunityPostsFailureTests: XCTestCase {
    /// reason の真理値表(reason の値, 想定する HTTP と code, 分類)。ラッパーありの経路。
    private let reasonRows: [(reason: String, code: APIErrorCode, status: Int, expected: CommunityPostsFailure)] = [
        ("NOT_INVITED", .forbidden, 403, .notInvited),
        ("ACCOUNT_RESTRICTED", .forbidden, 403, .accountRestricted),
        ("TERMS_NOT_ACCEPTED", .forbidden, 403, .termsNotAccepted),
        ("WRITES_PAUSED", .serviceUnavailable, 503, .writesPaused),
        ("WRITE_MODE_UNAVAILABLE", .serviceUnavailable, 503, .writeModeUnavailable),
        ("COOLDOWN", .rateLimited, 429, .cooldown),
        ("DAILY_LIMIT", .rateLimited, 429, .dailyLimit),
        ("EDIT_WINDOW_EXPIRED", .forbidden, 403, .editWindowExpired),
        ("POST_NOT_EDITABLE", .forbidden, 403, .postNotEditable),
        ("FX_PAIR_NOT_FOUND", .validationError, 422, .pairNotFound),
        ("EVENT_NOT_FOUND", .validationError, 422, .eventNotFound),
        ("PREDICTIONS_DISABLED", .validationError, 422, .predictionsDisabled),
        ("PREDICTION_DEADLINE_PASSED", .validationError, 422, .predictionRejected),
        ("PREDICTION_EVENT_NOT_EXACT", .validationError, 422, .predictionRejected),
        ("PREDICTION_DAILY_LIMIT", .rateLimited, 429, .predictionRejected),
        ("PREDICTION_ALREADY_EXISTS", .conflict, 409, .predictionRejected),
        ("FILTER_CONTACT", .validationError, 422, .filterRejected(.contact)),
        ("FILTER_URL", .validationError, 422, .filterRejected(.url)),
        ("FILTER_NG_WORD", .validationError, 422, .filterRejected(.ngWord)),
        ("FILTER_ASSERTION", .validationError, 422, .filterRejected(.assertion)),
        ("FILTER_DUPLICATE", .validationError, 422, .filterRejected(.duplicate)),
        ("FILTER_REJECTED", .validationError, 422, .filterRejected(.other)),
        ("FILTER_SOMETHING_NEW", .validationError, 422, .filterRejected(.other)),
        ("FILTER_UNAVAILABLE", .serviceUnavailable, 503, .filterUnavailable)
    ]

    func testReasonTableWithWrapper() {
        for row in reasonRows {
            let error = CommunityFeedFixtures.wrapped(code: row.code, status: row.status, reason: row.reason)
            XCTAssertEqual(CommunityPostsFailure.from(error), row.expected, row.reason)
        }
    }

    func testReasonWinsOverCodeAndStatus() {
        // reason が COOLDOWN なら、code が何でも cooldown(reason が優先)。
        let error = CommunityFeedFixtures.wrapped(code: .internalError, status: 500, reason: "COOLDOWN")
        XCTAssertEqual(CommunityPostsFailure.from(error), .cooldown)
    }

    func testWriteModeIsCarriedButDoesNotChangeTheClass() {
        let error = CommunityFeedFixtures.wrapped(code: .serviceUnavailable, status: 503, reason: "WRITES_PAUSED", writeMode: "paused_posts")
        XCTAssertEqual(CommunityPostsFailure.from(error), .writesPaused)
    }

    func testUnknownReasonFallsBackToCodeOrStatus() {
        let table: [(APIErrorCode, Int, CommunityPostsFailure)] = [
            (.unauthorized, 401, .loginRequired),
            (.forbidden, 403, .forbidden),
            (.notFound, 404, .notFound),
            (.conflict, 409, .conflict),
            (.validationError, 422, .invalid),
            (.rateLimited, 429, .rateLimited),
            (.internalError, 500, .server),
            (.serviceUnavailable, 503, .server)
        ]
        for (code, status, expected) in table {
            let wrapped = CommunityFeedFixtures.wrapped(code: code, status: status, reason: "SOME_NEW_REASON")
            XCTAssertEqual(CommunityPostsFailure.from(wrapped), expected, "wrapped \(status)")
        }
    }

    func testWithoutWrapperUsesCodeAndStatus() {
        let table: [(APIErrorCode, Int, CommunityPostsFailure)] = [
            (.unauthorized, 401, .loginRequired),
            (.forbidden, 403, .forbidden),
            (.notFound, 404, .notFound),
            (.conflict, 409, .conflict),
            (.validationError, 422, .invalid),
            (.rateLimited, 429, .rateLimited),
            (.internalError, 500, .server),
            (.serviceUnavailable, 503, .server)
        ]
        for (code, status, expected) in table {
            let error = APIError.server(code: code, message: "m", httpStatus: status)
            XCTAssertEqual(CommunityPostsFailure.from(error), expected, "plain \(status)")
        }
    }

    func testUnwrappedAPIErrorWithExplicitReasonArgument() {
        // 呼び出し側が reason を渡す経路(wrapped.underlying と同じ形)。
        let error = APIError.server(code: .rateLimited, message: "m", httpStatus: 429)
        XCTAssertEqual(CommunityPostsFailure.from(error, reason: "DAILY_LIMIT"), .dailyLimit)
        XCTAssertEqual(CommunityPostsFailure.from(error, reason: nil), .rateLimited)
    }

    func testClientSideErrors() {
        XCTAssertEqual(CommunityPostsFailure.from(APIError.notConfigured), .notConfigured)
        XCTAssertEqual(CommunityPostsFailure.from(APIError.transport("x")), .network)
        XCTAssertEqual(CommunityPostsFailure.from(APIError.decoding("x")), .server)
        XCTAssertEqual(CommunityPostsFailure.from(URLError(.notConnectedToInternet)), .network)
    }

    func testUnexpectedStatusUsesTheStatus() {
        XCTAssertEqual(CommunityPostsFailure.from(APIError.unexpectedStatus(401)), .loginRequired)
        XCTAssertEqual(CommunityPostsFailure.from(APIError.unexpectedStatus(429)), .rateLimited)
        XCTAssertEqual(CommunityPostsFailure.from(APIError.unexpectedStatus(502)), .server)
    }

    func testFailureForReasonNilAndUnknown() {
        XCTAssertNil(CommunityPostsFailure.failure(forReason: nil))
        XCTAssertNil(CommunityPostsFailure.failure(forReason: "SOMETHING"))
        XCTAssertNil(CommunityPostsFailure.failure(forReason: "RATE_LIMITED"))
    }
}

final class CommunityFeedTextTests: XCTestCase {
    private let allFailures: [CommunityPostsFailure] = [
        .notConfigured, .loginRequired, .accountRestricted, .notInvited, .termsNotAccepted, .forbidden,
        .writesPaused, .writeModeUnavailable, .cooldown, .dailyLimit, .rateLimited,
        .filterRejected(.contact), .filterRejected(.url), .filterRejected(.ngWord), .filterRejected(.assertion),
        .filterRejected(.duplicate), .filterRejected(.other), .filterUnavailable,
        .editWindowExpired, .postNotEditable, .pairNotFound, .eventNotFound, .predictionsDisabled, .predictionRejected,
        .notFound, .conflict, .invalid, .network, .server
    ]

    func testEveryFailureHasAMessageInTheTable() {
        for failure in allFailures {
            let message = CommunityFeedText.message(for: failure)
            XCTAssertFalse(message.text.isEmpty, "\(failure)")
            XCTAssertTrue(CommunityFeedText.all.contains(message), "\(failure)")
        }
    }

    func testDistinctGuidanceForTheMainWriteFailures() {
        XCTAssertNotEqual(CommunityFeedText.message(for: .cooldown), CommunityFeedText.message(for: .dailyLimit))
        XCTAssertNotEqual(CommunityFeedText.message(for: .termsNotAccepted), CommunityFeedText.message(for: .writesPaused))
        XCTAssertNotEqual(CommunityFeedText.message(for: .notInvited), CommunityFeedText.message(for: .forbidden))
        XCTAssertNotEqual(CommunityFeedText.message(for: .filterRejected(.contact)), CommunityFeedText.message(for: .filterRejected(.url)))
    }

    func testIssueMessagesMentionTheRealLimits() {
        XCTAssertTrue(CommunityFeedText.message(for: .titleTooLong(count: 41)).text.contains("40"))
        XCTAssertTrue(CommunityFeedText.message(for: .bodyTooLong(count: 401)).text.contains("400"))
        XCTAssertFalse(CommunityFeedText.message(for: .titleEmpty).text.isEmpty)
        XCTAssertFalse(CommunityFeedText.message(for: .bodyEmpty).text.isEmpty)
        XCTAssertEqual(CommunityFeedText.counter(count: 9, max: 40), "9 / 40")
    }

    func testNoTeaserWordsAndGatesAreSet() {
        let banned = ["準備中", "近日公開", "Coming Soon", "まもなく"]
        for entry in CommunityFeedText.all {
            for word in banned {
                XCTAssertFalse(entry.text.contains(word), entry.text)
            }
        }
        XCTAssertEqual(CommunityFeedText.held.gate, .c14)
        XCTAssertEqual(CommunityFeedText.errorTermsNotAccepted.gate, .c1)
        XCTAssertEqual(CommunityFeedText.submit.gate, .ungated)
    }
}

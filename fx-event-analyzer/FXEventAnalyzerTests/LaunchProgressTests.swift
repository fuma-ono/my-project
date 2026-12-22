import XCTest
@testable import FXEventAnalyzer

@MainActor
final class LaunchProgressTests: XCTestCase {
    private enum TestError: Error { case boom }

    /// 一度も返らない(キャンセルされたときだけ抜ける)sleep。
    private static let neverSleep: @Sendable (Duration) async throws -> Void = { _ in
        try await Task.sleep(for: .seconds(100_000))
    }

    func testStartsAtZeroAndCountsEqualWeightSteps() {
        let progress = LaunchProgress(sleep: Self.neverSleep)
        XCTAssertEqual(progress.totalSteps, 4)
        XCTAssertEqual(progress.fraction, 0)
        progress.finish(.session)
        XCTAssertEqual(progress.fraction, 0.25, accuracy: 0.0001)
        progress.finish(.home)
        XCTAssertEqual(progress.fraction, 0.5, accuracy: 0.0001)
        progress.finish(.entitlements)
        XCTAssertEqual(progress.fraction, 0.75, accuracy: 0.0001)
        XCTAssertFalse(progress.isFinished)
        progress.finish(.favorites)
        XCTAssertEqual(progress.fraction, 1)
        XCTAssertEqual(progress.percent, 100)
        XCTAssertTrue(progress.isFinished)
    }

    func testNeverGoesBackwardsAndDuplicateFinishIsIgnored() {
        let progress = LaunchProgress(sleep: Self.neverSleep)
        var last = 0.0
        for step in [LaunchProgress.Step.home, .home, .session, .home, .session, .entitlements, .entitlements, .favorites, .favorites] {
            progress.finish(step)
            XCTAssertGreaterThanOrEqual(progress.fraction, last)
            last = progress.fraction
        }
        XCTAssertEqual(progress.fraction, 1)
    }

    func testHundredPercentOnlyWhenAllStepsFinished() {
        let progress = LaunchProgress(sleep: Self.neverSleep)
        progress.finish(.session)
        progress.finish(.home)
        progress.finish(.entitlements)
        XCTAssertLessThan(progress.fraction, 1)
        XCTAssertLessThan(progress.percent, 100)
    }

    func testFailedStepCountsAsFinishedAndOthersContinue() async {
        let progress = LaunchProgress(sleep: Self.neverSleep)
        progress.finish(.session)
        let failing = Task<Int, Error> { throw TestError.boom }
        let succeeding = Task<Int, Error> { 1 }
        progress.observe(.home, task: failing)
        progress.observe(.entitlements, task: succeeding)
        progress.finish(.favorites)
        await progress.waitUntilFinished(timeout: .seconds(100_000))
        XCTAssertTrue(progress.isFinished)
        XCTAssertEqual(progress.failedSteps, [.home])
        XCTAssertFalse(progress.timedOut)
        XCTAssertEqual(progress.fraction, 1)
    }

    func testTimeoutReturnsWithoutReachingHundredPercent() async {
        // timeout(60秒)のsleepだけ即座に返り、遅延ヒント(8秒)は返らない。
        let sleep: @Sendable (Duration) async throws -> Void = { duration in
            if duration >= .seconds(60) { return }
            try await Task.sleep(for: .seconds(100_000))
        }
        let progress = LaunchProgress(sleep: sleep)
        progress.begin()
        progress.finish(.session)
        await progress.waitUntilFinished(timeout: .seconds(60))
        XCTAssertTrue(progress.timedOut)
        XCTAssertFalse(progress.isFinished)
        XCTAssertLessThan(progress.fraction, 1)
    }

    func testWaitReturnsImmediatelyWhenAlreadyFinished() async {
        let progress = LaunchProgress(sleep: Self.neverSleep)
        progress.skipRemaining()
        await progress.waitUntilFinished(timeout: .seconds(100_000))
        XCTAssertFalse(progress.timedOut)
        XCTAssertEqual(progress.fraction, 1)
    }

    func testSlowHintAppearsAfterThresholdAndClearsOnCompletion() async {
        // 閾値(8秒)のsleepだけ即座に返す。
        let sleep: @Sendable (Duration) async throws -> Void = { duration in
            if duration == .seconds(8) { return }
            try await Task.sleep(for: .seconds(100_000))
        }
        let progress = LaunchProgress(sleep: sleep)
        progress.begin()
        for _ in 0..<200 where !progress.isSlow { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(progress.isSlow)
        XCTAssertEqual(progress.status, .wakingServer)
        XCTAssertEqual(progress.statusText, "サーバーを起動しています…(最大1分ほどかかります)")
        progress.skipRemaining()
        XCTAssertFalse(progress.isSlow)
        XCTAssertNotEqual(progress.status, .wakingServer)
    }

    func testStatusTextProgression() {
        let progress = LaunchProgress(sleep: Self.neverSleep)
        XCTAssertEqual(progress.statusText, "サーバーに接続しています…")
        progress.finish(.session)
        XCTAssertEqual(progress.statusText, "データを取得しています… 1/4")
        progress.finish(.home)
        XCTAssertEqual(progress.statusText, "データを取得しています… 2/4")
        progress.finish(.entitlements)
        progress.finish(.favorites)
        XCTAssertEqual(progress.statusText, "データを取得しています… 4/4")
    }
}

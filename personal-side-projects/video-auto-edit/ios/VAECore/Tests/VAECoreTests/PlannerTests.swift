import XCTest
@testable import VAECore

final class PlannerTests: XCTestCase {
    let t0 = 1_700_000_000.0

    func testUsesEveryUsableClipAndExcludesBlackClip() {
        let clips = [
            TestClips.clip(idx: 0, seconds: 12, created: t0),
            TestClips.clip(idx: 1, seconds: 10, created: t0 + 60, cat: "people"),
            TestClips.clip(idx: 2, seconds: 6, bright: 5, created: t0 + 120),       // 真っ暗(Q-03)
        ]
        let plan = Planner.plan(clips, style: .vlog)
        let used = Set(plan.segments.map { $0.clip })
        XCTAssertEqual(used, [0, 1])
        XCTAssertEqual(plan.clipsExcludedUnusable, [2])
        XCTAssertNil(plan.warning)
        XCTAssertTrue(plan.rejected.contains { $0.clip == 2 && $0.reason.hasPrefix("除外: 映像として使えない動画") })
        XCTAssertGreaterThanOrEqual(plan.targetSec, 15)
        XCTAssertLessThanOrEqual(plan.totalSec, plan.targetSec * 1.3)
        XCTAssertGreaterThan(plan.totalSec, 0)
        for s in plan.segments {
            XCTAssertFalse(s.reason.isEmpty)
            XCTAssertGreaterThan(s.end, s.start)
            XCTAssertEqual(s.dur, s.end - s.start, accuracy: 0.002)
        }
        // 同じ動画の区間どうしは時間が重ならない
        for a in plan.segments { for b in plan.segments where a != b && a.clip == b.clip {
            XCTAssertTrue(a.end <= b.start + 1e-6 || b.end <= a.start + 1e-6)
        } }
    }

    func testAllUnusableClipsStillMakeAVideoWithWarning() {
        let clips = [TestClips.clip(idx: 0, seconds: 6, bright: 10), TestClips.clip(idx: 1, seconds: 6, bright: 20, created: t0 + 5)]
        let plan = Planner.plan(clips)
        XCTAssertNotNil(plan.warning)
        XCTAssertFalse(plan.segments.isEmpty)
        XCTAssertEqual(Set(plan.segments.map { $0.clip }), [1])        // より明るい方
    }

    func testSNSIsShortPortraitAndOnBeats() throws {
        let clips = (0..<4).map { TestClips.clip(idx: $0, seconds: 20, sceneSec: 10, created: t0 + Double($0) * 30) }
        let plan = Planner.planWithMusic(clips, style: .sns)
        XCTAssertEqual(plan.style, "sns")
        XCTAssertEqual(plan.mood, "bright")
        let beat = try XCTUnwrap(plan.beat)
        XCTAssertEqual(beat, 60.0 / 118.0, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(plan.targetSec, 30)
        XCTAssertFalse(plan.segments.isEmpty)
        for s in plan.segments {
            XCTAssertLessThanOrEqual(s.dur, 3.0 + beat / 2 + 1e-6, "SNS は 1 カット 3 秒前後まで")
            XCTAssertEqual(s.dur / beat, (s.dur / beat).rounded(), accuracy: 0.02, "カットが拍に乗る")
        }
        var p = plan
        let spec = RenderPlanner.makeSpec(plan: &p, clips: clips, short: 1080)
        XCTAssertEqual(spec.width, 1080)
        XCTAssertEqual(spec.height, 1920)
        XCTAssertTrue(p.segments.allSatisfy { $0.dissolveOut == false })
    }

    func testCinemaIsLongerThanSNSForSameMaterial() {
        let clips = (0..<5).map { TestClips.clip(idx: $0, seconds: 24, sceneSec: 8, created: t0 + Double($0) * 30) }
        let sns = Planner.planWithMusic(clips, style: .sns)
        let cinema = Planner.planWithMusic(clips, style: .cinema)
        XCTAssertGreaterThan(cinema.totalSec, sns.totalSec)
        XCTAssertEqual(cinema.mood, "emotional")
        var p = cinema
        let spec = RenderPlanner.makeSpec(plan: &p, clips: clips, short: 1080)
        XCTAssertEqual(spec.width, 1920)
        // シネマは元の動画が変わる所をディゾルブでつなぐ
        XCTAssertTrue(p.segments.contains { $0.dissolveOut == true })
    }

    func testNearDuplicateClipIsDropped() {
        let a = TestClips.clip(idx: 0, seconds: 8, sceneSec: 100, sceneSeed: 42, created: t0)
        let b = TestClips.clip(idx: 1, seconds: 8, sceneSec: 100, sceneSeed: 42, created: t0 + 10)   // 撮り直し(同じ見た目)
        let c = TestClips.clip(idx: 2, seconds: 8, sceneSec: 100, sceneSeed: 7, created: t0 + 20)
        let plan = Planner.plan([a, b, c])
        XCTAssertTrue(plan.rejected.contains { $0.reason.contains("ほぼ同じ場面") })
        XCTAssertTrue(plan.segments.contains { $0.clip == 2 })
    }

    func testChaptersAndDissolveAtChapterBoundary() {
        let a = TestClips.clip(idx: 0, seconds: 10, created: t0)
        let b = TestClips.clip(idx: 1, seconds: 10, created: t0 + 7200)      // 2 時間後(別の章)
        var plan = Planner.planWithMusic([a, b], style: .vlog)
        XCTAssertEqual(Set(plan.segments.map { $0.chapter }), [0, 1])
        let spec = RenderPlanner.makeSpec(plan: &plan, clips: [a, b])
        let boundary = plan.segments.indices.dropLast().first { plan.segments[$0].chapter != plan.segments[$0 + 1].chapter }
        XCTAssertNotNil(boundary)
        if let k = boundary {
            // 章の境目はディゾルブ。ただし元の動画に続き(0.5 秒)が無ければハードカット
            let canExtend = plan.segments[k].start + plan.segments[k].dur + 0.5 <= a.duration + 1e-3
            XCTAssertEqual(plan.segments[k].dissolveOut, canExtend)
            XCTAssertEqual(spec.tails[k], canExtend ? 0.5 : 0, accuracy: 1e-9)
        }
        XCTAssertEqual(spec.total, plan.segments.reduce(0) { $0 + $1.dur }, accuracy: 1e-6)
    }

    func testJSONUsesPythonFieldNames() throws {
        let plan = Planner.plan([TestClips.clip(idx: 0, seconds: 10)])
        let data = try plan.jsonData()
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["target_sec", "material_good_sec", "mood", "style", "clips_excluded_unusable", "total_sec", "segments",
                    "rejected", "n_candidates"] {
            XCTAssertNotNil(obj[key], key)
        }
        let seg = try XCTUnwrap((obj["segments"] as? [[String: Any]])?.first)
        for key in ["clip", "name", "start", "end", "score", "cat", "cat_ja", "faces", "speech", "created", "dur", "chapter", "reason"] {
            XCTAssertNotNil(seg[key], key)
        }
        XCTAssertEqual(try EditPlan.from(json: data), plan)
    }

    func testEmptyInputGivesEmptyPlan() {
        let plan = Planner.plan([])
        XCTAssertTrue(plan.segments.isEmpty)
        XCTAssertEqual(plan.nCandidates, 0)
    }
}

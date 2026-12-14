import SwiftUI
import XCTest
@testable import FXEventAnalyzer

/// 分析の上部 4 区分(イベント分析 / 市場分析 / 価格帯分析 / みんなの分析)の選択状態・並び・識別子の純ロジック。
/// (画面の見た目は確かめない。コンパイル・実行は CI で確認する)
final class StrategyAnalysisContainerTests: XCTestCase {
    func testTabOrderAndTitlesFollowTheDesignSample() {
        XCTAssertEqual(
            StrategyAnalysisTab.allCases.map(\.title),
            ["イベント分析", "市場分析", "価格帯分析", "みんなの分析"]
        )
    }

    func testTestIdentifiersAreUniqueAndAscii() {
        let ids = StrategyAnalysisTab.allCases.map(\.testIdentifier)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.allSatisfy { $0.unicodeScalars.allSatisfy { $0.isASCII } })
    }

    func testDefaultStateSelectsEventAnalysisWithAllTabs() {
        let state = StrategyAnalysisContainerState()
        XCTAssertEqual(state.selection, .eventAnalysis)
        XCTAssertEqual(state.availableTabs, StrategyAnalysisTab.allCases)
    }

    func testSelectChangesTheSelection() {
        var state = StrategyAnalysisContainerState()
        XCTAssertTrue(state.select(.communityAnalysis))
        XCTAssertEqual(state.selection, .communityAnalysis)
        XCTAssertTrue(state.select(.marketAnalysis))
        XCTAssertEqual(state.selection, .marketAnalysis)
    }

    func testSelectingAHiddenTabIsIgnored() {
        var state = StrategyAnalysisContainerState(
            availableTabs: StrategyAnalysisContainerState.tabs(communityEnabled: false)
        )
        XCTAssertFalse(state.select(.communityAnalysis))
        XCTAssertEqual(state.selection, .eventAnalysis)
    }

    func testTabsWithoutCommunityKeepTheOtherThreeInOrder() {
        XCTAssertEqual(
            StrategyAnalysisContainerState.tabs(communityEnabled: false),
            [.eventAnalysis, .marketAnalysis, .priceRangeAnalysis]
        )
        XCTAssertEqual(StrategyAnalysisContainerState.tabs(communityEnabled: true), StrategyAnalysisTab.allCases)
    }

    func testInitialSelectionFallsBackWhenNotAvailable() {
        let state = StrategyAnalysisContainerState(
            availableTabs: [.marketAnalysis, .priceRangeAnalysis], initial: .communityAnalysis
        )
        XCTAssertEqual(state.selection, .marketAnalysis)
    }

    func testEmptyAvailableTabsFallBackToAll() {
        let state = StrategyAnalysisContainerState(availableTabs: [], initial: .priceRangeAnalysis)
        XCTAssertEqual(state.availableTabs, StrategyAnalysisTab.allCases)
        XCTAssertEqual(state.selection, .priceRangeAnalysis)
    }

    func testEntryPolicyDefaultsShowEntryAndAllTabs() {
        XCTAssertTrue(StrategyAnalysisEntryPolicy.isHubEntryVisible)
        XCTAssertEqual(
            StrategyAnalysisEntryPolicy.visibleTabs,
            StrategyAnalysisContainerState.tabs(communityEnabled: StrategyAnalysisEntryPolicy.isCommunityTabVisible)
        )
    }

    func testBuildersAreNilByDefaultAndPickedPerTab() {
        let empty = StrategyAnalysisSectionBuilders()
        for tab in StrategyAnalysisTab.allCases {
            XCTAssertNil(empty.builder(for: tab))
        }
        let withMarket = StrategyAnalysisSectionBuilders(marketAnalysis: { AnyView(EmptyView()) })
        XCTAssertNotNil(withMarket.builder(for: .marketAnalysis))
        XCTAssertNil(withMarket.builder(for: .priceRangeAnalysis))
        XCTAssertNil(withMarket.builder(for: .communityAnalysis))
    }

    func testStandardBuildersWireMarketPriceBandAndCommunityButNotEvent() {
        let builders = StrategyAnalysisSectionBuilders.standard(apiClient: MockAPIClient(), tabSelection: .constant(0))
        XCTAssertNil(builders.builder(for: .eventAnalysis))
        XCTAssertNotNil(builders.builder(for: .marketAnalysis))
        XCTAssertNotNil(builders.builder(for: .priceRangeAnalysis))
        XCTAssertNotNil(builders.builder(for: .communityAnalysis))
    }

    func testMarketPairOptionsAreSupportedPairs() {
        for symbol in MarketAnalysisRootView.pairOptions {
            XCTAssertNotNil(MarketPair(symbol: symbol))
        }
    }

    func testAnalysisHubRouteIsHashableAndDistinct() {
        XCTAssertEqual(AppRoute.analysisHub, AppRoute.analysisHub)
        XCTAssertNotEqual(AppRoute.analysisHub, AppRoute.account)
        XCTAssertEqual(Set([AppRoute.analysisHub, AppRoute.analysisHub]).count, 1)
    }
}

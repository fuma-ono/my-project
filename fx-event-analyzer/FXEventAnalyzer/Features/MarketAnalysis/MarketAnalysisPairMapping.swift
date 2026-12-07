import Foundation

/// 通貨ペア(例 `USDJPY`)→ 2 通貨 → 2 か国・地域の対応表。
/// 文書(screen_market_analysis_spec.txt の M3 推奨)で決まっている範囲=米・日・欧の 3 か国だけ。
/// 未決(記録のみ): GB・AU・CA を含めるか(M3)、EUR を「ユーロ圏」1 つとして扱ってよいか(ドイツ等の国別指標は扱わない)。
/// 範囲外の通貨を含むペアは `MarketPair(symbol:)` が nil を返す(= 準備中。架空の対応を作らない)。
struct MarketPair: Equatable {
    let symbol: String
    let base: MarketRegion
    let quote: MarketRegion

    init?(symbol: String) {
        let normalized = symbol.uppercased()
        guard normalized.count == 6, normalized.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let baseCode = String(normalized.prefix(3))
        let quoteCode = String(normalized.suffix(3))
        guard
            let base = MarketRegion.region(forCurrency: baseCode),
            let quote = MarketRegion.region(forCurrency: quoteCode),
            base != quote
        else { return nil }
        self.symbol = normalized
        self.base = base
        self.quote = quote
    }
}

/// 比較の 1 行(指標の種類 1 つ分)。対応する指標コードが無い国は `indicatorCode == nil`(= 未登録。「データなし」で出す)。
struct MacroSlot: Equatable {
    let kind: MacroKind
    let indicatorCode: String?
    /// backend の表示名が取れなかったときの名前。
    let label: String
}

/// 国・地域ごとの、使う既存 API の対象(指標コード・タイムゾーン)。
/// 指標コードは backend の既存の登録(`economic_indicators.code`)だけ。無いものは nil で「データなし」になる。
struct MarketCountryProfile: Equatable {
    let region: MarketRegion
    /// 政策金利・会合日程の指標コード。
    let policyIndicatorCode: String
    /// 政策金利の決定値・履歴を既存 API(`/events/{id}` の `policy_rate`)で取れるか。
    /// FOMC だけ true。日銀・ECB は日程だけ(決定値・履歴の API が無い)ため false。
    let hasPolicyDecisionAPI: Bool
    /// 会合の日付を現地の日付にするタイムゾーン。
    let meetingTimeZoneIdentifier: String
    let slots: [MacroSlot]

    var meetingTimeZone: TimeZone { TimeZone(identifier: meetingTimeZoneIdentifier) ?? TimeZone(secondsFromGMT: 0) ?? .current }

    static func profile(for region: MarketRegion) -> MarketCountryProfile {
        switch region {
        case .us:
            return MarketCountryProfile(
                region: .us,
                policyIndicatorCode: "US_FOMC",
                hasPolicyDecisionAPI: true,
                meetingTimeZoneIdentifier: "America/New_York",
                slots: [
                    MacroSlot(kind: .cpi, indicatorCode: "US_CPI", label: "CPI"),
                    MacroSlot(kind: .cpi, indicatorCode: "US_CORE_CPI", label: "コアCPI"),
                    MacroSlot(kind: .pce, indicatorCode: nil, label: "PCE"),
                    MacroSlot(kind: .employment, indicatorCode: "US_UNEMPLOYMENT_RATE", label: "失業率"),
                    MacroSlot(kind: .employment, indicatorCode: "US_NFP", label: "非農業部門雇用者数"),
                    MacroSlot(kind: .gdp, indicatorCode: nil, label: "GDP"),
                ]
            )
        case .jp:
            return MarketCountryProfile(
                region: .jp,
                policyIndicatorCode: "BOJ_RATE",
                hasPolicyDecisionAPI: false,
                meetingTimeZoneIdentifier: "Asia/Tokyo",
                slots: [
                    MacroSlot(kind: .cpi, indicatorCode: "JP_CPI", label: "CPI"),
                    MacroSlot(kind: .pce, indicatorCode: nil, label: "PCE"),
                    MacroSlot(kind: .employment, indicatorCode: nil, label: "失業率"),
                    MacroSlot(kind: .gdp, indicatorCode: nil, label: "GDP"),
                ]
            )
        case .eu:
            return MarketCountryProfile(
                region: .eu,
                policyIndicatorCode: "EU_ECB_RATE",
                hasPolicyDecisionAPI: false,
                meetingTimeZoneIdentifier: "Europe/Frankfurt",
                slots: [
                    MacroSlot(kind: .cpi, indicatorCode: "EU_HICP", label: "HICP"),
                    MacroSlot(kind: .pce, indicatorCode: nil, label: "PCE"),
                    MacroSlot(kind: .employment, indicatorCode: "EU_UNEMPLOYMENT_RATE", label: "失業率"),
                    MacroSlot(kind: .gdp, indicatorCode: nil, label: "GDP"),
                ]
            )
        }
    }
}

import Foundation

/// 『市場分析』の読み込み口。ViewModel はこのプロトコルだけを知る(実 API が決まったら差し替えられる)。
protocol MarketAnalysisProviding {
    func loadComparison(pairSymbol: String, now: Date) async throws -> MarketComparison
}

/// 既存の `APIClient` 上の薄い層。呼ぶのは既存の API だけ:
///  - `GET /indicators?country_code=`(指標の id・次回発表・出典の一覧)
///  - `GET /indicators/{id}/events?status=RELEASED`(経済指標の最新値・前回値)
///  - `GET /indicators/{id}`(出典・告知 `attribution` のみ。失敗しても欠損にしない)
///  - `GET /events/{id}`(FOMC の `policy_rate`、日銀・ECB の `meeting`)
/// 価格系の API(`/fx-pairs/{id}/technical` など)は使わない。
///
/// 取得の失敗の扱い: 認証・権限・設定・レート制限(`MarketAnalysisFailure.isFatalForPartialResult`)は全体の失敗として投げる。
/// それ以外(通信・サーバーの一時的な失敗など)は、その項目だけ `.noData(.fetchFailed)` にして続ける。
struct MarketAnalysisService: MarketAnalysisProviding {
    let apiClient: APIClient
    /// FOMC の決定の履歴として取る会合の数(文書: 直近約 6 回)。
    var policyHistoryCount = 6
    /// 経済指標ごとに取る発表の数(最新値・前回値・そのひとつ前までの比較に足りる数)。
    var macroEventLimit = 3

    func loadComparison(pairSymbol: String, now: Date) async throws -> MarketComparison {
        guard let pair = MarketPair(symbol: pairSymbol) else {
            throw MarketAnalysisServiceError.unsupportedPair(pairSymbol)
        }
        async let baseSection = loadSection(MarketCountryProfile.profile(for: pair.base), now: now)
        async let quoteSection = loadSection(MarketCountryProfile.profile(for: pair.quote), now: now)
        let base = try await baseSection
        let quote = try await quoteSection
        return MarketComparison(pairSymbol: pair.symbol, base: base, quote: quote, fetchedAt: now)
    }

    // MARK: 1 か国分

    private func loadSection(_ profile: MarketCountryProfile, now: Date) async throws -> CountrySection {
        let list: IndicatorsListResponse = try await apiClient.send(
            Endpoint(path: "indicators", queryItems: [
                URLQueryItem(name: "country_code", value: profile.region.countryCode),
                URLQueryItem(name: "limit", value: "100"),
            ])
        )
        var byCode: [String: IndicatorSummary] = [:]
        for summary in list.data where byCode[summary.code] == nil {
            byCode[summary.code] = summary
        }
        let policySummary = byCode[profile.policyIndicatorCode]

        async let policy = loadPolicyRate(profile, summary: policySummary)
        async let meeting = loadNextMeeting(profile, summary: policySummary)
        async let macro = loadMacro(profile, byCode: byCode)
        let policyResult = try await policy
        let meetingResult = try await meeting
        let macroResult = try await macro

        let sources = MarketAnalysisAssembler.uniqueSources(
            ([policyResult.source, meetingResult.source] + macroResult.sources).compactMap { $0 }
        )
        return CountrySection(
            region: profile.region,
            policyRate: policyResult.section,
            nextMeeting: meetingResult.meeting,
            macro: macroResult.readings,
            sources: sources,
            freshness: MarketAnalysisAssembler.freshness(policyRate: policyResult.section, macro: macroResult.readings, fetchedAt: now)
        )
    }

    // MARK: 政策金利

    private func loadPolicyRate(
        _ profile: MarketCountryProfile,
        summary: IndicatorSummary?
    ) async throws -> (section: PolicyRateSection, source: MarketSourceInfo?) {
        // 日銀・ECB: 決定値・履歴の API が無い。あるように見せず「データなし(取得元が未整備)」にする。
        guard profile.hasPolicyDecisionAPI else { return (.unavailable(.apiNotProvided), nil) }
        guard let summary else { return (.unavailable(.notRegistered), nil) }

        let events: IndicatorEventsListResponse? = try await attempt {
            try await apiClient.send(Endpoint(path: "indicators/\(summary.id)/events", queryItems: [
                URLQueryItem(name: "status", value: EventStatus.released.rawValue),
                URLQueryItem(name: "order", value: "desc"),
                URLQueryItem(name: "limit", value: String(policyHistoryCount)),
            ]))
        }
        guard let events else { return (.unavailable(.fetchFailed), nil) }

        var details: [EventDetailResponse?] = []
        for row in events.data.prefix(policyHistoryCount) {
            let detail: EventDetailResponse? = try await attempt {
                try await apiClient.send(Endpoint(path: "events/\(row.id)"))
            }
            details.append(detail)
        }
        // 取得できた詳細がひとつも無く、行はあった → 取得失敗。
        if !events.data.isEmpty, details.allSatisfy({ $0 == nil }) {
            return (.unavailable(.fetchFailed), nil)
        }
        return MarketAnalysisAssembler.policyRateSection(details: details)
    }

    // MARK: 次回会合

    private func loadNextMeeting(
        _ profile: MarketCountryProfile,
        summary: IndicatorSummary?
    ) async throws -> (meeting: Availability<MeetingSchedule>, source: MarketSourceInfo?) {
        guard let summary else { return (.noData(.notRegistered), nil) }
        let timeZone = profile.meetingTimeZone

        // FOMC は `event.meeting` が無い。次回発表の日時を米東部の日付にする。
        if profile.hasPolicyDecisionAPI {
            guard let next = summary.nextReleaseDatetime else { return (.noData(.noValue), nil) }
            return (.available(MarketAnalysisAssembler.meetingSchedule(releaseDatetime: next, timeZone: timeZone)), nil)
        }

        // 日銀・ECB: 次回の予定の詳細に `meeting`(開始日・終了日・出所・公式ページ)がある。
        if let nextEventId = summary.nextEventId {
            let detail: EventDetailResponse? = try await attempt {
                try await apiClient.send(Endpoint(path: "events/\(nextEventId)"))
            }
            if let detail {
                if let meeting = detail.event.meeting, let assembled = MarketAnalysisAssembler.meetingSchedule(meeting: meeting) {
                    let source = detail.event.attribution.map(MarketSourceInfo.init(attribution:)) ?? assembled.source
                    return (.available(assembled.schedule), source)
                }
                return (.available(MarketAnalysisAssembler.meetingSchedule(releaseDatetime: detail.event.releaseDatetime, timeZone: timeZone)), nil)
            }
        }
        if let next = summary.nextReleaseDatetime {
            return (.available(MarketAnalysisAssembler.meetingSchedule(releaseDatetime: next, timeZone: timeZone)), nil)
        }
        return (.noData(summary.nextEventId == nil ? .noValue : .fetchFailed), nil)
    }

    // MARK: 経済指標

    private func loadMacro(
        _ profile: MarketCountryProfile,
        byCode: [String: IndicatorSummary]
    ) async throws -> (readings: [MacroReading], sources: [MarketSourceInfo?]) {
        let slots = profile.slots
        var readings = [MacroReading?](repeating: nil, count: slots.count)
        var sources = [MarketSourceInfo?](repeating: nil, count: slots.count)

        try await withThrowingTaskGroup(of: (Int, MacroReading, MarketSourceInfo?).self) { group in
            for (index, slot) in slots.enumerated() {
                guard let code = slot.indicatorCode, let summary = byCode[code] else {
                    readings[index] = MacroReading.unavailable(slot: slot, reason: .notRegistered)
                    continue
                }
                group.addTask {
                    let result = try await self.loadMacroSlot(slot, summary: summary)
                    return (index, result.reading, result.source)
                }
            }
            for try await (index, reading, source) in group {
                readings[index] = reading
                sources[index] = source
            }
        }
        let resolved = zip(slots, readings).map { slot, reading in
            reading ?? MacroReading.unavailable(slot: slot, reason: .fetchFailed)
        }
        return (resolved, sources)
    }

    private func loadMacroSlot(_ slot: MacroSlot, summary: IndicatorSummary) async throws -> (reading: MacroReading, source: MarketSourceInfo?) {
        let events: IndicatorEventsListResponse? = try await attempt {
            try await apiClient.send(Endpoint(path: "indicators/\(summary.id)/events", queryItems: [
                URLQueryItem(name: "status", value: EventStatus.released.rawValue),
                URLQueryItem(name: "order", value: "desc"),
                URLQueryItem(name: "limit", value: String(macroEventLimit)),
            ]))
        }
        guard let events else {
            return (.unavailable(slot: slot, name: summary.displayName ?? summary.name, reason: .fetchFailed), nil)
        }
        let reading = MarketAnalysisAssembler.macroReading(slot: slot, summary: summary, events: events.data)
        guard reading.value.isAvailable else { return (reading, nil) }

        // 出典・告知(Eurostat など)は指標の詳細の `attribution`。取れなくても値は出す(出典は指標の `source` で代える)。
        let detail: IndicatorDetailResponse? = try await attempt {
            try await apiClient.send(Endpoint(path: "indicators/\(summary.id)"))
        }
        return (reading, MarketAnalysisAssembler.source(summary: summary, attribution: detail?.attribution))
    }

    // MARK: 失敗の扱い

    /// 致命的でない失敗は nil(その項目だけ欠損)、致命的な失敗(認証・権限・設定・レート制限)は投げ直す。
    private func attempt<T>(_ body: () async throws -> T) async throws -> T? {
        do {
            return try await body()
        } catch {
            if MarketAnalysisFailure.classify(error).isFatalForPartialResult { throw error }
            if error is CancellationError { throw error }
            return nil
        }
    }
}

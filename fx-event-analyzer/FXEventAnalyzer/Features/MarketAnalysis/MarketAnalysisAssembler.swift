import Foundation

/// 既存 API の応答(`IndicatorSummary`・`IndicatorEventSummary`・`EventDetailResponse`)から、
/// 『市場分析』のドメインモデルを組み立てる純ロジック(通信しない)。新しい DTO は使わない。
enum MarketAnalysisAssembler {
    // MARK: 経済指標

    /// 1 つの指標の最新値・前回値・変化の向き。
    /// - `events`: `GET /indicators/{id}/events`(`status=RELEASED`)の行。並びは問わない(発表日時の新しい順に並べ直す)。
    /// - 最新値 = 新しい順で、ロックされておらず `actual` がある最初の発表。
    /// - 前回値 = その発表の `previous`(「前回」がロックされていれば使わない)。無ければ、さらに古い発表の `actual`。
    /// - 変化の向き = 最新値と前回値の比較。値の表示桁数(`value_decimals`)があれば、その桁に丸めてから比べる。
    static func macroReading(slot: MacroSlot, summary: IndicatorSummary, events: [IndicatorEventSummary]) -> MacroReading {
        let name = summary.displayName ?? summary.name
        let sorted = events
            .filter { $0.status == .released }
            .sorted { $0.releaseDatetime > $1.releaseDatetime }

        guard let latestIndex = sorted.firstIndex(where: { !$0.isLocked && $0.actual != nil }), let latest = sorted[latestIndex].actual else {
            let reason: NoDataReason = sorted.contains(where: { $0.isLocked }) ? .locked : .noValue
            return MacroReading(kind: slot.kind, indicatorCode: slot.indicatorCode, name: name, value: .noData(reason))
        }
        let latestEvent = sorted[latestIndex]

        var previous: Double?
        if !latestEvent.isPreviousLocked, let value = latestEvent.previous {
            previous = value
        } else if let older = sorted.dropFirst(latestIndex + 1).first(where: { !$0.isLocked && $0.actual != nil }) {
            previous = older.actual
        }

        let previousAvailability: Availability<Double>
        let change: Availability<ChangeDirection>
        if let previous {
            previousAvailability = .available(previous)
            change = .available(changeDirection(latest: latest, previous: previous, decimals: latestEvent.valueDecimals))
        } else {
            let reason: NoDataReason = (latestEvent.isPreviousLocked || sorted.contains(where: { $0.isLocked })) ? .locked : .insufficientHistory
            previousAvailability = .noData(reason)
            change = .noData(reason)
        }

        let value = MacroValue(
            latest: latest,
            previous: previousAvailability,
            change: change,
            releasedAt: latestEvent.releaseDatetime,
            unit: summary.unit,
            valueDecimals: latestEvent.valueDecimals
        )
        return MacroReading(kind: slot.kind, indicatorCode: slot.indicatorCode, name: name, value: .available(value))
    }

    static func changeDirection(latest: Double, previous: Double, decimals: Int?) -> ChangeDirection {
        var newer = latest
        var older = previous
        if let decimals, decimals >= 0, decimals <= 10 {
            let factor = pow(10.0, Double(decimals))
            newer = (latest * factor).rounded() / factor
            older = (previous * factor).rounded() / factor
        }
        if abs(newer - older) <= 1e-9 { return .flat }
        return newer > older ? .up : .down
    }

    // MARK: 政策金利(FOMC。`GET /events/{id}` の `event.policy_rate`)

    /// 発表済みの FOMC の会合の詳細から、決定の履歴を組み立てる。`nil` は取得に失敗した会合(数えず、飛ばす)。
    /// 記録の無い会合(`policy_rate` が無い)は飛ばす。ロックされた会合は `lockedCount` に数える。
    static func policyRateSection(details: [EventDetailResponse?]) -> (section: PolicyRateSection, source: MarketSourceInfo?) {
        var points: [PolicyRatePoint] = []
        var lockedCount = 0
        var source: MarketSourceInfo?
        for case let detail? in details {
            let event = detail.event
            if event.isLocked {
                lockedCount += 1
                continue
            }
            if source == nil, let attribution = event.attribution {
                source = MarketSourceInfo(attribution: attribution)
            }
            guard let rate = event.policyRate else { continue }
            points.append(PolicyRatePoint(
                eventId: event.id,
                lowerPercent: rate.targetRangeLower,
                upperPercent: rate.targetRangeUpper,
                effectiveDate: rate.effectiveDate,
                announcedAt: event.releaseDatetime
            ))
        }
        points.sort { lhs, rhs in
            if lhs.effectiveDate != rhs.effectiveDate { return lhs.effectiveDate > rhs.effectiveDate }
            return lhs.announcedAt > rhs.announcedAt
        }
        let current: Availability<PolicyRatePoint>
        if let first = points.first {
            current = .available(first)
        } else {
            current = .noData(lockedCount > 0 ? .locked : .noValue)
        }
        let direction = PolicyRateDirectionJudge.judge(points)
        let section = PolicyRateSection(current: current, history: points, direction: direction, lockedCount: lockedCount)
        return (section, source)
    }

    // MARK: 会合日程

    /// `event.meeting`(日銀・ECB)から。日付として読めなければ nil(会合の行を出さない)。
    static func meetingSchedule(meeting: EventMeeting) -> (schedule: MeetingSchedule, source: MarketSourceInfo)? {
        guard let start = CalendarDay(ymd: meeting.startDate), let end = CalendarDay(ymd: meeting.endDate) else { return nil }
        let schedule = MeetingSchedule(startDay: start, decisionDay: end, basis: .meetingObject, officialUrl: meeting.officialURL?.absoluteString)
        let source = MarketSourceInfo(name: meeting.sourceName, url: meeting.officialURL?.absoluteString)
        return (schedule, source)
    }

    /// 予定の `release_datetime` から(会合の詳細が無い・読めないとき、および FOMC)。会合国のタイムゾーンの日付にする。
    /// 開始日は分からない(nil)。
    static func meetingSchedule(releaseDatetime: Date, timeZone: TimeZone) -> MeetingSchedule {
        MeetingSchedule(
            startDay: nil,
            decisionDay: CalendarDay(date: releaseDatetime, timeZone: timeZone),
            basis: .releaseDatetime,
            officialUrl: nil
        )
    }

    // MARK: 出典・鮮度

    /// 指標の出典。`attribution`(あれば告知文つき)を優先し、無ければ指標の `source`/`source_url`。どちらも無ければ nil。
    static func source(summary: IndicatorSummary, attribution: Attribution?) -> MarketSourceInfo? {
        if let attribution { return MarketSourceInfo(attribution: attribution) }
        guard let name = summary.source, !name.isEmpty else { return nil }
        return MarketSourceInfo(name: name, url: summary.sourceUrl)
    }

    static func freshness(
        policyRate: PolicyRateSection,
        macro: [MacroReading],
        fetchedAt: Date
    ) -> DataFreshness {
        var dates: [Date] = []
        if let point = policyRate.current.value { dates.append(point.announcedAt) }
        for reading in macro {
            if let value = reading.value.value { dates.append(value.releasedAt) }
        }
        return DataFreshness(fetchedAt: fetchedAt, lastObservedAt: dates.max())
    }

    /// 重複(名前と URL が同じ)を除き、最初に出た順を保つ。
    static func uniqueSources(_ sources: [MarketSourceInfo]) -> [MarketSourceInfo] {
        var seen = Set<MarketSourceInfo>()
        var result: [MarketSourceInfo] = []
        for source in sources where seen.insert(source).inserted {
            result.append(source)
        }
        return result
    }
}

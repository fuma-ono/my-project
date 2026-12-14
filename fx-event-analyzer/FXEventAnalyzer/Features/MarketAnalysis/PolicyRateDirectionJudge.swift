import Foundation

/// 政策金利の方向の機械判定(純ロジック。AI・推測・外部データは使わない)。
///
/// 規則: 履歴(`effectiveDate` の新しい順に並べ直す)の先頭 2 点を比べる。
///  - 下限・上限の両方が同じ(誤差 1e-9 以内)なら据え置き。
///  - 下限・上限のどちらも下がらず、少なくとも一方が上がったなら上昇。どちらも上がらず、少なくとも一方が下がったなら低下。
///  - 下限と上限が逆向きに動いた場合は決めない(`.ambiguous`)。
///  - 履歴が 1 点以下なら判定しない(`.insufficientHistory`)。履歴 1 点から「据え置き」などと推測しない。
enum PolicyRateDirectionJudge {
    static let tolerance = 1e-9

    static func judge(_ points: [PolicyRatePoint]) -> Availability<PolicyRateDirection> {
        guard points.count >= 2 else { return .noData(.insufficientHistory) }
        let sorted = points.sorted { lhs, rhs in
            if lhs.effectiveDate != rhs.effectiveDate { return lhs.effectiveDate > rhs.effectiveDate }
            return lhs.announcedAt > rhs.announcedAt
        }
        let latest = sorted[0]
        let prior = sorted[1]
        let lower = compare(latest.lowerPercent, prior.lowerPercent)
        let upper = compare(latest.upperPercent, prior.upperPercent)
        switch (lower, upper) {
        case (0, 0):
            return .available(.hold)
        case (let l, let u) where l >= 0 && u >= 0:
            return .available(.rising)
        case (let l, let u) where l <= 0 && u <= 0:
            return .available(.falling)
        default:
            return .noData(.ambiguous)
        }
    }

    /// 1: 上がった、0: 同じ、-1: 下がった。
    private static func compare(_ new: Double, _ old: Double) -> Int {
        if abs(new - old) <= tolerance { return 0 }
        return new > old ? 1 : -1
    }
}

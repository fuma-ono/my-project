import Foundation

// 『みんなの分析』穴 3: 規約への同意(POST /community/terms/accept)の値。
// backend の実コード(統合ブランチの routes/communityPosts.ts・schemas/communityPosts.ts・authorization/community.ts)を読み取りで確認した形:
//   要求: { "version": <1 以上の整数> }(strict。他のキーは 422)
//   応答: GET /community/me と同じ(CommunityMeProfileResponse を再利用する)
//   latest_terms_version がある(規約の行がある)のに version が違うと 422 + reason TERMS_VERSION_MISMATCH
//   書き込みの判定: 作者の行が無い・terms_version が nil → 未同意 / latest があり terms_version < latest → 再同意
// 実 API との通信は未確認(コンパイラ無し・DEV 未接続)。

/// POST /community/terms/accept の本文。バックエンドは `.strict()` なので version 以外を足してはいけない。
struct CommunityTermsAcceptBody: Encodable, Equatable {
    let version: Int
}

/// 同意の状況(GET /community/me の terms_version・latest_terms_version から判定する。純粋な判定で通信しない)。
enum CommunityTermsStatus: Equatable {
    /// 同意済みで、最新の版以上(最新の版が無い場合も、同意済みならここ)。
    case upToDate
    /// 一度も同意していない(作者の行が無い場合を含む)。`latestVersion` は不明なら nil。
    case notAccepted(latestVersion: Int?)
    /// 同意済みだが、規約が新しくなった(再同意)。
    case reconsentRequired(acceptedVersion: Int, latestVersion: Int)

    /// `me` が nil は「作者の行がまだ無い」(GET /community/me が 404)。同意は未了で、最新の版は分からない。
    static func evaluate(_ me: CommunityMeProfileResponse?) -> CommunityTermsStatus {
        guard let me else { return .notAccepted(latestVersion: nil) }
        guard let accepted = me.termsVersion else {
            return .notAccepted(latestVersion: me.latestTermsVersion)
        }
        if let latest = me.latestTermsVersion, accepted < latest {
            return .reconsentRequired(acceptedVersion: accepted, latestVersion: latest)
        }
        return .upToDate
    }

    /// 同意で送る版(最新の版)。不明なら nil(その場合は同意を送れない)。
    var versionToAccept: Int? {
        switch self {
        case .upToDate: return nil
        case .notAccepted(let latest): return latest
        case .reconsentRequired(_, let latest): return latest
        }
    }

    /// 同意が必要か。
    var requiresConsent: Bool { self != .upToDate }
}

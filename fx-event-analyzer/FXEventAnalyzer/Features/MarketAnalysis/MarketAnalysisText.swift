import Foundation

/// 『市場分析』の文言定数。文書(screen_market_analysis_spec.txt と、その元の権利台帳・回答)に根拠があるものだけ。
/// 法務確認待ちの文言は、先頭を `【仮】` にして区別する(`provisionalTexts` に列挙。確定したら外す)。
/// 出典の名前・URL・告知文は、API が返す値(`attribution`・`meeting.source_name`)をそのまま使い、ここでは複製しない。
enum MarketAnalysisText {
    static let provisionalMark = "【仮】"

    /// 画面全体が準備中のとき。A 側ブランチの「分析データ準備中」相当(架空の値を作らない原則)。
    static let preparing = "分析データ準備中"
    /// 値が無いとき(0 や空欄で埋めない)。
    static let noData = "データなし"
    static let sourceLabel = "出典"

    /// 欠損の理由別の文言。
    static func noDataText(_ reason: NoDataReason) -> String {
        switch reason {
        case .notRegistered: return "データなし(対応する指標が未登録)"
        case .apiNotProvided: return "データなし(決定値・履歴の取得元が未整備)"
        case .noValue: return "データなし(値が未公表)"
        case .insufficientHistory: return "データなし(比較に必要な履歴が不足)"
        case .ambiguous: return "判定なし(上限と下限が逆向きに動いたため)"
        case .locked: return "データなし(プランの上限で非表示)"
        case .fetchFailed: return "データなし(取得に失敗)"
        }
    }

    /// 機械判定・日数・変化の向きなど、アプリの計算の注記。
    /// 根拠: ECB の利用条件(ecb_reuse R3)「独自計算は『独立した計算結果』と明示」。文言は法務確認前。
    static let independentCalculationNote =
        "【仮】方向・変化・日数は、公表された値をもとにアプリが計算した独立した計算結果です。各機関が作成したものではありません。"

    /// この画面に含まれないもの(オーナー決定: 確率・AI・価格由来は根拠と利用権が確認できるまで出さない)。文言は法務確認前。
    static let scopeNote =
        "【仮】この画面は、通貨ペアを構成する 2 か国・地域の金融政策と経済指標を、公表された値で比較するものです。価格の動き・確率・AI による予測は含みません。"

    /// 免責。文書に文言の定めがない(必要性のみ)ため、仮。
    static let disclaimer =
        "【仮】本情報は投資の助言ではありません。投資の判断はご自身で行ってください。"

    /// 法務確認待ちの文言(確定したら削除する)。
    static let provisionalTexts: [String] = [independentCalculationNote, scopeNote, disclaimer]

    /// 画面の状態別(ゲート・エラー)の文言。
    static func gateText(_ reason: MarketGateReason) -> String {
        switch reason {
        case .notEntitled: return "この機能はご利用のプランでは表示できません"
        case .rolloutClosed: return "この機能は現在公開していません"
        case .dataRightsUnconfirmed: return "データの利用権の確認が済むまで表示できません"
        }
    }

    static func preparingText(_ reason: MarketPreparingReason) -> String {
        switch reason {
        case .unsupportedPair: return "このペアの市場分析は準備中です"
        case .noData: return preparing
        }
    }

    static func failureText(_ failure: MarketAnalysisFailure) -> String {
        switch failure {
        case .notConfigured: return "接続先が設定されていません"
        case .unauthorized: return "ログインの有効期限が切れました。もう一度ログインしてください"
        case .forbidden: return "この操作は許可されていません"
        case .notEntitled: return gateText(.notEntitled)
        case .dataRightsUnconfirmed: return gateText(.dataRightsUnconfirmed)
        case .notFound: return "データが見つかりませんでした"
        case .rateLimited: return "アクセスが集中しています。しばらくしてからお試しください"
        case .validation: return "リクエストに問題がありました"
        case .serverUnavailable: return "サーバーが一時的に利用できません"
        case .transport: return "通信に失敗しました"
        case .decoding: return "データの読み込みに失敗しました"
        case .unexpectedStatus: return "サーバーから想定外の応答がありました"
        case .allFetchesFailed: return "データを取得できませんでした"
        case .unknown: return "読み込みに失敗しました"
        }
    }
}

import Foundation

/// 価格帯分析の取得失敗の分類(既存 `APIError` の上に載せる。`APIClient`・`APIError` は変更しない)。
/// 権利ゲート(403 DATA_RIGHTS_UNCONFIRMED)とフラグ OFF(404 NOT_FOUND)は失敗ではなく専用の状態にする(`PriceBandState`)。
enum PriceBandFailure: Equatable {
    /// バックエンドの接続先が未設定。
    case notConfigured
    /// `404 FX_PAIR_NOT_FOUND`。
    case pairNotFound
    /// `422 VALIDATION_ERROR`(リクエストの値が不正。端末側の不具合)。
    case invalidRequest
    /// `429 RATE_LIMITED`。
    case rateLimited
    /// 5xx(`INTERNAL_ERROR` / `SERVICE_UNAVAILABLE`)。
    case serverUnavailable
    /// 権限なし・認証切れ・プラン対象外(権利ゲートとは別)。
    case accessDenied
    /// 通信失敗。
    case network
    /// 応答の読み取りに失敗(形が想定と違う)。
    case decoding
    /// 想定外の状態コード・コード。
    case unexpected
}

enum PriceBandPreparingReason: Equatable {
    /// まだ取得を始めていない。
    case notLoaded
    /// 選んだ時間足がサーバー側で未対応(週足。backend に 1w の resample が無い)。通信しない。
    case timeframeNotSupported
}

/// 価格帯分析画面の状態。`loaded` になるのは取得が成功したときだけ(権利ゲート・フラグ OFF・エラーでは価格を持たない)。
enum PriceBandState: Equatable {
    case preparing(PriceBandPreparingReason)
    case loading
    /// 成功(価格帯が 0 件でも成功)。
    case loaded(PriceBandSnapshot)
    /// `403 DATA_RIGHTS_UNCONFIRMED`(価格データの権利が確認できていない)。「準備中」扱いの表示の想定(文言はオーナー決定)。
    case rightsGate
    /// `404 NOT_FOUND`(サーバーのフラグ OFF)。機能が無いものとして扱う。
    case featureOff
    case insufficientData(PriceBandInsufficientReason)
    case error(PriceBandFailure)

    var isLoaded: Bool {
        if case .loaded = self { return true }
        return false
    }

    /// 価格・価格帯の数値を持っているか(`loaded` だけ)。
    var snapshot: PriceBandSnapshot? {
        if case .loaded(let snapshot) = self { return snapshot }
        return nil
    }
}

/// エラー → 状態の分類(純ロジック)。
enum PriceBandErrorClassifier {
    static func state(forError error: Error) -> PriceBandState {
        // community 経路の reason つきエラーは中身を取り出す。
        let resolved: Error = (error as? APIErrorWithReason)?.underlying ?? error
        guard let apiError = resolved as? APIError else {
            return .error(.unexpected)
        }
        switch apiError {
        case .notConfigured:
            return .error(.notConfigured)
        case .transport:
            return .error(.network)
        case .decoding:
            return .error(.decoding)
        case .unexpectedStatus:
            return .error(.unexpected)
        case .server(let code, _, _):
            return state(forServerCode: code)
        }
    }

    static func state(forServerCode code: APIErrorCode) -> PriceBandState {
        switch code {
        case .dataRightsUnconfirmed:
            return .rightsGate
        case .notFound:
            return .featureOff
        case .fxPairNotFound:
            return .error(.pairNotFound)
        case .validationError:
            return .error(.invalidRequest)
        case .rateLimited:
            return .error(.rateLimited)
        case .internalError, .serviceUnavailable:
            return .error(.serverUnavailable)
        case .unauthorized, .forbidden, .featureNotEntitled, .subscriptionRequired, .planLimitExceeded:
            return .error(.accessDenied)
        case .conflict, .eventNotFound, .indicatorNotFound, .speechNotFound, .speakerNotFound:
            return .error(.unexpected)
        }
    }
}

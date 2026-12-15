import Foundation

// 利用者が自分で引く価格帯(端末内だけに保存する。サーバーには送らない・同期しない)。
// サーバー保存・端末をまたぐ同期・共有は後続の作業(オーナー判断)。AI が推定した帯とは別のモデルで、混ぜない。

struct UserPriceBand: Codable, Equatable, Identifiable {
    let id: UUID
    var lower: Double
    var upper: Double
    var createdAt: Date
    /// 種類(支持帯/抵抗帯)。以前の保存データには無いので nil のことがある(その場合は現在価格との位置で決める)。
    var kind: PriceBandKind?

    init(id: UUID = UUID(), lower: Double, upper: Double, createdAt: Date = Date(), kind: PriceBandKind? = nil) {
        self.id = id
        self.lower = lower
        self.upper = upper
        self.createdAt = createdAt
        self.kind = kind
    }

    /// 種類が未設定なら、現在価格より上=抵抗帯、下=支持帯、中=現在価格の帯。
    func effectiveKind(currentPrice: Double) -> PriceBandKind {
        if let kind { return kind }
        switch position(currentPrice: currentPrice) {
        case .above: return .resistance
        case .below: return .support
        case .containsCurrent: return .atPrice
        }
    }

    var center: Double { (lower + upper) / 2 }
    var width: Double { upper - lower }

    /// 現在価格との位置関係(数値は持たない)。
    func position(currentPrice: Double) -> PriceBandPosition {
        PriceBandMapper.position(lower: lower, upper: upper, currentPrice: currentPrice)
    }
}

enum UserPriceBandEditError: Error, Equatable {
    /// 非有限・0 以下の価格。
    case invalidPrice
    /// 1 通貨ペアあたりの上限(`UserPriceBandEditor.maxPerSymbol`)を超える。
    case limitReached
    /// 指定した帯がない。
    case notFound
}

enum PriceBandMoveDirection: Equatable {
    case up
    case down
}

/// 利用者の帯の編集(純ロジック。追加・移動・リサイズ・削除)。値の検証だけで、保存は `UserPriceBandStore`。
enum UserPriceBandEditor {
    static let maxPerSymbol = 20
    /// 帯の最小幅(価格に対する割合)。幅 0 の帯は作らない。
    static let minWidthRatio: Double = 0.0001

    /// 上下が逆なら入れ替え、幅が最小未満なら中心に合わせて広げる。価格が不正なら nil。
    static func normalized(lower: Double, upper: Double) -> (lower: Double, upper: Double)? {
        guard lower.isFinite, upper.isFinite, lower > 0, upper > 0 else { return nil }
        var low = min(lower, upper)
        var high = max(lower, upper)
        let minWidth = ((low + high) / 2) * minWidthRatio
        if high - low < minWidth {
            let center = (low + high) / 2
            low = center - minWidth / 2
            high = center + minWidth / 2
        }
        guard low > 0 else { return nil }
        return (low, high)
    }

    static func add(
        _ bands: [UserPriceBand], lower: Double, upper: Double, kind: PriceBandKind? = nil,
        now: Date = Date(), id: UUID = UUID()
    ) -> Result<[UserPriceBand], UserPriceBandEditError> {
        guard bands.count < maxPerSymbol else { return .failure(.limitReached) }
        guard let range = normalized(lower: lower, upper: upper) else { return .failure(.invalidPrice) }
        return .success(bands + [UserPriceBand(id: id, lower: range.lower, upper: range.upper, createdAt: now, kind: kind)])
    }

    /// 価格と種類をまとめて直す(修正)。
    static func edit(
        _ bands: [UserPriceBand], id: UUID, lower: Double, upper: Double, kind: PriceBandKind?
    ) -> Result<[UserPriceBand], UserPriceBandEditError> {
        switch resize(bands, id: id, lower: lower, upper: upper) {
        case .failure(let error):
            return .failure(error)
        case .success(var updated):
            if let index = updated.firstIndex(where: { $0.id == id }) {
                updated[index].kind = kind
            }
            return .success(updated)
        }
    }

    /// 現在価格を中心にした帯を足す(幅は価格の `widthRatio`、既定 0.1%)。
    static func addAround(
        _ bands: [UserPriceBand], currentPrice: Double, widthRatio: Double = 0.001, now: Date = Date(), id: UUID = UUID()
    ) -> Result<[UserPriceBand], UserPriceBandEditError> {
        guard currentPrice.isFinite, currentPrice > 0 else { return .failure(.invalidPrice) }
        let half = currentPrice * widthRatio / 2
        return add(bands, lower: currentPrice - half, upper: currentPrice + half, now: now, id: id)
    }

    /// 帯の幅ぶん上下に動かす。
    static func move(
        _ bands: [UserPriceBand], id: UUID, direction: PriceBandMoveDirection
    ) -> Result<[UserPriceBand], UserPriceBandEditError> {
        guard let index = bands.firstIndex(where: { $0.id == id }) else { return .failure(.notFound) }
        let band = bands[index]
        let delta = direction == .up ? band.width : -band.width
        return resize(bands, id: id, lower: band.lower + delta, upper: band.upper + delta)
    }

    static func resize(
        _ bands: [UserPriceBand], id: UUID, lower: Double, upper: Double
    ) -> Result<[UserPriceBand], UserPriceBandEditError> {
        guard let index = bands.firstIndex(where: { $0.id == id }) else { return .failure(.notFound) }
        guard let range = normalized(lower: lower, upper: upper) else { return .failure(.invalidPrice) }
        var result = bands
        result[index].lower = range.lower
        result[index].upper = range.upper
        return .success(result)
    }

    static func remove(_ bands: [UserPriceBand], id: UUID) -> Result<[UserPriceBand], UserPriceBandEditError> {
        guard bands.contains(where: { $0.id == id }) else { return .failure(.notFound) }
        return .success(bands.filter { $0.id != id })
    }
}

/// 端末内の保存(`UserDefaults` に通貨ペアごとの JSON)。読めない・壊れているときは空(落とさない)。
struct UserPriceBandStore {
    static let defaultsKey = "priceBand.userBands.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(symbol: String) -> [UserPriceBand] {
        loadAll()[symbol] ?? []
    }

    func save(_ bands: [UserPriceBand], symbol: String) {
        var all = loadAll()
        if bands.isEmpty {
            all.removeValue(forKey: symbol)
        } else {
            all[symbol] = bands
        }
        guard let data = try? JSONEncoder().encode(all) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    private func loadAll() -> [String: [UserPriceBand]] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([String: [UserPriceBand]].self, from: data) else {
            return [:]
        }
        return decoded
    }
}

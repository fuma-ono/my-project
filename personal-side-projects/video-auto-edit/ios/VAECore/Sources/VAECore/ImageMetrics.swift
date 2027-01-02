import Foundation

/// 灰色の画像(0〜255、行優先)
public struct GrayImage: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height, "画素数が幅×高さと合いません")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// RGBA(8 bit、行優先、premultiplied でも可)から灰色にする。OpenCV の RGB2GRAY と同じ係数
    public static func fromRGBA(_ rgba: [UInt8], width: Int, height: Int, bytesPerRow: Int? = nil) -> (gray: GrayImage, saturation: Double) {
        let bpr = bytesPerRow ?? width * 4
        var g = [UInt8](repeating: 0, count: width * height)
        var satSum = 0.0
        rgba.withUnsafeBufferPointer { p in
            for y in 0..<height {
                let row = y * bpr
                for x in 0..<width {
                    let i = row + x * 4
                    let r = Double(p[i]), gg = Double(p[i + 1]), b = Double(p[i + 2])
                    g[y * width + x] = UInt8(min(255, max(0, (0.299 * r + 0.587 * gg + 0.114 * b).rounded())))
                    let mx = max(r, gg, b), mn = min(r, gg, b)
                    satSum += mx > 0 ? (mx - mn) / mx * 255 : 0
                }
            }
        }
        return (GrayImage(width: width, height: height, pixels: g), satSum / Double(max(1, width * height)))
    }
}

/// 画質の物差し(Python の analyze.frame_stats と同じ考え方。OpenCV を使わず素直に計算する)
public enum ImageMetrics {
    /// 鮮明さ: ラプラシアン(4 近傍)の分散。cv2.Laplacian(ksize=1) と同じ核。端の 1 画素は除く
    public static func laplacianVariance(_ img: GrayImage) -> Double {
        let w = img.width, h = img.height
        guard w >= 3, h >= 3 else { return 0 }
        var sum = 0.0, sum2 = 0.0
        let n = Double((w - 2) * (h - 2))
        img.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let c = Int(p[y * w + x])
                    let v = Int(p[(y - 1) * w + x]) + Int(p[(y + 1) * w + x]) + Int(p[y * w + x - 1]) + Int(p[y * w + x + 1]) - 4 * c
                    let d = Double(v)
                    sum += d
                    sum2 += d * d
                }
            }
        }
        let mean = sum / n
        return max(0, sum2 / n - mean * mean)
    }

    public static func mean(_ img: GrayImage) -> Double {
        var s = 0
        for v in img.pixels { s += Int(v) }
        return Double(s) / Double(max(1, img.pixels.count))
    }

    /// 明るさのます目の数(縦横それぞれ)。Python の `analyze.BRIGHT_GRID` と同じ(Q-36)
    public static let brightGridN = 8

    /// 灰色画像を縦横 n 等分したます目ごとの明るさの平均(0〜255、小数 1 桁)。上の行から、各行は左から(n × n 個)。
    /// ます目の境目は k × 長さ / n(整数の割り算)。Python の `analyze.bright_grid` と同じ(Q-36)。
    /// 書き出しで見える範囲(切り抜いた窓・ぼかした余白)の明るさを、ここから求める(`RenderPlanner.shownBrightness`)
    public static func brightGrid(_ img: GrayImage, n: Int = brightGridN) -> [Double] {
        let w = img.width, h = img.height
        if w < n || h < n {                                      // 小さすぎる画像(空のます目ができる)は全体の明るさ
            return [Double](repeating: (mean(img) * 10).rounded() / 10, count: n * n)
        }
        var out = [Double](repeating: 0, count: n * n)
        img.pixels.withUnsafeBufferPointer { p in
            for r in 0..<n {
                let y0 = r * h / n, y1 = (r + 1) * h / n
                for c in 0..<n {
                    let x0 = c * w / n, x1 = (c + 1) * w / n
                    var s = 0
                    for y in y0..<y1 {
                        let row = y * w
                        for x in x0..<x1 { s += Int(p[row + x]) }
                    }
                    let m = Double(s) / Double((y1 - y0) * (x1 - x0))
                    out[r * n + c] = (m * 10).rounded() / 10
                }
            }
        }
        return out
    }

    /// 画の変化: 同じ大きさの 2 枚の差の絶対値の平均
    public static func motion(_ a: GrayImage, _ b: GrayImage) -> Double {
        guard a.width == b.width, a.height == b.height, !a.pixels.isEmpty else { return 0 }
        var s = 0
        a.pixels.withUnsafeBufferPointer { pa in
            b.pixels.withUnsafeBufferPointer { pb in
                for i in 0..<pa.count { s += abs(Int(pa[i]) - Int(pb[i])) }
            }
        }
        return Double(s) / Double(a.pixels.count)
    }

    /// 見た目の特徴(場面の切れ目・ほぼ同じ場面の判定に使う)。
    /// 画面を grid × grid に分けたマスごとの R・G・B の平均を並べ、長さ 1 にする(normalizedCentered)。
    /// Python の CLIP の埋め込みの代わり(意味は分からない。色と配置が同じなら似ていると判定する)
    public static func signature(rgba: [UInt8], width: Int, height: Int, bytesPerRow: Int? = nil, grid: Int = 8) -> [Double] {
        let bpr = bytesPerRow ?? width * 4
        var v = [Double](repeating: 0, count: grid * grid * 3)
        var cnt = [Double](repeating: 0, count: grid * grid)
        let step = max(1, min(width, height) / (grid * 8))      // すべての画素を見なくてよい(速さ)
        rgba.withUnsafeBufferPointer { p in
            var y = 0
            while y < height {
                let gy = min(grid - 1, y * grid / height)
                var x = 0
                while x < width {
                    let gx = min(grid - 1, x * grid / width)
                    let i = y * bpr + x * 4
                    let k = gy * grid + gx
                    v[k * 3] += Double(p[i])
                    v[k * 3 + 1] += Double(p[i + 1])
                    v[k * 3 + 2] += Double(p[i + 2])
                    cnt[k] += 1
                    x += step
                }
                y += step
            }
        }
        for k in 0..<(grid * grid) where cnt[k] > 0 {
            for c in 0..<3 { v[k * 3 + c] /= cnt[k] }
        }
        return normalizedCentered(v)
    }

    /// 中間の明るさ(128)を引き、定数の成分を 1 つ足して長さ 1 にする。
    /// 画面ごとの平均を引く(相関)方法は、空のような模様の少ない画面で向きが不安定になりやすいので、固定の値を引く(実機の素材では未校正)
    public static func normalizedCentered(_ v: [Double]) -> [Double] {
        guard !v.isEmpty else { return v }
        var c = v.map { ($0 - 128) / 128 }
        c.append(0.05)
        let norm = sqrt(c.reduce(0) { $0 + $1 * $1 })
        return c.map { $0 / norm }
    }
}

/// ベクトルの内積(どちらも長さ 1 なら cos 類似度)
@inline(__always) public func dot(_ a: [Double], _ b: [Double]) -> Double {
    var s = 0.0
    for i in 0..<min(a.count, b.count) { s += a[i] * b[i] }
    return s
}

/// フレームの特徴の平均を長さ 1 にする
public func meanNormalized(_ rows: ArraySlice<[Double]>) -> [Double] {
    guard let first = rows.first else { return [] }
    var acc = [Double](repeating: 0, count: first.count)
    for r in rows { for i in 0..<min(acc.count, r.count) { acc[i] += r[i] } }
    let norm = sqrt(acc.reduce(0) { $0 + $1 * $1 })
    return norm > 1e-9 ? acc.map { $0 / norm } : acc
}

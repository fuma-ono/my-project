import Foundation

/// 端末の空き容量(「大事な用途」に使える量。iOS が消してよいキャッシュを含む)。
/// 写真から動画を受け取る前・書き出しの前に確かめ、足りなければ長く待たせずに「空き容量が足りません」と知らせる
/// (前は、書き出しの最後で失敗するまで分からず、受け取りの失敗は「iCloudにある動画は…」と別の理由に見えた)
final class DiskSpace: @unchecked Sendable {
    static let shared = DiskSpace()

    /// これより少なければ「空き容量が足りない」とみなす(受け取りに失敗したときの理由の判断)
    static let lowThreshold: Int64 = 200_000_000
    /// 写真から受け取るときに、動画の大きさのほかに残しておく量
    static let importMargin: Int64 = 50_000_000

    private let lock = NSLock()
    private var fixed: Int64?

    /// テスト用: 空き容量をこの値とみなす(nil で本当の値に戻す)
    func setForTesting(_ bytes: Int64?) {
        lock.lock()
        fixed = bytes
        lock.unlock()
    }

    /// 空き(バイト)。わからなければ nil(そのときは確かめずに進める)
    var available: Int64? {
        lock.lock()
        let f = fixed
        lock.unlock()
        if let f { return f }
        let url = FileManager.default.temporaryDirectory
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else { return nil }
        return v.volumeAvailableCapacityForImportantUsage
    }

    /// bytes を置ける(空きが分からなければ true)
    func hasRoom(for bytes: Int64) -> Bool {
        guard let a = available else { return true }
        return a >= bytes
    }

    /// 空きが少ない(分からなければ false)
    var isLow: Bool {
        guard let a = available else { return false }
        return a < Self.lowThreshold
    }

    /// 書き出しに要るおおよその量: 動画(1080p の H.264。1 秒 3 MB を上限の見込みに)+ 音の一時ファイル(48 kHz・2 ch・32 bit、
    /// 1 秒 384 KB)+ 50 MB。実際の大きさは実機で確かめる(IOS_APP.md のチェックリスト)
    static func neededForExport(seconds: Double) -> Int64 {
        let s = seconds.isFinite ? max(0, seconds) : 0
        return Int64(s * (3_000_000 + 384_000)) + 50_000_000
    }
}

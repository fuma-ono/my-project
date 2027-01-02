import Foundation
import SwiftUI
import UIKit

/// 「シェアする」の行の行き先(2026-12-31、オーナーの原画「これも再現して」)。
/// アプリが自分で投稿することは無い(SDK・アカウントの連携・通信は使わない)。動画を写真に保存してから、
/// - Instagram: 公開されている口 `instagram://library?LocalIdentifier=<写真の目印>` で Instagram を開く(保存した動画を選んだ状態の
///   Instagram の投稿の画面。Instagram が無ければ iOS の共有の画面)
/// - TikTok・YouTube: 動画を渡してアプリを開く公開された口が無い(TikTok は Share Kit = 開発者の登録と SDK が要る)ので、
///   iOS の共有の画面を開く(入っていれば、そこに TikTok・YouTube が出る。写真に保存したので、アプリの中から選んでも投稿できる)
enum SocialTarget: String, CaseIterable, Identifiable, Sendable {
    case instagram, tiktok, youtube

    var id: String { rawValue }

    /// サービスの名前(原画の書き方)
    var name: String {
        switch self {
        case .instagram: return "Instagram"
        case .tiktok: return "TikTok"
        case .youtube: return "YouTube"
        }
    }

    /// 行の補足(原画の文のまま)
    var detail: String {
        switch self {
        case .instagram: return "写真やリールで投稿できます"
        case .tiktok: return "短い動画として投稿できます"
        case .youtube: return "動画として投稿できます"
        }
    }

    /// 原画から切り出した印(tools/owner_screens.py の EXTRA_CROPS。公式の素材は IOS_APP.md の条件で差し替える)
    var logo: String {
        switch self {
        case .instagram: return "OwnerLogoInstagram"
        case .tiktok: return "OwnerLogoTikTok"
        case .youtube: return "OwnerLogoYouTube"
        }
    }

    var identifier: String { "share-\(rawValue)" }
}

enum SocialShare {
    /// 「入っているか」を確かめる口(Info.plist の LSApplicationQueriesSchemes。Instagram だけ)
    static let querySchemes = ["instagram"]

    /// どう渡すか
    enum Plan: Equatable {
        /// このアドレスでアプリを開く
        case openApp(URL)
        /// iOS の共有の画面を開く
        case shareSheet
    }

    /// Instagram の投稿の画面を、写真の中の動画を選んだ状態で開くアドレス(Instagram の公開された iPhone のフック)
    static func instagramURL(localID: String) -> URL? {
        let id = localID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? localID
        return URL(string: "instagram://library?LocalIdentifier=\(id)")
    }

    /// 行き先と、写真の目印・アプリが入っているかから、どう渡すか(画面から分けてテストする)
    static func plan(_ target: SocialTarget, localID: String?, canOpen: (URL) -> Bool) -> Plan {
        guard target == .instagram, let localID, let url = instagramURL(localID: localID), canOpen(url) else { return .shareSheet }
        return .openApp(url)
    }

    /// 画面の下に少しのあいだ出す知らせ(何をしたか)。saved: 写真に保存できた。
    /// hasLocalID: 写真の中の動画の目印を受け取れた(無いと Instagram の口は使えないが、Instagram が無いのではない)。
    /// 2027-01-01 QA: 写真に保存できなかった・目印が無いときも「Instagramが見つかりません」と出ていた(本当の理由と違う)
    static func note(_ target: SocialTarget, plan: Plan, saved: Bool, hasLocalID: Bool = true) -> String {
        let head = saved ? "写真に保存しました。" : "写真に保存できなかったので、"
        switch plan {
        case .openApp:
            return head + "\(target.name)を開きます"
        case .shareSheet:
            guard saved else { return head + "共有の画面を開きます" }
            if target == .instagram && hasLocalID { return head + "共有の画面を開きます（Instagramが見つかりません）" }
            return head + "共有の画面で「\(target.name)」を選んでください"
        }
    }

    /// 行を押した後にすること(どう渡すかと、知らせの文)。installed: Instagram の口を開けるか(canOpenURL)
    static func outcome(_ target: SocialTarget, saved: Bool, localID: String?, installed: (URL) -> Bool) -> (plan: Plan, note: String) {
        let id = saved ? localID : nil
        let p = Self.plan(target, localID: id, canOpen: installed)
        return (p, note(target, plan: p, saved: saved, hasLocalID: id != nil))
    }
}

/// iOS の共有の画面(UIActivityViewController)。行から開くとき(ShareLink は押した時にしか開けないため)
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    /// 共有の画面が閉じたとき(送った・閉じた)。シートの表示の状態を戻す(戻さないと、空のシートが残ることがある)
    var onComplete: () -> Void = {}

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in onComplete() }
        return vc
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

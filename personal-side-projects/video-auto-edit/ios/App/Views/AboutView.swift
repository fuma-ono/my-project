import SwiftUI

/// アプリの情報(App Store の審査の指針 5.1.1(i): アプリの中からプライバシーポリシーを見られるようにする)
enum AppInfo {
    /// アプリの名前(Info.plist の CFBundleDisplayName と同じ)と、App Store の名前
    static let displayName = "Clipwrap"
    static let storeName = "Clipwrap - 撮った動画をAIで1本に"
    /// App Store のサブタイトル(App Store Connect で設定する。30 文字まで)
    static let subtitle = "選ぶだけ。日常の動画がいい感じの1本に"
    /// アプリの説明(コンセプト: 撮りっぱなしの日常の動画を、選ぶだけでいい感じの 1 本に。オーナー承認 2026-12-23)
    static let summary = "撮りっぱなしの日常の動画を、選ぶだけでいい感じの1本に。AIが良い場面を選び、音楽・会話の字幕・撮影日のタイトルを付けてまとめます。"
    /// 値段(v1 は無料。アプリ内課金・有料版は無い。オーナー承認 2026-12-19)
    static let pricing = "すべての機能を無料で使えます（アプリ内課金はありません）。"

    /// プライバシーポリシーの公開ページ。**公開の前にオーナーが決めて、ここだけを設定する**(まだ無いので nil。
    /// nil の間は「このアプリについて」にプライバシーポリシーの行を出さない。「準備中」とは出さない = 審査で未完成に見えないように)。
    /// アプリはこのページを読み込まない(押したときに Safari で開くだけ。アプリから外への通信はしない)
    static let privacyPolicyURL: URL? = nil

    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        return "\(v) (\(b))"
    }

    /// 画面に出すプライバシーの要点(PrivacyInfo.xcprivacy・Info.plist の許可の文言と同じ内容)
    static let privacyPoints = [
        "動画の分析・編集・書き出しは、すべてこの端末の中で行います。動画・音声・写真を外部に送りません。",
        "動画は「写真」から選んだものだけを読みます（写真ライブラリ全体を読む許可は求めません）。",
        "完成した動画の保存には「写真」への追加の許可だけを使います。",
        "字幕のための音声認識は、端末の中で認識できるときだけ使います（音声をAppleのサーバーにも送りません）。",
        "広告・トラッキング・アカウント登録・利用状況の収集はありません。",
    ]
    /// 要点ごとのアイコン(端末の中で処理・選んだものだけ・追加の許可だけ・音声認識・広告やトラッキングなし)
    static let privacyIcons = ["cpu", "photo.on.rectangle", "square.and.arrow.down", "waveform", "hand.raised"]
}

/// このアプリについて(2026-12-30 からオーナーの原画の 3 画面と同じ見た目): 左上に原画の板の角の光(ホームの左上の印の所と同じ)、
/// その上にアプリアイコンと名前、柿色の縦の棒の見出しと暗いガラスのカード
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.top, 8)
                    VStack(alignment: .leading, spacing: 0) {
                        infoRow("アプリ", AppInfo.displayName)
                        divider
                        infoRow("バージョン", AppInfo.version)
                            .accessibilityIdentifier("aboutVersion")
                        divider
                        Text(AppInfo.summary)
                            .foregroundStyle(OwnerArt.text)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 12)
                        divider
                        Text(AppInfo.pricing)
                            .foregroundStyle(OwnerArt.text)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 12)
                            .accessibilityIdentifier("aboutPricing")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassFill(radius: OwnerArt.cardRadius))
                    .padding(.top, 24)

                    OwnerSectionHeader("プライバシー")
                        .padding(.top, 28)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(AppInfo.privacyPoints.indices, id: \.self) { i in
                            if i > 0 { divider }
                            privacyRow(i)
                        }
                        if let url = AppInfo.privacyPolicyURL {
                            divider
                            Link(destination: url) {
                                Label("プライバシーポリシー", systemImage: "doc.text")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(OwnerArt.orange)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .accessibilityIdentifier("privacyPolicyLink")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassFill(radius: OwnerArt.cardRadius))
                    .padding(.top, 12)

                    OwnerSectionHeader("音楽")
                        .padding(.top, 28)
                    Text("音楽はアプリの中でその場で作っています（ほかの人の音源は使っていません）。")
                        .foregroundStyle(OwnerArt.text)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .ownerCard()
                        .padding(.top, 12)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background {
                // 左上の光(ホームの左上の印の後ろと同じ所)。見出しの行の文字は光の薄い所に来る
                OwnerCornerGlow(topLeading: true, bottomTrailing: false, strength: 0.85, scale: 0.8)
            }
            .navigationTitle("このアプリについて")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .ownerSheet()
    }

    /// 見出しの行: アプリアイコン・名前・バージョン
    private var header: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                                  : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            BrandMark(size: 64)
                .shadow(color: OwnerArt.buttonGlow.opacity(0.35), radius: 12)
            VStack(alignment: .leading, spacing: 4) {
                Text(AppInfo.displayName)
                    .font(.title.weight(.heavy))
                    .foregroundStyle(OwnerArt.text)
                Text("バージョン\(AppInfo.version)")
                    .font(.subheadline)
                    .foregroundStyle(OwnerArt.textSoft)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
    }

    /// 名前と値の行(前の LabeledContent と同じ読み上げ: 名前、値)
    private func infoRow(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(OwnerArt.text)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(OwnerArt.textSoft).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 44)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func privacyRow(_ i: Int) -> some View {
        HStack(alignment: .top, spacing: 14) {
            OwnerIconBadge(systemName: AppInfo.privacyIcons.indices.contains(i) ? AppInfo.privacyIcons[i] : "lock.shield",
                           size: 30, font: .subheadline.weight(.semibold))
            Text(AppInfo.privacyPoints[i])
                .foregroundStyle(OwnerArt.text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

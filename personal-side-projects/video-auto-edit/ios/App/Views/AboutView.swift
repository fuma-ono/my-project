import SwiftUI

/// アプリの情報(App Store の審査の指針 5.1.1(i): アプリの中からプライバシーポリシーを見られるようにする)
enum AppInfo {
    /// アプリの名前(Info.plist の CFBundleDisplayName と同じ)と、App Store の名前
    static let displayName = "Clipwrap"
    static let storeName = "Clipwrap - 撮った動画をAIで1本に"
    /// App Store のサブタイトル(App Store Connect で設定する。30 文字まで)
    static let subtitle = "選ぶだけ。日常の動画がいい感じの1本に"
    /// アプリの説明(コンセプト: 撮りっぱなしの日常の動画を、選ぶだけでいい感じの 1 本に。オーナー承認 2026-12-23)
    static let summary = "撮りっぱなしの日常の動画を、選ぶだけでいい感じの 1 本に。AI が良い場面を選び、音楽・会話の字幕・撮影日のタイトルを付けてまとめます。"
    /// 値段(v1 は無料。アプリ内課金・有料版は無い。オーナー承認 2026-12-19)
    static let pricing = "すべての機能を無料で使えます(アプリ内課金はありません)。"

    /// プライバシーポリシーの公開ページ。**公開の前にオーナーが決めて設定する**(まだ無いので nil。nil の間は「準備中」と出す)。
    /// アプリはこのページを読み込まない(押したときに Safari で開くだけ。アプリから外への通信はしない)
    static let privacyPolicyURL: URL? = nil

    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        return "\(v)(\(b))"
    }

    /// 画面に出すプライバシーの要点(PrivacyInfo.xcprivacy・Info.plist の許可の文言と同じ内容)
    static let privacyPoints = [
        "動画の分析・編集・書き出しは、すべてこの端末の中で行います。動画・音声・写真を外部に送りません。",
        "動画は「写真」から選んだものだけを読みます(写真ライブラリ全体を読む許可は求めません)。",
        "完成した動画の保存には「写真」への追加の許可だけを使います。",
        "字幕のための音声認識は、端末の中で認識できるときだけ使います(音声を Apple のサーバーにも送りません)。",
        "広告・トラッキング・アカウント登録・利用状況の収集はありません。",
    ]
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("アプリ", value: AppInfo.displayName)
                    LabeledContent("バージョン", value: AppInfo.version)
                        .accessibilityIdentifier("aboutVersion")
                    Text(AppInfo.summary)
                    Text(AppInfo.pricing)
                        .accessibilityIdentifier("aboutPricing")
                }
                Section("プライバシー") {
                    ForEach(AppInfo.privacyPoints, id: \.self) { p in
                        Label(p, systemImage: "lock.shield")
                    }
                    if let url = AppInfo.privacyPolicyURL {
                        Link(destination: url) {
                            Label("プライバシーポリシー", systemImage: "doc.text")
                        }
                        .accessibilityIdentifier("privacyPolicyLink")
                    } else {
                        Label("プライバシーポリシー(公開の準備中です)", systemImage: "doc.text")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("privacyPolicyPending")
                    }
                }
                Section("音楽") {
                    Text("BGM はアプリの中でその場で作曲・合成しています(ほかの人の音源は使っていません)。")
                }
            }
            .navigationTitle("このアプリについて")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}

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

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // 見出しの行: アプリアイコンの形・名前・バージョン
                    HStack(spacing: 16) {
                        BrandMark(size: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AppInfo.displayName)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(Palette.textPrimary)
                            Text("バージョン\(AppInfo.version)")
                                .font(.subheadline)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                .listRowBackground(Palette.surface)
                Section {
                    LabeledContent("アプリ", value: AppInfo.displayName)
                    LabeledContent("バージョン", value: AppInfo.version)
                        .accessibilityIdentifier("aboutVersion")
                    Text(AppInfo.summary)
                        .foregroundStyle(Palette.textPrimary)
                    Text(AppInfo.pricing)
                        .foregroundStyle(Palette.textPrimary)
                        .accessibilityIdentifier("aboutPricing")
                }
                .listRowBackground(Palette.surface)
                Section("プライバシー") {
                    ForEach(AppInfo.privacyPoints.indices, id: \.self) { i in
                        Label {
                            Text(AppInfo.privacyPoints[i])
                                .foregroundStyle(Palette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: AppInfo.privacyIcons.indices.contains(i) ? AppInfo.privacyIcons[i] : "lock.shield")
                                .foregroundStyle(Palette.accent)
                        }
                    }
                    if let url = AppInfo.privacyPolicyURL {
                        Link(destination: url) {
                            Label("プライバシーポリシー", systemImage: "doc.text")
                        }
                        .accessibilityIdentifier("privacyPolicyLink")
                    }
                }
                .listRowBackground(Palette.surface)
                Section("音楽") {
                    Text("音楽はアプリの中でその場で作っています（ほかの人の音源は使っていません）。")
                        .foregroundStyle(Palette.textPrimary)
                }
                .listRowBackground(Palette.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("このアプリについて")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .appSheet()
    }
}

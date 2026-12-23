import SwiftUI
import VAECore

/// C 処理中(全画面)。最初の作成と、できあがりの書き出し直し(字幕・音楽・場面・SNS 用)で共通
struct WorkingView: View {
    @ObservedObject var model: EditorModel
    @State private var confirmCancel = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 20)
            thumbnails
            VStack(spacing: 14) {
                Text(model.workTitle)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
                    .tint(Color.accentColor)
                    .frame(maxWidth: 420)
                    .accessibilityLabel("進み具合")
                    .accessibilityValue("\(Int(model.progress * 100))パーセント、\(model.status)")
                    .accessibilityIdentifier("progress")
                Text(model.status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("workStatus")
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 20)
            VStack(spacing: 12) {
                Label("アプリを閉じると止まります", systemImage: "iphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("中止", role: .cancel) { confirmCancel = true }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityIdentifier("cancelEdit")
                    .accessibilityHint("作るのを途中でやめます")
            }
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .confirmationDialog("作るのを中止しますか？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("中止する", role: .destructive) { model.cancel() }
            Button("続ける", role: .cancel) {}
        }
    }

    /// 使う動画の小さな絵(並べた動画。書き出し直しのときは、できあがりの絵)
    @ViewBuilder
    private var thumbnails: some View {
        let clips = model.usableClips.filter { $0.thumbnail != nil }
        if !clips.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    ForEach(clips.prefix(5)) { c in ClipThumbnail(clip: c, width: 96) }
                }
                HStack(spacing: 10) {
                    ForEach(clips.prefix(2)) { c in ClipThumbnail(clip: c, width: 96) }
                }
            }
            .padding(.horizontal, 16)
            .accessibilityHidden(true)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
        }
    }
}

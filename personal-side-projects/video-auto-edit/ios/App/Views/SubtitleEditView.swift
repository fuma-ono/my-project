import AVKit
import SwiftUI
import VAECore

/// E 字幕を直す: 上に小さな動画、下に字幕の一覧。行を押すとその場面から再生。文字を直す・左にスワイプで消す →
/// 「反映する」で書き出し直す(解析・場面の選び直しはしない)
struct SubtitleEditView: View {
    let videoURL: URL
    let videoSize: CGSize
    let layout: SubtitleLayout
    /// 今の動画に入れてある直し(これと同じなら書き出し直さない)
    let applied: SubtitleEditList
    let onApply: (SubtitleEditList) -> Void
    @State private var edits: SubtitleEditList
    @StateObject private var player = LoopingPlayer()
    @State private var confirmDiscard = false
    @FocusState private var focused: Int?
    @Environment(\.dismiss) private var dismiss

    init(videoURL: URL, videoSize: CGSize, edits: SubtitleEditList, layout: SubtitleLayout,
         onApply: @escaping (SubtitleEditList) -> Void) {
        self.videoURL = videoURL
        self.videoSize = videoSize
        self.layout = layout
        self.applied = edits
        self.onApply = onApply
        _edits = State(initialValue: edits)
    }

    private var problem: (id: Int, message: String)? { edits.firstProblem(layout: layout) }
    private var canApply: Bool { edits != applied && problem == nil }
    private var aspect: CGFloat { videoSize.height > 0 ? videoSize.width / videoSize.height : 16.0 / 9.0 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 動画の形のままの大きさにする(横いっぱいの黒い帯を出さない)
                VideoPlayer(player: player.player)
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("できあがった動画")
                List {
                    Section {
                        ForEach(edits.items) { item in
                            row(item)
                        }
                    } header: {
                        Text("押すとその場面から再生します。ごみ箱のボタンか、左にスワイプで消せます")
                            .textCase(nil)
                    }
                    if edits.hasChanges {
                        Section {
                            Button("すべて元に戻す", role: .destructive) { edits.revertAll() }
                                .accessibilityIdentifier("revertAllSubtitles")
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("字幕を直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") {
                        if edits != applied { confirmDiscard = true } else { dismiss() }
                    }
                    .accessibilityIdentifier("cancelSubtitles")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("反映する") {
                        onApply(edits)
                        dismiss()
                    }
                    .disabled(!canApply)
                    .accessibilityIdentifier("rerenderSubtitles")
                    .accessibilityHint("直した字幕で、動画を作り直します")
                }
            }
            .confirmationDialog("直した字幕を破棄しますか？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("破棄する", role: .destructive) { dismiss() }
                Button("直し続ける", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(edits != applied)
        .onAppear { player.load(videoURL, autoplay: false) }
        .onDisappear { player.pause() }
        .onChange(of: focused) { _, id in
            if let id, let item = edits.items.first(where: { $0.id == id }) { player.play(from: item.start) }
        }
    }

    @ViewBuilder
    private func row(_ item: SubtitleEditList.Item) -> some View {
        if item.removed {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.timeLabel(item.start))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Text(item.originalLines.joined(separator: " "))
                        .strikethrough()
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("元に戻す") { edits.restore(item.id) }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("restoreSubtitle-\(item.id)")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(Self.timeLabel(item.start))の字幕、消しました")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Button {
                        player.play(from: item.start)
                    } label: {
                        Label(Self.timeLabel(item.start), systemImage: "play.circle")
                            .font(.caption.monospacedDigit())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(Self.timeLabel(item.start))から再生")
                    if item.isEdited {
                        Text(item.isHidden ? "出さない" : "直した")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Spacer(minLength: 8)
                    if item.isEdited {
                        Button("元の文字") { edits.revert(item.id) }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                    // 左に払うのに気づかない人のために、消すボタンも小さく出す
                    Button {
                        edits.remove(item.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("この字幕を消す")
                    .accessibilityIdentifier("removeSubtitle-\(item.id)")
                }
                TextField("字幕", text: textBinding(item.id), axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .focused($focused, equals: item.id)
                    .accessibilityLabel("\(Self.timeLabel(item.start))の字幕")
                    .accessibilityIdentifier("subtitleField-\(item.id)")
                if let message = SubtitleEditList.problem(item.text, layout: layout) {
                    Text(message).font(.caption).foregroundStyle(.red)
                } else if item.isHidden {
                    Text("空のままにすると、この字幕は出しません").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button {
                    edits.remove(item.id)
                } label: {
                    Label("消す", systemImage: "trash")
                }
                .tint(.red)
            }
        }
    }

    private func textBinding(_ id: Int) -> Binding<String> {
        Binding(
            get: { edits.items.first { $0.id == id }?.text ?? "" },
            set: { edits.setText($0, for: id) }
        )
    }

    /// 完成動画の中の時刻(分:秒.1)
    static func timeLabel(_ t: Double) -> String {
        let m = Int(t) / 60
        let s = t - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }
}

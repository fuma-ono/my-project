import AVKit
import SwiftUI
import VAECore

/// E 字幕を直す(仕様 8.5。2026-12-30 から面はオーナーの原画の暗いガラス・柿色 #FA7A0E): 上に動画、下に字幕ごとのカード。時間のチップを押すとその場面から再生。文字を直す・左にスワイプで消す →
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
                // 上に動画(動画の形のまま、角 12)。その下に説明
                VideoPlayer(player: player.player)
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .accessibilityLabel("できあがった動画")
                Text("押すとその場面から再生します。ごみ箱のボタンか、左にスワイプで消せます")
                    .font(.footnote)
                    .foregroundStyle(OwnerArt.textSoft)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                List {
                    ForEach(edits.items) { item in
                        row(item)
                            .listRowInsets(EdgeInsets(top: 12, leading: 36, bottom: 12, trailing: 36))
                            .listRowSeparator(.hidden)
                            .listRowBackground(rowBackground(item))
                    }
                    if edits.hasChanges {
                        // 2 番目の色(字幕ごとの柿色の「元に戻す」と見分ける。2026-12-25、QA)
                        Button("すべて元に戻す") { edits.revertAll() }
                            .buttonStyle(TextButtonStyle(font: .subheadline.weight(.semibold), color: OwnerArt.textSoft))
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("revertAllSubtitles")
                    }
                }
                .listStyle(.plain)
                .listRowSpacing(12)
                .scrollContentBackground(.hidden)
                .contentMargins(.top, 12, for: .scrollContent)
            }
            .navigationTitle("字幕を直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 上の帯の名前: 大きな文字では両側のボタンに挟まれて「字幕…」と切れたので、小さくしてでも全部出す
                ToolbarItem(placement: .principal) {
                    Text("字幕を直す")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .accessibilityAddTraits(.isHeader)
                }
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
                    .fontWeight(.semibold)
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
        .presentationDetents([.large])
        .ownerSheet()
        .onAppear { player.load(videoURL, autoplay: false) }
        .onDisappear { player.pause() }
        .onChange(of: focused) { _, id in
            if let id, let item = edits.items.first(where: { $0.id == id }) { player.play(from: item.start) }
        }
    }

    /// 字幕ごとのカード(左右 20pt 空ける。原画の暗いガラス)。直した字幕は柿色の縁、消した字幕は退いた面(縁だけ)
    private func rowBackground(_ item: SubtitleEditList.Item) -> some View {
        let shape = RoundedRectangle(cornerRadius: OwnerArt.cardRadius, style: .continuous)
        return Group {
            if item.removed {
                shape.fill(OwnerArt.recessed)
                    .overlay(shape.strokeBorder(OwnerArt.cardEdge, lineWidth: 1))
            } else if item.isEdited {
                GlassFill(radius: OwnerArt.cardRadius)
                    .overlay(shape.strokeBorder(OwnerArt.orange, lineWidth: 1.5))
            } else {
                GlassFill(radius: OwnerArt.cardRadius)
            }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private func row(_ item: SubtitleEditList.Item) -> some View {
        if item.removed {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.timeLabel(item.start))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(OwnerArt.textSoft)
                    Text(item.originalLines.joined(separator: " "))
                        .font(.body)
                        .strikethrough()
                        .foregroundStyle(OwnerArt.textSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("元に戻す") { edits.restore(item.id) }
                    .buttonStyle(TextButtonStyle(font: .subheadline.weight(.semibold)))
                    .accessibilityIdentifier("restoreSubtitle-\(item.id)")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(Self.timeLabel(item.start))の字幕、消しました")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button {
                        player.play(from: item.start)
                    } label: {
                        Label(Self.timeLabel(item.start), systemImage: "play.circle.fill")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(OwnerArt.orange)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressDimStyle(pressed: 0.6))
                    .accessibilityLabel("\(Self.timeLabel(item.start))から再生")
                    if item.isEdited {
                        Text(item.isHidden ? "出さない" : "直した")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(OwnerArt.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(OwnerArt.orangeSoft))
                    }
                    Spacer(minLength: 8)
                    if item.isEdited {
                        Button("元の文字") { edits.revert(item.id) }
                            .buttonStyle(TextButtonStyle(font: .subheadline))
                    }
                    // 左に払うのに気づかない人のために、消すボタンも出す(消すのは元に戻せるので、赤ではなく灰色)
                    Button {
                        edits.remove(item.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.body)
                            .foregroundStyle(OwnerArt.textSoft)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressDimStyle(pressed: 0.6))
                    .accessibilityLabel("この字幕を消す")
                    .accessibilityIdentifier("removeSubtitle-\(item.id)")
                }
                TextField("字幕", text: textBinding(item.id), axis: .vertical)
                    .font(.body)
                    .foregroundStyle(OwnerArt.text)
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .focused($focused, equals: item.id)
                    .accessibilityLabel("\(Self.timeLabel(item.start))の字幕")
                    .accessibilityIdentifier("subtitleField-\(item.id)")
                if let message = SubtitleEditList.problem(item.text, layout: layout) {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Palette.destructiveText)
                } else if item.isHidden {
                    Text("空のままにすると、この字幕は出しません").font(.footnote).foregroundStyle(OwnerArt.textSoft)
                }
            }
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

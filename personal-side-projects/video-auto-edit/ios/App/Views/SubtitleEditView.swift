import SwiftUI
import VAECore

/// できあがった動画の字幕の一覧。文字を直す・1 行ずつ消す → 書き出し直す(解析・場面の選び直しはしない)
struct SubtitleEditView: View {
    @ObservedObject var model: EditorModel
    let layout: SubtitleLayout
    /// 今の動画に入れてある直し(これと同じなら書き出し直さない)
    let applied: SubtitleEditList
    @State private var edits: SubtitleEditList
    @Environment(\.dismiss) private var dismiss

    init(model: EditorModel, edits: SubtitleEditList, layout: SubtitleLayout) {
        self.model = model
        self.layout = layout
        self.applied = edits
        _edits = State(initialValue: edits)
    }

    private var problem: (id: Int, message: String)? { edits.firstProblem(layout: layout) }
    private var canApply: Bool { edits != applied && problem == nil }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("文字を直したり、いらない字幕を消したりできます。字幕の出る時刻は変わりません。「書き出し直す」で、選んだ場面はそのままに動画を作り直します。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("字幕(\(edits.items.count))") {
                    ForEach(edits.items) { item in
                        row(item)
                    }
                }
                if edits.hasChanges {
                    Section {
                        Button("すべて元に戻す", role: .destructive) { edits.revertAll() }
                            .accessibilityIdentifier("revertAllSubtitles")
                    }
                }
            }
            .navigationTitle("字幕を直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("書き出し直す") {
                        dismiss()
                        model.rerenderSubtitles(edits)
                    }
                    .disabled(!canApply)
                    .accessibilityIdentifier("rerenderSubtitles")
                    .accessibilityHint("直した字幕で、動画を書き出し直します")
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: SubtitleEditList.Item) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(Self.timeLabel(item.start))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if item.removed {
                    Text("消す").font(.caption2).foregroundStyle(.red)
                } else if item.isEdited {
                    Text(item.isHidden ? "出さない" : "直した").font(.caption2).foregroundStyle(.tint)
                }
                Spacer()
                if item.removed {
                    Button("戻す") { edits.restore(item.id) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("restoreSubtitle-\(item.id)")
                } else {
                    if item.isEdited {
                        Button("元の文字") { edits.revert(item.id) }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                    Button(role: .destructive) {
                        edits.remove(item.id)
                    } label: {
                        Label("消す", systemImage: "trash")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("この字幕を消す")
                    .accessibilityIdentifier("removeSubtitle-\(item.id)")
                }
            }
            if item.removed {
                Text(item.originalLines.joined(separator: " "))
                    .strikethrough()
                    .foregroundStyle(.secondary)
            } else {
                TextField("字幕", text: textBinding(item.id), axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(Self.timeLabel(item.start)) の字幕")
                    .accessibilityIdentifier("subtitleField-\(item.id)")
                if let message = SubtitleEditList.problem(item.text, layout: layout) {
                    Text(message).font(.caption).foregroundStyle(.red)
                } else if item.isHidden {
                    Text("空のままにすると、この字幕は出しません").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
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

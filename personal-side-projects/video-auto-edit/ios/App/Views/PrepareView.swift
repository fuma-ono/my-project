import PhotosUI
import SwiftUI
import VAECore

/// B 作る前の確認: 選んだ動画・仕上がり(スタイル)・細かい設定 →「1本にまとめる」
struct PrepareView: View {
    @ObservedObject var model: EditorModel
    @State private var showDetails = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                clipsSection
                problemCard
                styleSection
                detailsSection
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .navigationTitle(model.stagedSamples ? "サンプルで試す" : "仕上がりを選ぶ")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 選んだ動画

    private var clipsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.clips) { c in
                        ClipThumbnail(clip: c)
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("pickedClips")
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    summary
                    Spacer(minLength: 12)
                    repick
                }
                VStack(alignment: .leading, spacing: 8) {
                    summary
                    repick
                }
            }
        }
    }

    @ViewBuilder
    private var summary: some View {
        if model.isLoadingClips && model.clips.allSatisfy({ $0.loading }) {
            Label(model.stagedSamples ? "サンプル動画を用意しています" : "動画を読み込んでいます", systemImage: "hourglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            Text(model.clipSummary)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("clipSummary")
        }
    }

    private var repick: some View {
        PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                     preferredItemEncoding: .current) {
            Text("選び直す")
        }
        .disabled(model.isBusy)
        .accessibilityIdentifier("repick")
        .accessibilityHint("写真から動画を選び直します")
    }

    // MARK: 失敗・止めたとき

    @ViewBuilder
    private var problemCard: some View {
        switch model.phase {
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 10) {
                Label("この動画からは作れませんでした", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .symbolRenderingMode(.multicolor)
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("errorReason")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { problemButtons }
                    VStack(alignment: .leading, spacing: 10) { problemButtons }
                }
            }
            .card()
        case .stopped(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label(message, systemImage: "pause.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("stoppedMessage")
                Button {
                    model.retry()
                } label: {
                    Label("もう一度作る", systemImage: "arrow.clockwise")
                        .foregroundStyle(Color.onAccent)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("retryEdit")
            }
            .card()
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var problemButtons: some View {
        PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                     preferredItemEncoding: .current) {
            Text("動画を選び直す").foregroundStyle(Color.onAccent)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("errorRepick")
        if model.canRetry {
            Button("もう一度作る") { model.retry() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("retryEdit")
        }
    }

    // MARK: 仕上がり

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("仕上がり")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(EditStyle.all, id: \.id) { s in
                styleCard(s)
            }
        }
    }

    private func styleCard(_ s: EditStyle) -> some View {
        let selected = model.styleID == s.id
        return Button {
            model.styleID = s.id
        } label: {
            HStack(spacing: 14) {
                if !typeSize.isAccessibilitySize {                     // とても大きな文字では、絵を出さずに文字を広く
                    AspectPictogram(portrait: s.isPortrait, selected: selected)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(s.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("style-\(s.id)")
    }

    // MARK: 細かい設定

    private var detailsSection: some View {
        DisclosureGroup(isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $model.subtitlesOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("会話を字幕にする")
                        Text("音声は端末の中だけで文字にします")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("subtitlesToggle")
                let sns = model.styleID == EditStyle.sns.id
                Toggle(isOn: sns ? .constant(false) : $model.titleOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("最初に撮影日を出す")
                        if sns {
                            Text("SNSでは出しません")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(sns)
                .accessibilityIdentifier("titleToggle")
            }
            .padding(.top, 12)
        } label: {
            Text("細かい設定")
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .tint(Color.accentColor)
        .disabled(model.isBusy)
        .accessibilityIdentifier("detailsDisclosure")
    }

    // MARK: 下のボタン

    private var bottomBar: some View {
        VStack(spacing: 8) {
            Button {
                model.create()
            } label: {
                Text("1本にまとめる")
                    .font(.headline)
                    .foregroundStyle(model.canCreate ? Color.onAccent : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canCreate)
            .accessibilityIdentifier("startEdit")
            .accessibilityHint("選んだ動画から良い場面を選んで、1本の動画にします")
            Text("作る間はアプリを開いたままにしてください")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

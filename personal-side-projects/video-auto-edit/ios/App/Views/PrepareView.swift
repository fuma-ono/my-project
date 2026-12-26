import PhotosUI
import SwiftUI
import VAECore

/// B 作る前の確認(仕様 8.2): 選んだ動画・仕上がり(スタイル)・細かい設定 →「1本にまとめる」
struct PrepareView: View {
    @ObservedObject var model: EditorModel
    @State private var showDetails = false
    /// iPad で 2 段より多い動画を全部出す
    @State private var showAllClips = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// iPad など横幅のある画面(縦・横とも)
    private var regular: Bool { sizeClass == .regular }
    private var ax: Bool { typeSize.isAccessibilitySize }
    /// スタイルのカードを横に並べる(広い画面で、とても大きな文字でないとき)
    private var sideBySide: Bool { regular && !ax }
    /// 中身の幅の上限(iPhone 640、iPad 900)
    private var maxContentWidth: CGFloat { regular ? 900 : 640 }
    private var horizontalPadding: CGFloat { regular ? 32 : 20 }

    var body: some View {
        GeometryReader { geo in
            let contentWidth = min(maxContentWidth, geo.size.width - 2 * horizontalPadding)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    clipsSection(width: contentWidth)
                    problemCard
                    styleSection
                        .padding(.top, 28)
                    detailsSection
                        .padding(.top, 28)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, regular ? 24 : 8)
                .padding(.bottom, 24)
                .frame(maxWidth: maxContentWidth + 2 * horizontalPadding)
                .frame(maxWidth: .infinity)
            }
            .solidTopEdge()
        }
        .background(Palette.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { bottomBar }
        .navigationTitle(model.stagedSamples ? "サンプルで試す" : "仕上がりを選ぶ")
        .navigationBarTitleDisplayMode(.large)
        .sensoryFeedback(.selection, trigger: model.styleID)
    }

    // MARK: 選んだ動画

    private func clipsSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if regular {
                clipGrid(width: width)
            } else {
                // 横にスクロール。画面の端まで出して、続きがあるとわかるようにする
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.clips) { c in
                            ClipThumbnail(clip: c, width: 112)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 2)
                }
                .padding(.horizontal, -horizontalPadding)
                .accessibilityIdentifier("pickedClips")
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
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

    /// iPad: 絵を大きく、折り返して並べる(最大 2 段。それより多いときは「+12本」のチップで全部出す)。
    /// 少ないとき(3 本など)は 3 列で大きく(右が空かないように)
    @ViewBuilder
    private func clipGrid(width: CGFloat) -> some View {
        let spacing: CGFloat = 12
        let fit = max(1, Int((width + spacing) / (168 + spacing)))
        let cols = min(fit, max(3, model.clips.count))
        let limit = cols * 2
        let overflow = !showAllClips && model.clips.count > limit
        let shown = overflow ? Array(model.clips.prefix(limit - 1)) : model.clips
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: cols),
                  alignment: .leading, spacing: spacing) {
            ForEach(shown) { c in
                ClipThumbnail(clip: c, width: nil, large: true)
            }
            if overflow {
                Color.clear
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .overlay {
                        Button("+\(model.clips.count - shown.count)本") { showAllClips = true }
                            .buttonStyle(ChipButtonStyle())
                            .accessibilityHint("選んだ動画をすべて表示します")
                    }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pickedClips")
    }

    @ViewBuilder
    private var summary: some View {
        if model.isLoadingClips && model.clips.allSatisfy({ $0.loading }) {
            Label(model.stagedSamples ? "サンプル動画を用意しています" : "動画を読み込んでいます", systemImage: "hourglass")
                .font(.subheadline)
                .foregroundStyle(Palette.textSecondary)
        } else {
            // 「3本・計0:21・12月23日」: 折り返すのは「・」の所だけ(とても大きな文字で「12月」「23日」に分かれないように)
            Text(Format.keepTokensTogether(model.clipSummary))
                .font(regular ? .headline : .subheadline.weight(.semibold))
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(model.clipSummary)
                .accessibilityIdentifier("clipSummary")
        }
    }

    private var repick: some View {
        PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                     preferredItemEncoding: .current) {
            Text("選び直す")
        }
        .buttonStyle(ChipButtonStyle())
        .disabled(model.isBusy)
        .accessibilityIdentifier("repick")
        .accessibilityHint("写真から動画を選び直します")
    }

    // MARK: 失敗・止めたとき(仕様 6.8)

    @ViewBuilder
    private var problemCard: some View {
        switch model.phase {
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text("この動画からは作れませんでした")
                        .foregroundStyle(Palette.textPrimary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Palette.warnIcon)
                }
                .font(.headline)
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("errorReason")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { problemButtons }
                    VStack(alignment: .leading, spacing: 10) { problemButtons }
                }
                .padding(.top, 8)
            }
            .card(fill: Palette.warnFill)
            .padding(.top, 20)
        case .stopped(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text(message)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "pause.circle.fill")
                        .foregroundStyle(Palette.textSecondary)
                }
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("stoppedMessage")
                // 「もう一度作る」のボタンは置かない: 下の主ボタン「1本にまとめる」と同じ働き(同じ動画・同じ設定で作る)なので、
                // 塗りのボタンを 1 画面に 1 つにする(2026-12-25、QA)
            }
            .card()
            .padding(.top, 20)
        default:
            EmptyView()
        }
    }

    /// 「動画を選び直す」がこの画面の主ボタン(下の「1本にまとめる」は押せない見た目になる)
    @ViewBuilder
    private var problemButtons: some View {
        PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                     preferredItemEncoding: .current) {
            Text("動画を選び直す")
        }
        .buttonStyle(PrimaryButtonStyle(fullWidth: false, height: 48))
        .accessibilityIdentifier("errorRepick")
        if model.canRetry {
            Button("もう一度作る") { model.retry() }
                .buttonStyle(SecondaryButtonStyle(fullWidth: false, height: 48))
                .accessibilityIdentifier("retryEdit")
        }
    }

    // MARK: 仕上がり(仕様 6.5・6.6)

    /// スタイルの見本に使う絵(1 本目の動画。まだ無いときはサンプルのコマ(サンプルのとき)、どれも無ければ面だけ)
    private var previewImage: UIImage? {
        model.usableClips.first(where: { $0.thumbnail != nil })?.thumbnail ?? (model.stagedSamples ? SampleFrames.sunset : nil)
    }

    /// SNS の縦の見本の真ん中(サンプルの 1 本目は夕暮れなので太陽に合わせる。自分の動画は真ん中)
    private var previewFocusX: CGFloat { model.stagedSamples ? SampleFrames.sunsetFocusX : 0.5 }

    private var previewDay: TitlePlanner.Day? { model.usableClips.compactMap { $0.day }.min() }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("仕上がり")
                .font(.title3.weight(.bold))
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if sideBySide {
                // 広い画面: 3 つを横に並べ、見本を大きく(高さはそろえる)
                HStack(alignment: .top, spacing: 16) {
                    ForEach(EditStyle.all, id: \.id) { s in
                        styleButton(s) { wideStyleCard(s, selected: $0) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(EditStyle.all, id: \.id) { s in
                    styleButton(s) { styleCard(s, selected: $0) }
                }
            }
        }
    }

    private func styleButton<Content: View>(_ s: EditStyle, @ViewBuilder label: (Bool) -> Content) -> some View {
        let selected = model.styleID == s.id
        return Button {
            model.styleID = s.id
        } label: {
            label(selected)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: selected)
        }
        .buttonStyle(PressDimStyle(pressed: 0.85))
        .disabled(model.isBusy)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("style-\(s.id)")
    }

    private func checkMark(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundStyle(selected ? Palette.accent : Palette.textTertiary)
            .accessibilityHidden(true)
    }

    /// iPhone のスタイルのカード: 左に見本、名前と説明、右に選んだ印
    private func styleCard(_ s: EditStyle, selected: Bool) -> some View {
        HStack(spacing: 16) {
            if !ax {                                               // とても大きな文字では、見本を出さずに文字を広く
                StylePreview(styleID: s.id, image: previewImage, day: previewDay, focusX: previewFocusX)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(s.cardName)
                    .font(.headline)
                    .foregroundStyle(Palette.textPrimary)
                Text(s.summary)
                    .font(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            checkMark(selected)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardShape(selectedBorder: selected ? 2.5 : 0))
    }

    /// iPad の横に並べるスタイルのカード: 上に大きな見本、下に名前と説明。選んだ時は面も薄い柿色に
    private func wideStyleCard(_ s: EditStyle, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.neutralFill)
                .frame(height: 168)
                .overlay(StylePreview(styleID: s.id, image: previewImage, day: previewDay, scale: 2.4, focusX: previewFocusX))
                .overlay(alignment: .topTrailing) { checkMark(selected).padding(10) }
            VStack(alignment: .leading, spacing: 4) {
                Text(s.cardName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(selected ? Palette.accentSoftText : Palette.textPrimary)
                Text(s.summary)
                    .font(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CardShape(fill: selected ? Palette.accentSoft : Palette.surface, selectedBorder: selected ? 2.5 : 0))
    }

    // MARK: 細かい設定

    /// 閉じた時に右に出す今の設定の要約(「字幕・撮影日」/「字幕」/「なし」。SNS では撮影日を出さないので入れない)
    nonisolated static func detailsSummary(subtitles: Bool, title: Bool, styleID: String) -> String {
        var parts: [String] = []
        if subtitles { parts.append("字幕") }
        if title && styleID != EditStyle.sns.id { parts.append("撮影日") }
        return parts.isEmpty ? "なし" : parts.joined(separator: "・")
    }

    private var detailsSection: some View {
        DisclosureGroup(isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $model.subtitlesOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("会話を字幕にする")
                            .foregroundStyle(Palette.textPrimary)
                        Text("音声は端末の中だけで文字にします")
                            .font(.footnote)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .tint(Palette.accent)
                .accessibilityIdentifier("subtitlesToggle")
                Rectangle().fill(Palette.hairline).frame(height: 1)
                let sns = model.styleID == EditStyle.sns.id
                Toggle(isOn: sns ? .constant(false) : $model.titleOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("最初に撮影日を出す")
                            .foregroundStyle(Palette.textPrimary)
                        if sns {
                            Text("SNSでは出しません")
                                .font(.footnote)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
                .tint(Palette.accent)
                .disabled(sns)
                .accessibilityIdentifier("titleToggle")
            }
            .padding(.top, 4)
        } label: {
            Text("細かい設定")
        }
        .disclosureGroupStyle(CardDisclosureStyle(
            summary: Self.detailsSummary(subtitles: model.subtitlesOn, title: model.titleOn, styleID: model.styleID),
            stacked: ax, reduceMotion: reduceMotion))
        .disabled(model.isBusy)
    }

    // MARK: 下の帯(仕様 6.9)

    private var bottomBar: some View {
        VStack(spacing: 8) {
            Button {
                model.create()
            } label: {
                Text("1本にまとめる")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!model.canCreate)
            .accessibilityIdentifier("startEdit")
            .accessibilityHint(model.isFailed ? "この動画からは作れません。上の「動画を選び直す」から選び直してください"
                               : "選んだ動画から良い場面を選んで、1本の動画にします")
            Text(model.isFailed ? "動画を選び直すと作れます" : "作る間はアプリを開いたままにしてください")
                .font(.caption)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("bottomCaption")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: regular ? 460 : 640)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Rectangle().fill(.bar)
                Palette.background.opacity(0.92)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.hairline).frame(height: 1)
        }
    }
}

/// 「細かい設定」の開け閉め(カードの形): 左に `slider.horizontal.3`、名前、右に今の設定の要約と `chevron.down`(開くと 180° 回す)
private struct CardDisclosureStyle: DisclosureGroupStyle {
    let summary: String
    /// とても大きな文字: 要約を名前の下に
    let stacked: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(Palette.textSecondary)
                    let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                         : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        configuration.label
                            .font(.body)
                            .foregroundStyle(Palette.textPrimary)
                        if !stacked { Spacer(minLength: 8) }
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.textSecondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle(pressed: 0.6))
            .accessibilityLabel("細かい設定")
            .accessibilityValue(summary)
            .accessibilityHint(configuration.isExpanded ? "設定を閉じます" : "字幕と撮影日の設定を開きます")
            .accessibilityIdentifier("detailsDisclosure")
            if configuration.isExpanded {
                configuration.content
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            }
        }
        .background(CardShape())
    }
}

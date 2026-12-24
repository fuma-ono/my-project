import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import VAECore

/// くり返し再生するプレイヤー(できあがり・字幕を直す画面)
@MainActor
final class LoopingPlayer: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private(set) var url: URL?

    func load(_ url: URL, autoplay: Bool = true) {
        if url != self.url {
            self.url = url
            player.removeAllItems()
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        }
        if autoplay { player.play() }
    }

    func pause() { player.pause() }

    /// t 秒から再生する
    func play(from t: Double) {
        player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }
}

/// できあがりの画面のシート
enum ResultSheet: String, Identifiable {
    case scenes, music, subtitles
    var id: String { rawValue }
}

/// D できあがり
struct ResultScreen: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @StateObject private var player = LoopingPlayer()
    @State private var sheet: ResultSheet?
    /// シートを閉じた後に行う書き出し直し(シートが閉じきってから処理中の画面を出す)
    @State private var pending: (() -> Void)?
    @State private var confirmDone = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    /// iPad の縦向きなど、広い画面で上下に並べるとき
    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        Group {
            if let r = model.result(id) {
                GeometryReader { geo in
                    if sizeClass == .regular && geo.size.width > 700 && geo.size.width > geo.size.height {
                        // iPad の横向きなど: 左に動画(約 60%)、右に操作。どちらも上下の真ん中に置く(下が大きく空かないように)
                        HStack(alignment: .center, spacing: 28) {
                            VStack(alignment: .leading, spacing: 12) {
                                video(r, width: geo.size.width * 0.58 - 24, maxHeight: geo.size.height * 0.78)
                                metaLine(r)
                                notes(r)
                            }
                            .frame(width: geo.size.width * 0.58 - 24)
                            .frame(maxHeight: .infinity, alignment: .center)
                            ScrollView {
                                actions(r)
                                    .padding(.vertical, 12)
                                    .frame(minHeight: geo.size.height - 48, alignment: .center)
                            }
                        }
                        .padding(24)
                    } else {
                        // 縦の動画で知らせがあるときは、動画を少し小さくして、知らせ・保存のボタンまで見えるように
                        let portraitOut = r.outputSize.height > r.outputSize.width
                        let heightShare: CGFloat = wide ? 0.55 : (portraitOut && !r.notes.isEmpty ? 0.5 : 0.6)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                video(r, width: min(wide ? 900 : 600, geo.size.width - 40), maxHeight: geo.size.height * heightShare)
                                VStack(spacing: 10) {
                                    metaLine(r)
                                    notes(r)
                                }
                                actions(r)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .frame(maxWidth: wide ? 940 : 640)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: wide ? geo.size.height : 0, alignment: wide ? .center : .top)
                        }
                    }
                }
                .onAppear { player.load(r.outputURL) }
                .onChange(of: r.outputURL) { _, url in player.load(url) }
            } else {
                Color.clear
            }
        }
        .onDisappear { player.pause() }
        .navigationTitle(model.result(id)?.parentID == nil ? "できあがり" : "SNS用（縦）")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.result(id)?.parentID == nil)
        .toolbar {
            ToolbarItem(placement: model.result(id)?.parentID == nil ? .topBarLeading : .topBarTrailing) {
                Button("完了") {
                    if model.hasUnsavedResults { confirmDone = true } else { model.finish() }
                }
                .accessibilityIdentifier("doneButton")
            }
        }
        .confirmationDialog("保存していない動画があります", isPresented: $confirmDone, titleVisibility: .visible) {
            Button("保存して終わる") { model.saveAndFinish() }
            Button("保存しないで終わる", role: .destructive) { model.finish() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("終わると、作った動画はこの端末から消えます")
        }
        .sheet(item: $sheet, onDismiss: runPending) { s in
            sheetContent(s)
        }
    }

    private func runPending() {
        let action = pending
        pending = nil
        action?()
    }

    // MARK: 動画

    /// 動画の大きさは幅と高さの上限から決める(縦の動画は画面の高さの約 60% まで)
    private func video(_ r: EditResult, width: CGFloat, maxHeight: CGFloat) -> some View {
        let aspect = r.outputSize.height > 0 ? r.outputSize.width / r.outputSize.height : 16.0 / 9.0
        let h = max(120, min(width / aspect, max(200, maxHeight)))
        return VideoPlayer(player: player.player)
            .frame(width: h * aspect, height: h)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("できあがった動画")
            .accessibilityIdentifier("resultVideo")
    }

    /// 「12月23日・14秒・Vlog」
    private func metaLine(_ r: EditResult) -> some View {
        let parts = [r.day.map(Format.day), Format.seconds(r.duration), r.style.displayName].compactMap { $0 }
        let text = parts.joined(separator: "・")
        return Text(Format.keepTokensTogether(text))                  // 折り返すのは「・」の所だけ
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityLabel(text)
            .accessibilityIdentifier("resultMeta")
    }

    /// 知らせ(短い SNS・字幕を付けなかった など)。動画のすぐ下に出す(一覧の下では画面の外に隠れていた)
    @ViewBuilder
    private func notes(_ r: EditResult) -> some View {
        if !r.notes.isEmpty { NotesCard(notes: r.notes) }
    }

    // MARK: 操作

    private func actions(_ r: EditResult) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            saveShare(r)
            if let msg = model.resultMessage {
                Label(msg, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .card(padding: 12)
                    .accessibilityIdentifier("resultMessage")
            }
            if r.fromSample && r.parentID == nil { sampleCard }
            actionList(r)
        }
    }

    @ViewBuilder
    private func saveShare(_ r: EditResult) -> some View {
        VStack(spacing: 10) {
            // 横に入れば横、入らなければ縦(とても大きな文字・狭い画面)。ボタンは 1 つずつだけ作る(ViewThatFits は並べ方の候補ごとに
            // ボタンを作り、測り直しで選ぶ候補が変わると、表示中のボタンが作り直される。作り直しの間に押した操作は届かない)
            SideBySideOrStacked {
                saveButton(r)
                shareButton(r)
            }
            if r.savedToPhotos {
                Button {
                    if let u = URL(string: "photos-redirect://") { openURL(u) }
                } label: {
                    Label("写真で見る", systemImage: "photo")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("openPhotos")
            }
        }
    }

    @ViewBuilder
    private func saveButton(_ r: EditResult) -> some View {
        if r.savedToPhotos {
            // 「共有」と同じ大きさ・形にする(押しても何もしない。読み上げではボタンではなく文字)
            Button {} label: {
                Label("保存しました", systemImage: "checkmark")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .allowsHitTesting(false)
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("savedLabel")
            .saveTraceForScreenshots(model)
        } else {
            // 保存の途中は「保存しています」と出して押せなくする(状態はモデルが持つ。画面が作り直されても消えない)
            let saving = model.isSaving(r.id)
            Button {
                model.saveToPhotos(r.id)
            } label: {
                Label {
                    Text(saving ? "保存しています" : "写真に保存")
                } icon: {
                    if saving {
                        ProgressView()
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }
                }
                .font(.headline)
                .foregroundStyle(saving ? Color.secondary : Color.onAccent)
                .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(saving)
            .accessibilityIdentifier("saveButton")
            .saveTraceForScreenshots(model)
            .countAppearancesForScreenshots(model)
        }
    }

    @ViewBuilder
    private func shareButton(_ r: EditResult) -> some View {
        let title = "Clipwrap・" + [r.day.map(Format.day), r.style.displayName].compactMap { $0 }.joined(separator: "・")
        // できあがりの絵は少し遅れて読み込まれる。絵の有る・無しで別のボタンにすると、読み込んだときにボタンが作り直されるので、1 つのボタンにする
        let preview = r.thumbnail.map { Image(uiImage: $0) } ?? Image(systemName: "film")
        ShareLink(item: r.outputURL, preview: SharePreview(title, image: preview)) {
            shareLabel
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .accessibilityIdentifier("shareButton")
    }

    private var shareLabel: some View {
        Label("共有", systemImage: "square.and.arrow.up")
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 34)
    }

    private var sampleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("サンプルです。自分の動画でも作ってみましょう")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                         preferredItemEncoding: .current) {
                Label("動画を選ぶ", systemImage: "photo.on.rectangle.angled")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("samplePickVideos")
        }
        .card()
    }

    private func actionList(_ r: EditResult) -> some View {
        VStack(spacing: 0) {
            let editable = r.context != nil
            if editable && r.styleID != EditStyle.sns.id {
                row("SNS用（縦）も作る", icon: "rectangle.portrait", value: nil, id: "makeSNS") {
                    model.makeSNSVersion(of: id)
                }
                Divider().padding(.leading, 52)
            }
            if r.canEditSubtitles, let edits = r.subtitleEdits {
                row("字幕を直す", icon: "captions.bubble", value: "\(edits.items.count)件", id: "editSubtitles") {
                    sheet = .subtitles
                }
                Divider().padding(.leading, 52)
            }
            if editable {
                row("音楽", icon: "music.note", value: r.musicOn ? "おまかせ" : "なし", id: "musicButton") {
                    sheet = .music
                }
                Divider().padding(.leading, 52)
            }
            row("AIが選んだ場面", icon: "sparkles.rectangle.stack", value: "\(r.plan.segments.count)場面", id: "scenesButton") {
                sheet = .scenes
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
        .disabled(model.isBusy)
    }

    private func row(_ title: String, icon: String, value: String?, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24)
                }
                if typeSize.isAccessibilitySize {
                    // とても大きな文字: 値は名前の下に(横に並べると 1 文字ずつ折り返すため)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).foregroundStyle(.primary)
                        if let value { Text(value).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(title)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let value {
                        Text(value).foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: シート

    @ViewBuilder
    private func sheetContent(_ s: ResultSheet) -> some View {
        if let r = model.result(id) {
            switch s {
            case .scenes:
                ScenesSheet(result: r, canRemove: r.context != nil) { removed in
                    pending = { model.rerender(id, .removeScenes(removed)) }
                }
            case .music:
                MusicSheet(musicOn: r.musicOn) { on in
                    pending = { model.rerender(id, .music(on)) }
                }
            case .subtitles:
                if let edits = r.subtitleEdits, let ctx = r.context {
                    SubtitleEditView(videoURL: r.outputURL, videoSize: r.outputSize, edits: edits,
                                     layout: ctx.subtitleLayout) { newEdits in
                        pending = { model.rerender(id, .subtitles(newEdits)) }
                    }
                }
            }
        }
    }
}

/// AI が選んだ場面(場面の絵・わかる言葉の理由)。場面を外して作り直せる(解析はやり直さない)
struct ScenesSheet: View {
    let result: EditResult
    let canRemove: Bool
    let onApply: ([Int]) -> Void
    @State private var removed: Set<Int> = []
    @State private var thumbs: [Int: UIImage] = [:]
    @Environment(\.dismiss) private var dismiss

    private var segments: [PlanSegment] { result.plan.segments }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(canRemove ? "AIが選んで、この順につないだ場面です。いらない場面を外して作り直せます。"
                                   : "AIが選んで、この順につないだ場面です。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(Array(segments.enumerated()), id: \.offset) { i, s in
                        row(i, s)
                    }
                }
            }
            .navigationTitle("AIが選んだ場面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(canRemove ? "キャンセル" : "閉じる") { dismiss() }
                }
                if canRemove {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("反映する") {
                            onApply(removed.sorted())
                            dismiss()
                        }
                        .disabled(removed.isEmpty)
                        .accessibilityIdentifier("applySceneRemoval")
                    }
                }
            }
            .task { await loadThumbs() }
        }
    }

    private func row(_ i: Int, _ s: PlanSegment) -> some View {
        let isRemoved = removed.contains(i)
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.tertiarySystemFill))
                if let img = thumbs[i] {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 88, height: 50)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .frame(width: 88, height: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(s.name) \(Format.duration(s.start))–\(Format.duration(s.end))")
                    .font(.subheadline.weight(.semibold))
                    .strikethrough(isRemoved)
                Text(SceneReason.plain(s, position: SceneReason.Position(index: i, count: segments.count)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if canRemove {
                Button(isRemoved ? "戻す" : "外す") {
                    if isRemoved { removed.remove(i) } else { removed.insert(i) }
                }
                .buttonStyle(.borderless)
                .disabled(!isRemoved && removed.count >= segments.count - 1)   // 1 つは残す
                .accessibilityIdentifier("removeScene-\(i)")
            }
        }
        .opacity(isRemoved ? 0.45 : 1)
        .accessibilityElement(children: .combine)
    }

    /// できあがりの動画から、各場面の真ん中のコマ
    private func loadThumbs() async {
        var t = 0.0
        for (i, s) in segments.enumerated() {
            let mid = t + s.dur / 2
            t += s.dur
            if let img = await Thumbnailer.image(result.outputURL, at: mid, maxSide: 200) { thumbs[i] = img }
        }
    }
}

/// 場面を選んだ理由を、わかる言葉にする(プランナーの理由は開発用の言葉なので、画面には出さない)
enum SceneReason {
    /// 完成の中の位置(最初・最後は、プランナーが掴み・締めとして置かなくても、そう伝える)
    enum Position {
        case first, middle, last, only
        init(index: Int, count: Int) {
            if count <= 1 { self = .only } else if index == 0 { self = .first } else if index == count - 1 { self = .last } else { self = .middle }
        }
    }

    static func plain(_ s: PlanSegment, position: Position = .middle) -> String {
        let r = s.reason
        var parts: [String] = []
        if r.contains("冒頭の掴み") || position == .first {
            parts.append("最初に見せる場面")
        } else if r.contains("締めの場面") || position == .last {
            parts.append("最後を締める場面")
        }
        if r.contains("最も評価の高い") {
            parts.append("この動画でいちばん良い場面")
        } else if r.contains("評価は低いが") {
            parts.append("長さを整えるために入れた場面")
        } else if parts.isEmpty {
            parts.append("見どころのある場面")
        }
        var text = parts.joined(separator: "・")
        if SceneCategory.names.contains(where: { $0.key == s.cat }) { text += "（\(s.catJa)）" }
        if s.speech {
            text += "。会話が入っています"
        } else if s.faces > 0 {
            text += "。人が写っています"
        }
        return text
    }
}

/// 音楽: おまかせ / 音楽なし(元の音だけ)
struct MusicSheet: View {
    let musicOn: Bool
    let onPick: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                option(true, title: "おまかせ", detail: "動画の雰囲気に合わせて、アプリが作った音楽を入れます。会話の間は音楽を小さくします")
                option(false, title: "音楽なし（元の音だけ）", detail: "撮ったときの音だけにします")
            }
            .navigationTitle("音楽")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))   // 後ろの画面が透けて文字が重なって見えないように
    }

    private func option(_ on: Bool, title: String, detail: String) -> some View {
        Button {
            if on != musicOn { onPick(on) }
            dismiss()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if on == musicOn {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on == musicOn ? [.isSelected] : [])
        .accessibilityIdentifier(on ? "musicAuto" : "musicOff")
    }
}

/// 子(「写真に保存」「共有」)を同じ幅で横に並べる。いちばん広い子が半分の幅に入らなければ、縦に積む。
/// ViewThatFits と同じ見た目の選び方だが、子は 1 つずつだけ(並べ方が変わってもボタンは同じもののまま。押した操作が消えない)
struct SideBySideOrStacked: Layout {
    var hSpacing: CGFloat = 12
    var vSpacing: CGFloat = 10

    private func horizontal(_ width: CGFloat?, _ subviews: Subviews) -> Bool {
        guard subviews.count > 1, let width, width.isFinite else { return true }
        let n = CGFloat(subviews.count)
        let half = (width - hSpacing * (n - 1)) / n
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return widest <= half
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let n = CGFloat(subviews.count)
        if horizontal(proposal.width, subviews) {
            let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
                ?? ((ideal.map(\.width).max() ?? 0) * n + hSpacing * (n - 1))
            let each = (width - hSpacing * (n - 1)) / n
            let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: each, height: nil)).height }.max() ?? 0
            return CGSize(width: width, height: height)
        } else {
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
                ?? (subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0)
            let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
            return CGSize(width: width, height: heights.reduce(0, +) + vSpacing * (n - 1))
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let n = CGFloat(subviews.count)
        if horizontal(bounds.width, subviews) {
            let each = (bounds.width - hSpacing * (n - 1)) / n
            var x = bounds.minX
            for v in subviews {
                v.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                        proposal: ProposedViewSize(width: each, height: bounds.height))
                x += each + hSpacing
            }
        } else {
            var y = bounds.minY
            for v in subviews {
                let h = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
                v.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                        proposal: ProposedViewSize(width: bounds.width, height: h))
                y += h + vSpacing
            }
        }
    }
}

private extension View {
    /// 画面の確認用(Debug のビルドで UI テストから起動したときだけ): 「写真に保存」のボタンが画面に出た回数を数える。
    /// できあがりの画面でボタンが作り直されたか(2 回以上)を、保存の記録と一緒にログに出すため
    @ViewBuilder
    func countAppearancesForScreenshots(_ model: EditorModel) -> some View {
        #if DEBUG
        if ScreenshotHooks.enabled {
            onAppear { model.noteSaveButtonAppeared() }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// 画面の確認用(Debug のビルドで UI テストから起動したときだけ): 保存の段階の記録を読み上げの値に出す。
    /// UI テストが「保存しました」を待ちきれなかったときに、押した操作がアプリに届いたか・どこで止まったかをログに出すため
    @ViewBuilder
    func saveTraceForScreenshots(_ model: EditorModel) -> some View {
        #if DEBUG
        if ScreenshotHooks.enabled {
            accessibilityValue(model.saveTrace)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

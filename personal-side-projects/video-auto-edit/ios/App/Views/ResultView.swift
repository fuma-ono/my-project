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

/// D できあがり(仕様 8.4。2026-12-30 からオーナーの原画の 3 画面と同じ見た目): 地の黒 #07080C に動画を大きく、その下に表紙の行(撮影日)・
/// 柿色のカプセルの「写真に保存」とガラスの「共有」・見出し「さらに編集」と道具のタイル(暗いガラス)。
/// 原画の板の右下の角の光を、画面の下の余白にだけ置く(動画・文字の後ろには置かない)
struct ResultScreen: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @StateObject private var player = LoopingPlayer()
    @State private var sheet: ResultSheet?
    /// シートを閉じた後に行う書き出し直し(シートが閉じきってから処理中の画面を出す)
    @State private var pending: (() -> Void)?
    @State private var confirmDone = false
    /// 動画の出方(不透明度 0→1・0.97→1)
    @State private var appeared = false
    /// iPad の横で、右の欄の中身の高さ
    @State private var sideHeight: CGFloat = 0
    /// 保存できた印の bounce の合図
    @State private var savedBounce = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 主ボタン・2 番目のボタンの高さ(文字の大きさの設定に合わせて伸ばす)
    @ScaledMetric(relativeTo: .headline) private var buttonHeight: CGFloat = 56

    private var regular: Bool { sizeClass == .regular }
    private var ax: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        stage
            .environment(\.colorScheme, .dark)
            .background { backdrop }
            .onDisappear { player.pause() }
            .navigationTitle(model.result(id)?.parentID == nil ? "できあがり" : "SNS用（縦）")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(model.result(id)?.parentID == nil)
            // 上の帯は地の黒(帯の面を消すと、スクロールした中身が状態の表示の後ろにぼけて残り、帯のボタンが角の光で柿色のガラスになった。2026-12-30)
            .toolbarBackground(OwnerArt.ink, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: model.result(id)?.parentID == nil ? .topBarLeading : .topBarTrailing) {
                    Button("完了") {
                        if model.hasUnsavedResults { confirmDone = true } else { model.finish() }
                    }
                    .fontWeight(.semibold)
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
                    .screenshotAppearance()
            }
    }

    /// 地の黒と、原画の板の右下の角の光(画面の下の余白。動画・文字の後ろには来ない)
    private var backdrop: some View {
        ZStack {
            OwnerArt.ink
            OwnerCornerGlow(topLeading: false, bottomTrailing: true, strength: 0.9)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var stage: some View {
        if let r = model.result(id) {
            GeometryReader { geo in
                if regular && geo.size.width > 700 && geo.size.width > geo.size.height {
                    landscape(r, geo.size)
                } else {
                    column(r, geo.size)
                }
            }
            .onAppear {
                player.load(r.outputURL)
                if !appeared {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { appeared = true }
                }
            }
            .onChange(of: r.outputURL) { _, url in player.load(url) }
        } else {
            Color.clear
        }
    }

    private func runPending() {
        let action = pending
        pending = nil
        action?()
    }

    // MARK: 並べ方

    private func aspect(_ r: EditResult) -> CGFloat {
        r.outputSize.height > 0 ? r.outputSize.width / r.outputSize.height : 16.0 / 9.0
    }

    /// iPhone・iPad の縦: 上に動画、下に表紙の行・保存と共有・道具
    private func column(_ r: EditResult, _ size: CGSize) -> some View {
        let a = aspect(r)
        let portraitOut = a < 1
        let videoSize: CGSize
        let radius: CGFloat
        if portraitOut {
            // 縦の動画: 画面の高さの 58%(知らせがある時 50%)、真ん中、角 20
            let h = max(200, size.height * (r.notes.isEmpty ? 0.58 : 0.5))
            videoSize = CGSize(width: h * a, height: h)
            radius = 20
        } else if regular {
            // iPad の縦の横の動画: 左右の余白 32 で幅いっぱい(1100 まで)、下の欄も同じ幅(2026-12-26。前は動画 900・欄 640 で、13 インチの下の 3 割が空いた)
            let w = min(Self.wideVideoMax, size.width - 64)
            videoSize = CGSize(width: w, height: w / a)
            radius = 20
        } else {
            // 横の動画: 画面の幅いっぱい(角なし)
            videoSize = CGSize(width: size.width, height: size.width / a)
            radius = 0
        }
        let wideIPad = regular && !portraitOut
        // iPad の縦の横の動画: 欄は動画と同じ幅・同じ左右の端で、道具は大きなタイル 4 列(とても大きな文字では今までどおり 1 列)
        let tileH: CGFloat? = wideIPad && !ax ? ToolGrid.largeTileHeight(width: videoSize.width) : nil
        return ScrollView {
            VStack(spacing: 0) {
                video(videoSize, radius: radius)
                    .padding(.top, regular ? 24 : (portraitOut ? 12 : 0))
                details(r, columns: ax ? 1 : (regular ? 4 : 2), topPadding: wideIPad ? 24 : 16, largeTiles: tileH)
                    .padding(.horizontal, wideIPad ? 0 : 20)
                    .frame(maxWidth: wideIPad ? videoSize.width : (regular ? 640 : .infinity))
            }
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
            // iPad の縦も仕様 9 どおり上から置く(安全な領域の 24pt 下から。余りは下に)。
            // 前は上下の真ん中に置いていたが、ナビゲーションバーの下に 170pt ほどの黒い空きができ、動画が浮いて見えた(2026-12-25、QA)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// iPad の横: 左に動画、右に欄(幅 380)。欄は動画の上の端にそろえ、組の全体を上下の真ん中に。欄だけが縦にスクロール
    private func landscape(_ r: EditResult, _ size: CGSize) -> some View {
        let a = aspect(r)
        let side: CGFloat = 380, pad: CGFloat = 32, gap: CGFloat = 28
        let areaW = size.width - pad * 2 - side - gap
        var w = areaW
        var h = w / a
        let maxH = size.height * 0.78
        if h > maxH {
            h = maxH
            w = h * a
        }
        let sideH = sideHeight > 0 ? min(sideHeight, size.height - 48) : nil
        return HStack(alignment: .top, spacing: gap) {
            video(CGSize(width: w, height: h), radius: 20)
                .frame(width: areaW)
            ScrollView {
                details(r, columns: ax ? 1 : 2, topPadding: 0)
                    .readHeight { sideHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: side, height: sideH)
        }
        .padding(.horizontal, pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    // MARK: 動画

    private func video(_ size: CGSize, radius: CGFloat) -> some View {
        VideoPlayer(player: player.player)
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.97)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("できあがった動画")
            .accessibilityIdentifier("resultVideo")
    }

    // MARK: 動画の下

    /// iPad の縦の横の動画の幅の上限
    static let wideVideoMax: CGFloat = 1100

    private func details(_ r: EditResult, columns: Int, topPadding: CGFloat, largeTiles: CGFloat? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            metaLine(r)
                .padding(.top, topPadding)
            if !r.notes.isEmpty || model.resultMessage != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if !r.notes.isEmpty { OwnerNotesCard(notes: r.notes) }
                    if let msg = model.resultMessage {
                        OwnerNoteLine(text: msg)
                            .ownerCard(padding: 13, radius: 14)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("resultMessage")
                    }
                }
                .padding(.top, 8)
            }
            saveShare(r)
                .padding(.top, 20)
            OwnerSectionHeader("さらに編集")
                .padding(.top, 28)
            ToolGrid(items: tools(r), columns: columns, showsIcon: !ax, largeHeight: largeTiles)
                .disabled(model.isBusy)
                .padding(.top, 12)
            if r.fromSample && r.parentID == nil {
                sampleBand
                    .padding(.top, 24)
            }
        }
    }

    /// 表紙の行のうち、撮影日の後ろ「13秒・Vlog」(スタイルの名前は作る前の確認のカードと同じ。SNS は「SNS用（縦）」。テストから使う)
    nonisolated static func metaRest(duration: Double, style: EditStyle) -> String {
        [Format.seconds(duration), style.cardName].joined(separator: "・")
    }

    /// 表紙の行「12月24日・13秒・Vlog」: 撮影日を大きく(表紙)、長さとスタイルは小さく。折り返すのは「・」の所だけ。
    /// とても大きな文字では、撮影日と「13秒・Vlog」を 2 行に分ける(1 行に並べると「12月25日 ・」で折り返し、「・」が行の終わりに残った)
    private func metaLine(_ r: EditResult) -> some View {
        let day = r.day.map(Format.day)
        let rest = Self.metaRest(duration: r.duration, style: r.style)
        let plain = [day, rest].compactMap { $0 }.joined(separator: "・")
        return Group {
            if let day {
                let big = Text(Format.keepTokensTogether(day))
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(OwnerArt.text)
                if ax {
                    VStack(alignment: .leading, spacing: 2) {
                        big
                        Text(Format.keepTokensTogether(rest))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(OwnerArt.textSoft)
                    }
                } else {
                    let small = Text(Format.keepTokensTogether("・" + rest))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(OwnerArt.textSoft)
                    Text("\(big)\(small)")
                }
            } else {
                Text(Format.keepTokensTogether(rest))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(OwnerArt.textSoft)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plain)
        .accessibilityIdentifier("resultMeta")
    }

    // MARK: 保存と共有

    @ViewBuilder
    private func saveShare(_ r: EditResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // 幅の比 2:1(写真に保存が主)。入らなければ縦に積む(とても大きな文字・狭い画面)。ボタンは 1 つずつだけ作る(ViewThatFits は並べ方の候補ごとに
            // ボタンを作り、測り直しで選ぶ候補が変わると、表示中のボタンが作り直される。作り直しの間に押した操作は届かない)
            SideBySideOrStacked(weights: [2, 1]) {
                saveButton(r)
                shareButton(r)
            }
            if r.savedToPhotos {
                Button {
                    if let u = URL(string: "photos-redirect://") { openURL(u) }
                } label: {
                    Label("写真で見る", systemImage: "photo")
                }
                .buttonStyle(TextButtonStyle(font: .subheadline.weight(.bold)))
                .accessibilityIdentifier("openPhotos")
            }
        }
    }

    @ViewBuilder
    private func saveButton(_ r: EditResult) -> some View {
        if r.savedToPhotos {
            // 主ボタンの場所に、同じ大きさで 2 番目のボタン(ガラス)の見た目に柿色のチェック(押しても何もしない。読み上げではボタンではなく文字)
            Button {} label: {
                Label {
                    Text("保存しました")
                } icon: {
                    Image(systemName: "checkmark")
                        .fontWeight(.heavy)
                        .foregroundStyle(OwnerArt.orange)
                        .symbolEffect(.bounce, value: savedBounce)
                }
            }
            .buttonStyle(OwnerGlassButtonStyle(height: buttonHeight))
            .allowsHitTesting(false)
            .onAppear { if !reduceMotion { savedBounce += 1 } }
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
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .fontWeight(.bold)
                    }
                }
                .font(.headline.weight(.bold))
                .labelStyle(SpacedLabelStyle())
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            }
            .buttonStyle(OwnerPrimaryButtonStyle(height: buttonHeight, glow: 12, busy: saving))
            .disabled(saving)
            .accessibilityIdentifier("saveButton")
            .saveTraceForScreenshots(model)
            .countAppearancesForScreenshots(model)
        }
    }

    @ViewBuilder
    private func shareButton(_ r: EditResult) -> some View {
        let title = "Clipwrap・" + [r.day.map(Format.day), r.style.cardName].compactMap { $0 }.joined(separator: "・")
        // できあがりの絵は少し遅れて読み込まれる。絵の有る・無しで別のボタンにすると、読み込んだときにボタンが作り直されるので、1 つのボタンにする
        let preview = r.thumbnail.map { Image(uiImage: $0) } ?? Image(systemName: "film")
        ShareLink(item: r.outputURL, preview: SharePreview(title, image: preview)) {
            Label("共有", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(OwnerGlassButtonStyle(height: buttonHeight))
        .accessibilityIdentifier("shareButton")
    }

    /// サンプルの時だけ: 自分の動画で作る帯(面なし・細い縁・ガラスのチップ。主ボタンと競わないように道具の下に)
    private var sampleBand: some View {
        let layout = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text("サンプルです。自分の動画でも作ってみましょう")
                .font(.subheadline)
                .foregroundStyle(OwnerArt.textSoft)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                         preferredItemEncoding: .current) {
                Text("動画を選ぶ")
            }
            .buttonStyle(OwnerChipStyle())
            .fixedSize()
            .accessibilityIdentifier("samplePickVideos")
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .overlay(RoundedRectangle(cornerRadius: OwnerArt.cardRadius, style: .continuous).strokeBorder(OwnerArt.cardEdge, lineWidth: 1))
    }

    // MARK: 道具のタイル(仕様 6.7)

    /// 「SNS用（縦）も作る」のタイルの名前と値(テストから使う)
    nonisolated static let makeSNSTitle = "SNS用（縦）も作る"
    nonisolated static let makeSNSValue = "縦の動画を追加"
    /// 画面に出す名前: 折り返すときは文節の「SNS用（縦）/ も作る」で(「も」だけが 1 行目の終わりに残らないよう、「も作る」の中では折り返さない)
    nonisolated static var makeSNSDisplayTitle: String { "SNS用（縦）" + Format.keepTokensTogether("も作る") }

    private func tools(_ r: EditResult) -> [ToolItem] {
        var items: [ToolItem] = []
        let editable = r.context != nil
        if editable && r.styleID != EditStyle.sns.id {
            // 名前は 1 つの言葉「SNS用（縦）も作る」(名前と値に分けると「も作る」だけが値の行に残り、壊れて見えた)
            items.append(ToolItem(id: "makeSNS", title: Self.makeSNSDisplayTitle, value: Self.makeSNSValue, icon: "rectangle.portrait",
                                  speech: Self.makeSNSTitle, speechValue: Self.makeSNSValue) {
                model.makeSNSVersion(of: id)
            })
        }
        if r.canEditSubtitles, let edits = r.subtitleEdits {
            let count = "\(edits.items.count)件"
            items.append(ToolItem(id: "editSubtitles", title: "字幕を直す", value: count, icon: "captions.bubble",
                                  speech: "字幕を直す", speechValue: count) {
                sheet = .subtitles
            })
        }
        if editable {
            let value = r.musicOn ? "おまかせ" : "なし"
            items.append(ToolItem(id: "musicButton", title: "音楽", value: value, icon: "music.note",
                                  speech: "音楽", speechValue: value) {
                sheet = .music
            })
        }
        let scenes = "\(r.plan.segments.count)場面"
        items.append(ToolItem(id: "scenesButton", title: "AIが選んだ場面", value: scenes, icon: "film.stack",
                              speech: "AIが選んだ場面", speechValue: scenes) {
            sheet = .scenes
        })
        return items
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
    @Environment(\.dynamicTypeSize) private var typeSize

    private var segments: [PlanSegment] { result.plan.segments }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(canRemove ? "AIが選んで、この順につないだ場面です。いらない場面を外して作り直せます。"
                                   : "AIが選んで、この順につないだ場面です。")
                        .font(.footnote)
                        .foregroundStyle(OwnerArt.textSoft)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    OwnerSectionHeader("つないだ順（\(segments.count)場面）")
                        .padding(.top, 8)
                    VStack(spacing: 0) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { i, s in
                            if i > 0 {
                                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                                    .padding(.leading, typeSize.isAccessibilitySize ? 16 : 128)
                            }
                            row(i, s)
                        }
                    }
                    .background(GlassFill(radius: OwnerArt.cardRadius))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .navigationTitle("AIが選んだ場面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 上の帯の名前: 幅の狭い iPhone(SE・mini)では両側のボタンに挟まれて「AIが選んだ…」と切れたので、少し小さくしてでも全部出す
                ToolbarItem(placement: .principal) {
                    Text("AIが選んだ場面")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(canRemove ? "キャンセル" : "閉じる") { dismiss() }
                }
                if canRemove {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("反映する") {
                            onApply(removed.sorted())
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .disabled(removed.isEmpty)
                        .accessibilityIdentifier("applySceneRemoval")
                    }
                }
            }
            .task { await loadThumbs() }
        }
        // 半分の高さで開き、場面が多いときは引き上げて全部を見る(仕様 8.5 は .large だけ。QA の指摘で 2026-12-25 に .medium も)
        .presentationDetents([.medium, .large])
        .ownerSheet()
    }

    private func row(_ i: Int, _ s: PlanSegment) -> some View {
        let isRemoved = removed.contains(i)
        let ax = typeSize.isAccessibilitySize
        let layout = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        return layout {
            if !ax {
                // 作る前の確認の「選択した動画」の札と同じ形(角 9・細い明るい縁)
                let thumbShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(width: 96, height: 54)
                    .overlay {
                        if let img = thumbs[i] {
                            Image(uiImage: img).resizable().scaledToFill()
                        }
                    }
                    .clipShape(thumbShape)
                    .overlay(thumbShape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    .opacity(isRemoved ? 0.4 : 1)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(OwnerArt.text)
                    .strikethrough(isRemoved)
                Text("\(Format.duration(s.start))–\(Format.duration(s.end))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(OwnerArt.textSoft)
                Text(SceneReason.plain(s, position: SceneReason.Position(index: i, count: segments.count)))
                    .font(.footnote)
                    .foregroundStyle(OwnerArt.textSoft)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(isRemoved ? 0.4 : 1)
            if canRemove {
                Button(isRemoved ? "戻す" : "外す") {
                    if isRemoved { removed.remove(i) } else { removed.insert(i) }
                }
                .buttonStyle(OwnerChipStyle(soft: isRemoved))
                .fixedSize()
                .disabled(!isRemoved && removed.count >= segments.count - 1)   // 1 つは残す
                .accessibilityIdentifier("removeScene-\(i)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    /// できあがりの動画から、各場面の真ん中のコマ
    private func loadThumbs() async {
        var t = 0.0
        for (i, s) in segments.enumerated() {
            let mid = t + s.dur / 2
            t += s.dur
            if let img = await Thumbnailer.image(result.outputURL, at: mid, maxSide: 240) { thumbs[i] = img }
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

/// 音楽: おまかせ / 音楽なし(元の音だけ)。2 つのカードから選ぶ(作る前の確認のスタイルのカードと同じ選び方: 柿色の縁と光・柿色のチェックの丸)
struct MusicSheet: View {
    let musicOn: Bool
    let onPick: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    option(true, title: "おまかせ", icon: "music.note",
                           detail: "動画の雰囲気に合わせて、アプリが作った音楽を入れます。会話の間は音楽を小さくします")
                    option(false, title: "音楽なし（元の音だけ）", icon: "speaker.wave.2", detail: "撮ったときの音だけにします")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .navigationTitle("音楽")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        // とても大きな文字では、引き上げて全部を見られるように .large も
        .presentationDetents([.medium, .large])
        .ownerSheet()
    }

    private func option(_ on: Bool, title: String, icon: String, detail: String) -> some View {
        let selected = on == musicOn
        return Button {
            if on != musicOn { onPick(on) }
            dismiss()
        } label: {
            HStack(spacing: 14) {
                OwnerIconBadge(systemName: icon, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(OwnerArt.text)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(OwnerArt.textSoft)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                OwnerSelectMark(selected: selected)
            }
            .padding(16)
            .background(OwnerSelectableFill(selected: selected))
            .contentShape(RoundedRectangle(cornerRadius: OwnerArt.cardRadius, style: .continuous))
        }
        .buttonStyle(PressDimStyle(pressed: 0.85))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(on ? "musicAuto" : "musicOff")
    }
}

/// 子(「写真に保存」「共有」)を横に並べる(幅の比は weights。nil なら同じ幅)。どれかの子がその幅に入らなければ、縦に積む。
/// ViewThatFits と同じ見た目の選び方だが、子は 1 つずつだけ(並べ方が変わってもボタンは同じもののまま。押した操作が消えない)
struct SideBySideOrStacked: Layout {
    var hSpacing: CGFloat = 12
    var vSpacing: CGFloat = 10
    /// 横に並べるときの幅の比(できあがりの保存と共有は [2, 1])。子の数と違えば同じ幅
    var weights: [CGFloat]? = nil

    private func ratios(_ n: Int) -> [CGFloat] {
        if let weights, weights.count == n, weights.allSatisfy({ $0 > 0 }) { return weights }
        return Array(repeating: 1, count: n)
    }

    /// 幅 width を比に分けた、子ごとの幅
    func shares(_ width: CGFloat, count n: Int) -> [CGFloat] {
        let r = ratios(n)
        let total = r.reduce(0, +)
        let avail = width - hSpacing * CGFloat(n - 1)
        return r.map { avail * $0 / total }
    }

    private func horizontal(_ width: CGFloat?, _ subviews: Subviews) -> Bool {
        guard subviews.count > 1, let width, width.isFinite else { return true }
        let s = shares(width, count: subviews.count)
        for (i, v) in subviews.enumerated() where v.sizeThatFits(.unspecified).width > s[i] {
            return false
        }
        return true
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let n = subviews.count
        if horizontal(proposal.width, subviews) {
            let r = ratios(n)
            let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
            let unit = zip(ideal, r).map { $0.width / $1 }.max() ?? 0
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
                ?? (unit * r.reduce(0, +) + hSpacing * CGFloat(n - 1))
            let s = shares(width, count: n)
            let height = zip(subviews, s).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
            return CGSize(width: width, height: height)
        } else {
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
                ?? (subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0)
            let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
            return CGSize(width: width, height: heights.reduce(0, +) + vSpacing * CGFloat(n - 1))
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        if horizontal(bounds.width, subviews) {
            let s = shares(bounds.width, count: subviews.count)
            var x = bounds.minX
            for (v, w) in zip(subviews, s) {
                v.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                        proposal: ProposedViewSize(width: w, height: bounds.height))
                x += w + hSpacing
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

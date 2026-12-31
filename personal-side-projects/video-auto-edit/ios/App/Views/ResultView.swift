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
    /// 編集の道具を選ぶ(「編集する」「動画を編集する」)・別のスタイルで作り直す(「AIに再編集を依頼」)・場面・音楽・字幕
    case tools, restyle, scenes, music, subtitles
    var id: String { rawValue }
}

/// D できあがり(オーナーの原画 Result-owner-mock-v2.png、2026-12-31「05の画像は1枚目をピクセル単位で再現して」):
/// 上の帯(‹・「できあがり」・ホームの印)、角丸のカードに動画(真ん中に再生の丸・右下に長さの札)、柿色のチェックと
/// 「動画の作成が完了しました！」と下の文、柿色の「写真に保存」とガラスの「編集する」、「他の操作もできます」と 3 つの行
/// (AIに再編集を依頼・動画を編集する・シェアする)、電球のヒントのカード。背景(上の帯の光・左の光・右下のフィルムと光)は
/// 原画から切り出した板(OwnerResultPlate、tools/owner_screens.py)。寸法は原画の画素(m)で書き、欄の幅 / 850 倍にする(ResultLayout)
struct ResultScreen: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @StateObject private var player = LoopingPlayer()
    @State private var sheet: ResultSheet?
    /// シートを閉じた後に行うこと(書き出し直し・次のシートを開く。シートが閉じきってから)
    @State private var pending: (() -> Void)?
    @State private var confirmDone = false
    @State private var confirmBack = false
    @State private var playing = false
    /// 動画の出方(不透明度 0→1)
    @State private var appeared = false
    /// 保存できた印の bounce の合図
    @State private var savedBounce = 0
    /// 「動画を編集する」の画面(「編集する」「動画を編集する」から。EditVideoView)
    @State private var editing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var typeUnit: CGFloat = 100

    private var ax: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { geo in
            let col = Self.columnWidth(geo.size)
            let sc = ResultScale(k: col / ResultLayout.mockWidth, type: typeUnit / 100)
            let lift = OwnerArt.topLift(geo.size, k: sc.k)
            ZStack(alignment: .top) {
                ResultBackdrop(k: sc.k, column: col, lift: lift)
                if let r = model.result(id) {
                    ScrollView {
                        content(r, sc)
                            .padding(.top, sc.m(ResultLayout.videoTop) - lift)
                            .padding(.bottom, max(24, OwnerArt.windowInsets().bottom + sc.m(40)))
                            .frame(width: col)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .noTopEdgeEffect()
                }
                header(sc, lift: lift, narrow: col < geo.size.width - 1)
                    .frame(width: col)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .background(OwnerArt.ink.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onAppear {
            if let r = model.result(id) { player.load(r.outputURL, autoplay: false) }
            if !appeared { withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { appeared = true } }
        }
        .onChange(of: model.result(id)?.outputURL) { _, url in
            if let url {
                player.load(url, autoplay: false)
                playing = false
            }
        }
        .onChange(of: model.isBusy) { _, busy in
            if busy { player.pause(); playing = false }
        }
        .onDisappear { player.pause(); playing = false }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // 上の帯は原画どおりにアプリが描く(OS の帯は出さない)。最初のできあがりでは、左から払って戻らない(‹ で確かめてから戻る)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .confirmationDialog("保存していない動画があります", isPresented: $confirmDone, titleVisibility: .visible) {
            Button("保存して終わる") { model.saveAndFinish() }
            Button("保存しないで終わる", role: .destructive) { model.finish() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("終わると、作った動画はこの端末から消えます")
        }
        .confirmationDialog("保存していない動画があります", isPresented: $confirmBack, titleVisibility: .visible) {
            Button("保存して戻る") { model.saveUnsaved { [weak model] in model?.backToPrepare() } }
            Button("保存しないで戻る", role: .destructive) { model.backToPrepare() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("作る前の確認に戻ると、作った動画はこの端末から消えます（選んだ動画はそのままです）")
        }
        .sheet(item: $sheet, onDismiss: runPending) { s in
            sheetContent(s)
                .screenshotAppearance()
        }
        .navigationDestination(isPresented: $editing) {
            EditVideoView(model: model, id: id) { app in
                // 直しがあれば書き出し直す(処理中の画面が上に出る)。その下で、できあがりに戻る
                if let app { model.rerender(id, .edits(app)) }
                editing = false
            } onCancel: {
                editing = false
            }
        }
    }

    /// 欄の幅(pt)。iPhone は画面の幅。iPad はほかの原画の画面と同じ 560pt を下限に、縦で中身(原画の 1714 画素の行まで)が
    /// 画面に入る幅まで広げる(680pt まで。13 インチの縦で 663pt。下の空きを減らす)
    nonisolated static func columnWidth(_ size: CGSize) -> CGFloat {
        guard size.width > 560 else { return size.width }
        let fit = (size.height - 40) * ResultLayout.mockWidth / 1714
        return min(size.width, max(560, min(680, fit)))
    }

    /// 上の帯の名前: 最初のできあがりは「できあがり」、そこから作ったものはスタイルの名前(「SNS用（縦）」など)
    private var title: String {
        guard let r = model.result(id) else { return "できあがり" }
        return r.parentID == nil ? "できあがり" : r.style.cardName
    }

    private func runPending() {
        let action = pending
        pending = nil
        action?()
    }

    // MARK: 上の帯(原画の板の 0〜214 の行を、スクロールした中身の上に重ねる)

    private func header(_ sc: ResultScale, lift: CGFloat, narrow: Bool) -> some View {
        let s = OwnerPlate.result.size
        // 縦の短い iPhone(SE、状態の表示 20pt)でも、44pt の押す所が状態の表示にかからないように(真ん中を 42pt より上にしない)
        let cy = max(sc.m(ResultLayout.headerCenterY) - lift, 42)
        // 上の帯は文字の大きさの設定で 1.3 倍まで(帯の高さは原画のまま。印は大きくしない)
        let hf = min(sc.type, 1.3)
        return ZStack(alignment: .topLeading) {
            PlatePiece(name: OwnerPlate.result.name, plateSize: s,
                       rect: CGRect(x: 0, y: 0, width: s.width, height: ResultLayout.headerBottom), k: sc.k,
                       fadeBottom: 6, fadeLeading: narrow ? 160 : 0, fadeTrailing: narrow ? 160 : 0)
                .offset(y: -lift)
            // スクロールした中身が帯の下の端で切れて見えないように、帯のすぐ下(原画の 214〜224 の行 = 動画のカードの上の空き)を地の黒へ
            LinearGradient(colors: [OwnerArt.ink.opacity(0.9), OwnerArt.ink.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: sc.m(10))
                .offset(y: sc.m(ResultLayout.headerBottom) - lift)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: sc.fixedFont(ResultLayout.titleFont) * hf, weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: sc.m(480))
                .position(x: sc.m(ResultLayout.titleX), y: cy)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("resultTitle")
            Button {
                goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: sc.fixedFont(ResultLayout.backFont), weight: .regular))
                    .foregroundStyle(OwnerArt.text)
                    .frame(width: max(44, sc.m(88)), height: max(44, sc.m(88)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle())
            .position(x: sc.m(ResultLayout.backX), y: cy)
            .disabled(model.isBusy)
            .accessibilityLabel(model.result(id)?.parentID == nil ? "作る前の確認に戻る" : "戻る")
            .accessibilityIdentifier("resultBack")
            Button {
                if model.hasUnsavedResults { confirmDone = true } else { model.finish() }
            } label: {
                HouseIcon(lineWidth: sc.m(3.6))
                    .foregroundStyle(OwnerArt.text)
                    .frame(width: sc.m(39), height: sc.m(40))
                    .frame(width: max(44, sc.m(88)), height: max(44, sc.m(88)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle())
            .position(x: sc.m(ResultLayout.homeX), y: cy + sc.m(1))
            // 原画のホームの印: 中心 (775.5, 159)、39×40 画素
            .disabled(model.isBusy)
            .accessibilityLabel("ホームに戻る")
            .accessibilityHint("作った動画を閉じて、最初の画面に戻ります")
            .accessibilityIdentifier("doneButton")
        }
        .frame(height: sc.m(ResultLayout.headerBottom) - lift, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// ‹: 最初のできあがりでは作る前の確認へ(保存していない自分の動画があれば確かめる)、そこから作ったものでは最初のできあがりへ
    private func goBack() {
        guard let r = model.result(id) else { return }
        if r.parentID != nil {
            dismiss()
        } else if model.hasUnsavedResults {
            confirmBack = true
        } else {
            model.backToPrepare()
        }
    }

    // MARK: 中身(原画の画素の位置。6.9 インチの標準の文字の大きさで原画と同じ所)

    private func content(_ r: EditResult, _ sc: ResultScale) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            videoCard(r, sc)
            doneLine(sc)
                .frame(maxWidth: .infinity, minHeight: sc.m(ResultLayout.doneSlot))
                .padding(.top, sc.m(ResultLayout.doneGap))
            Text("素敵な動画ができました。保存または編集を選んでください。")
                .font(.system(size: sc.font(ResultLayout.subFont)))
                .tracking(sc.font(ResultLayout.subTracking))
                .offset(x: sc.m(ResultLayout.subDX))
                .foregroundStyle(Color.white.opacity(0.80))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, sc.m(40))
                .frame(maxWidth: .infinity, minHeight: sc.m(ResultLayout.subSlot))
            notes(r, sc)
            buttons(r, sc)
                .padding(.top, sc.m(ResultLayout.buttonsGap))
                .padding(.leading, sc.m(ResultLayout.buttonsLeft))
                .padding(.trailing, sc.m(ResultLayout.mockWidth - ResultLayout.buttonsRight))
            if r.savedToPhotos {
                Button {
                    if let u = URL(string: "photos-redirect://") { openURL(u) }
                } label: {
                    Label("写真で見る", systemImage: "photo")
                        .font(.system(size: sc.font(14), weight: .bold))
                        .foregroundStyle(OwnerArt.orange)
                        .frame(minHeight: 44)
                }
                .buttonStyle(PressDimStyle())
                .frame(maxWidth: .infinity)
                .padding(.top, sc.m(8))
                .accessibilityIdentifier("openPhotos")
            }
            Text("他の操作もできます")
                .font(.system(size: sc.font(ResultLayout.sectionFont), weight: .bold))
                .tracking(sc.font(ResultLayout.sectionTracking))
                .foregroundStyle(Color.white.opacity(0.76))
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: sc.m(ResultLayout.sectionSlot))
                .padding(.leading, sc.m(ResultLayout.sectionX))
                .padding(.top, sc.m(ResultLayout.sectionGap))
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: sc.m(ResultLayout.rowGap)) {
                restyleRow(r, sc)
                editRow(r, sc)
                shareRow(r, sc)
            }
            .padding(.top, sc.m(ResultLayout.rowsGap))
            .padding(.leading, sc.m(ResultLayout.rowLeft))
            .padding(.trailing, sc.m(ResultLayout.mockWidth - ResultLayout.rowRight))
            .disabled(model.isBusy)
            stillCard(r, sc)
                .padding(.top, sc.m(ResultLayout.tipGap))
                .padding(.leading, sc.m(ResultLayout.rowLeft))
                .padding(.trailing, sc.m(ResultLayout.mockWidth - ResultLayout.rowRight))
        }
    }

    // MARK: 動画のカード

    /// カードの大きさ(pt)。横の動画は原画のカード(801×429 画素、角 32)に、縦の動画(SNS)は高さ 820 画素で真ん中に
    nonisolated static func videoCardSize(aspect a: CGFloat, k: CGFloat) -> CGSize {
        if a < 1 {
            let h = ResultLayout.portraitVideoHeight * k
            return CGSize(width: h * a, height: h)
        }
        return CGSize(width: (ResultLayout.videoRight - ResultLayout.videoLeft) * k, height: ResultLayout.videoHeight * k)
    }

    private func videoCard(_ r: EditResult, _ sc: ResultScale) -> some View {
        let a = r.outputSize.height > 0 ? r.outputSize.width / r.outputSize.height : 16.0 / 9.0
        let size = Self.videoCardSize(aspect: a, k: sc.k)
        let shape = RoundedRectangle(cornerRadius: sc.m(ResultLayout.videoRadius), style: .continuous)
        return Button {
            togglePlay()
        } label: {
        ZStack {
            Color.black
            PlayerLayerView(player: player.player)
            if !playing {
                // 再生の丸(原画: 直径 124 画素、黒 60%。三角は少し右へ)
                Circle()
                    .fill(Color.black.opacity(0.60))
                    .frame(width: sc.m(ResultLayout.playDiameter), height: sc.m(ResultLayout.playDiameter))
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.system(size: sc.m(ResultLayout.playGlyph), weight: .regular))
                            .foregroundStyle(.white)
                            .offset(x: sc.m(3.6), y: sc.m(1.7))
                    }
                    .offset(y: a < 1 ? 0 : sc.m(ResultLayout.playDY))
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            Text(Format.duration(r.duration))
                .font(.system(size: sc.font(ResultLayout.badgeFont), weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, sc.m(12))
                .frame(minWidth: sc.m(ResultLayout.badgeWidth), minHeight: sc.m(ResultLayout.badgeHeight))
                .background(RoundedRectangle(cornerRadius: sc.m(ResultLayout.badgeRadius), style: .continuous)
                    .fill(Color.black.opacity(0.62)))
                .padding(.trailing, sc.m(ResultLayout.badgeRightInset))
                .padding(.bottom, sc.m(ResultLayout.badgeBottomInset))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .accessibilityHidden(true)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        }
        .buttonStyle(PressDimStyle(pressed: 0.92))
        .accessibilityLabel("できあがった動画、\(Format.seconds(r.duration))")
        .accessibilityValue(playing ? "再生中" : "停止中")
        .accessibilityHint(playing ? "ダブルタップで一時停止します" : "ダブルタップで再生します")
        .accessibilityIdentifier("resultVideo")
        .opacity(appeared ? 1 : 0)
        .padding(.leading, a < 1 ? 0 : sc.m(ResultLayout.videoLeft))
        .frame(maxWidth: .infinity, alignment: a < 1 ? .center : .leading)
    }

    private func togglePlay() {
        if playing {
            player.pause()
        } else {
            player.player.play()
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { playing.toggle() }
    }

    // MARK: チェックと見出し

    private func doneLine(_ sc: ResultScale) -> some View {
        // チェックの丸は文字の大きさの設定で 1.8 倍まで(大きな文字で、見出しに比べて小さくなりすぎないように)
        let cz = min(sc.type, 1.8)
        return HStack(spacing: sc.m(ResultLayout.checkGap)) {
            Image(systemName: "checkmark")
                .font(.system(size: sc.m(ResultLayout.checkGlyph) * cz, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: sc.m(ResultLayout.checkDiameter) * cz, height: sc.m(ResultLayout.checkDiameter) * cz)
                .background(Circle().fill(ResultLayout.checkOrange))
                .accessibilityHidden(true)
            Text("動画の作成が完了しました！")
                .font(.system(size: sc.font(ResultLayout.doneFont), weight: .heavy))
                .foregroundStyle(OwnerArt.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, sc.m(30))
        .offset(x: sc.m(ResultLayout.doneDX))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("resultDone")
    }

    @ViewBuilder
    private func notes(_ r: EditResult, _ sc: ResultScale) -> some View {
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
            .padding(.horizontal, sc.m(ResultLayout.rowLeft))
            .padding(.top, sc.m(16))
        }
    }

    // MARK: 写真に保存・編集する

    private func buttons(_ r: EditResult, _ sc: ResultScale) -> some View {
        // 幅の比は原画のとおり(461.5 : 299)。入らなければ縦に積む(とても大きな文字)。ボタンは 1 つずつだけ作る(SideBySideOrStacked)
        SideBySideOrStacked(hSpacing: sc.m(ResultLayout.buttonsSpacing), vSpacing: sc.m(20),
                            weights: [ResultLayout.saveWidth, ResultLayout.editWidth]) {
            saveButton(r, sc)
            Button {
                editing = true
            } label: {
                HStack(spacing: sc.m(28)) {
                    PencilIcon(lineWidth: sc.m(3.2))
                        .frame(width: sc.m(37), height: sc.m(37))
                        .scaleEffect(1.1)
                        .offset(x: sc.m(4.2), y: sc.m(2.7))
                        .accessibilityHidden(true)
                    Text("編集する")
                        .font(.system(size: sc.font(ResultLayout.buttonFont), weight: .heavy))
                        .offset(x: sc.m(2.7))
                }
                .foregroundStyle(OwnerArt.text)
                .padding(.horizontal, sc.m(20))
                .frame(maxWidth: .infinity, minHeight: sc.m(ResultLayout.buttonHeight))
                .background(GlassFill(top: ResultLayout.glassTop, bottom: ResultLayout.glassBottom, edge: .white.opacity(0.11)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressDimStyle())
            .disabled(model.isBusy)
            .accessibilityLabel("編集する")
            .accessibilityHint("カット・字幕・音楽などを直します")
            .accessibilityIdentifier("editButton")
        }
    }

    @ViewBuilder
    private func saveButton(_ r: EditResult, _ sc: ResultScale) -> some View {
        if r.savedToPhotos {
            // 主ボタンの場所に、同じ大きさのガラスの面と柿色のチェック(押しても何もしない。読み上げではボタンではなく文字)
            HStack(spacing: sc.m(22)) {
                Image(systemName: "checkmark")
                    .font(.system(size: sc.font(16), weight: .heavy))
                    .foregroundStyle(OwnerArt.orange)
                    .symbolEffect(.bounce, value: savedBounce)
                Text("保存しました")
                    .font(.system(size: sc.font(ResultLayout.buttonFont), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
            }
            .padding(.horizontal, sc.m(20))
            .frame(maxWidth: .infinity, minHeight: sc.m(ResultLayout.buttonHeight))
            .background(GlassFill(top: ResultLayout.glassTop, bottom: ResultLayout.glassBottom, edge: .white.opacity(0.16)))
            .onAppear { if !reduceMotion { savedBounce += 1 } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("savedLabel")
            .saveTraceForScreenshots(model)
        } else {
            // 保存の途中は「保存しています」と出して押せなくする(状態はモデルが持つ。画面が作り直されても消えない)
            let saving = model.isSaving(r.id)
            Button {
                model.saveToPhotos(r.id)
            } label: {
                HStack(spacing: sc.m(24)) {
                    if saving {
                        ProgressView().tint(.white)
                    } else {
                        TrayArrowDown(lineWidth: sc.m(3.4))
                            .frame(width: sc.m(35), height: sc.m(39))
                            .accessibilityHidden(true)
                    }
                    Text(saving ? "保存しています" : "写真に保存")
                        .font(.system(size: sc.font(ResultLayout.buttonFont), weight: .heavy))
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, sc.m(20))
                .offset(x: sc.m(ResultLayout.saveContentDX))
            }
            .buttonStyle(OwnerPrimaryButtonStyle(height: sc.m(ResultLayout.buttonHeight), glow: sc.m(ResultLayout.saveGlow), busy: saving,
                                                 glowOpacity: ResultLayout.saveGlowOpacity))
            .disabled(saving || model.isBusy)
            .accessibilityLabel(saving ? "保存しています" : "写真に保存")
            .accessibilityIdentifier("saveButton")
            .saveTraceForScreenshots(model)
            .countAppearancesForScreenshots(model)
        }
    }

    // MARK: 3 つの行

    /// 「AIに再編集を依頼」: 同じ解析から、別のスタイルで作り直す(スタイルを選ぶシート)
    private func restyleRow(_ r: EditResult, _ sc: ResultScale) -> some View {
        Button {
            sheet = .restyle
        } label: {
            ResultRow(sc: sc, title: "AIに再編集を依頼", subtitle: "別のスタイルで再作成できます") { _ in
                Image(systemName: "film")
                    .font(.system(size: sc.font(ResultLayout.filmFont), weight: .medium))
            }
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .disabled(r.context == nil)
        .accessibilityHint("Vlog・SNS用（縦）・ゆったりから選んで、同じ動画から作り直します")
        .accessibilityIdentifier("restyleRow")
    }

    /// 「動画を編集する」: 「編集する」と同じ「動画を編集する」の画面(カット・字幕・音楽・その他)
    private func editRow(_ r: EditResult, _ sc: ResultScale) -> some View {
        Button {
            editing = true
        } label: {
            ResultRow(sc: sc, title: "動画を編集する", subtitle: "カットやテキスト追加など") { _ in
                Image(systemName: "crop")
                    .font(.system(size: sc.font(ResultLayout.cropFont), weight: .medium))
            }
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .accessibilityHint("前後を切る・場面を外す・字幕を直す・音楽を変えるができます")
        .accessibilityIdentifier("editVideoRow")
    }

    /// 「シェアする」: 共有のシート(ほかのアプリ・SNS に送る)
    private func shareRow(_ r: EditResult, _ sc: ResultScale) -> some View {
        let title = "Clipwrap・" + [r.day.map(Format.day), r.style.cardName].compactMap { $0 }.joined(separator: "・")
        // できあがりの絵は少し遅れて読み込まれる。絵の有る・無しで別のボタンにすると、読み込んだときにボタンが作り直されるので、1 つのボタンにする
        let preview = r.thumbnail.map { Image(uiImage: $0) } ?? Image(systemName: "film")
        return ShareLink(item: r.outputURL, preview: SharePreview(title, image: preview)) {
            ResultRow(sc: sc, title: "シェアする", subtitle: "SNSでシェアできます") { side in
                ShareNodes(lineWidth: sc.m(3.6))
                    .frame(width: side * 42 / 90, height: side * 46 / 90)
            }
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .accessibilityLabel("シェアする")
        .accessibilityHint("SNS やほかのアプリに送ります")
        .accessibilityIdentifier("shareButton")
    }

    // MARK: ヒントのカード(今のコマを写真として保存)

    private func stillCard(_ r: EditResult, _ sc: ResultScale) -> some View {
        let saving = model.isSavingStill(r.id)
        let done = r.stillSavedAt
        let text = done.map { "\(Format.duration($0)) のコマを、写真として保存しました" } ?? "この動画は、写真としても保存できます"
        return Button {
            model.saveStill(r.id, at: player.player.currentTime().seconds)
        } label: {
            HStack(spacing: sc.m(ResultLayout.tipTextGap)) {
                Group {
                    if saving {
                        ProgressView().tint(.white)
                    } else if done != nil {
                        Image(systemName: "checkmark")
                            .font(.system(size: sc.font(16), weight: .heavy))
                            .foregroundStyle(OwnerArt.orange)
                    } else {
                        BulbIcon(lineWidth: sc.m(3.4))
                            .foregroundStyle(Color.white.opacity(0.63))
                            .frame(width: sc.m(35), height: sc.m(48))
                    }
                }
                .frame(width: sc.m(ResultLayout.bulbWidth))
                .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: sc.font(ResultLayout.tipFont)))
                    .foregroundStyle(Color.white.opacity(0.77))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, sc.m(ResultLayout.bulbLeft))
            .padding(.trailing, sc.m(24))
            .padding(.vertical, sc.m(10))
            .frame(maxWidth: .infinity, minHeight: max(44, sc.m(ResultLayout.tipHeight)))
            .background(ResultCardFill(radius: sc.m(ResultLayout.rowRadius), top: ResultLayout.tipTop, bottom: ResultLayout.tipBottom,
                                       edge: .white.opacity(0.055), lineWidth: sc.m(3)))
            .contentShape(RoundedRectangle(cornerRadius: sc.m(ResultLayout.rowRadius), style: .continuous))
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .disabled(saving || model.isBusy)
        .accessibilityLabel(done == nil ? "今のコマを写真として保存" : text)
        .accessibilityHint("動画の今表示しているコマを、写真に保存します")
        .accessibilityIdentifier("saveStill")
    }

    // MARK: シート

    @ViewBuilder
    private func sheetContent(_ s: ResultSheet) -> some View {
        if let r = model.result(id) {
            switch s {
            case .tools:
                EditToolsSheet(result: r) { next in
                    pending = { sheet = next }
                }
            case .restyle:
                RestyleSheet(current: r.styleID,
                             made: Set(EditStyle.all.map(\.id).filter { model.version(of: r.parentID ?? r.id, style: $0) != nil })) { style in
                    pending = { model.makeStyleVersion(of: id, style: style) }
                }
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

    /// 表紙の行のうち、撮影日の後ろ「13秒・Vlog」(スタイルの名前は作る前の確認のカードと同じ。SNS は「SNS用（縦）」)。
    /// 2026-12-31 から画面には出さない(原画に無い)。編集のシートの見出しの下に出す
    nonisolated static func metaRest(duration: Double, style: EditStyle) -> String {
        [Format.seconds(duration), style.cardName].joined(separator: "・")
    }

    /// 別のスタイルのシートの「SNS用（縦）」の読み上げ(前の道具のタイルの名前と値。テストから使う)
    nonisolated static let makeSNSTitle = "SNS用（縦）も作る"
    nonisolated static let makeSNSValue = "縦の動画を追加"
    /// 画面に出す名前: 折り返すときは文節の「SNS用（縦）/ も作る」で
    nonisolated static var makeSNSDisplayTitle: String { "SNS用（縦）" + Format.keepTokensTogether("も作る") }
}

/// できあがりの寸法(オーナーの原画の画素。850 幅。6.9 インチでは 1pt = 1.932 画素)と色
enum ResultLayout {
    static let mockWidth: CGFloat = 850
    static let mockHeight: CGFloat = 1850
    /// 上の帯の下の端(原画の板のこの行まで。スクロールした中身はこの下に入る)
    static let headerBottom: CGFloat = 214
    /// 上の帯の部品の縦の真ん中・横の真ん中(‹ 62.5・名前 423・ホームの印 775.5)
    static let headerCenterY: CGFloat = 158
    static let backX: CGFloat = 65.5
    static let titleX: CGFloat = 425
    static let homeX: CGFloat = 775.5
    static let titleFont: CGFloat = 18.5
    static let backFont: CGFloat = 22
    /// 動画のカード(左 23.6・右 825・上 224.8・高さ 428.7、角 32)。縦の動画は高さ 820
    static let videoTop: CGFloat = 224.8
    static let videoLeft: CGFloat = 23.6
    static let videoRight: CGFloat = 825
    static let videoHeight: CGFloat = 428.7
    static let videoRadius: CGFloat = 32
    static let portraitVideoHeight: CGFloat = 820
    /// 再生の丸(直径 124.5、真ん中はカードの真ん中より 4 上)・三角(高さ 37)
    static let playDiameter: CGFloat = 124.5
    static let playGlyph: CGFloat = 57
    static let playDY: CGFloat = -4.2
    /// 長さの札(90×48、右 18.5・下 15 の所、角 14、黒 72%)
    static let badgeWidth: CGFloat = 90
    static let badgeHeight: CGFloat = 48
    static let badgeRadius: CGFloat = 14
    static let badgeRightInset: CGFloat = 18.5
    static let badgeBottomInset: CGFloat = 15
    static let badgeFont: CGFloat = 13.9
    /// チェックと見出し(枠 700〜764。丸の直径 45、丸と文字の間 29)
    static let doneGap: CGFloat = 700 - 653.5
    static let doneSlot: CGFloat = 64
    static let checkDiameter: CGFloat = 45
    static let checkGlyph: CGFloat = 22
    static let checkGap: CGFloat = 27
    static let doneFont: CGFloat = 19
    static let doneDX: CGFloat = 3
    static let checkOrange = Color(red: 1, green: 0x7E / 255, blue: 0x10 / 255)
    /// 下の文(枠 764〜807)
    static let subSlot: CGFloat = 43
    static let subFont: CGFloat = 13.5
    static let subTracking: CGFloat = 0.69
    /// 下の文の横のずれ(「。」の後ろの空きで、真ん中が右に寄るのを戻す)
    static let subDX: CGFloat = -7
    /// 写真に保存(31.5〜493)・編集する(519.5〜818.5)、上 848.5・高さ 110
    static let buttonsGap: CGFloat = 848.5 - 807
    static let buttonsLeft: CGFloat = 31.5
    static let buttonsRight: CGFloat = 818.5
    static let buttonsSpacing: CGFloat = 26.5
    static let saveWidth: CGFloat = 461.5
    static let editWidth: CGFloat = 299
    static let buttonHeight: CGFloat = 110
    static let buttonFont: CGFloat = 16.4
    static let saveContentDX: CGFloat = 3.75
    static let saveGlow: CGFloat = 26
    /// 原画の光はほかの画面の主ボタンより弱い(ボタンの下 4 画素で地より赤が +14 ほど)
    static let saveGlowOpacity: Double = 0.14
    static let glassTop = Color(red: 0x23 / 255, green: 0x23 / 255, blue: 0x23 / 255)
    static let glassBottom = Color(red: 0x20 / 255, green: 0x20 / 255, blue: 0x20 / 255)
    /// 「他の操作もできます」(枠 1020〜1064、左 31)
    static let sectionGap: CGFloat = 1020 - 958.5
    static let sectionSlot: CGFloat = 44
    static let sectionX: CGFloat = 31
    static let sectionFont: CGFloat = 15.2
    static let sectionTracking: CGFloat = 0.5
    /// 3 つの行(左 30.5・右 818.5、上 1077.5、高さ 128.5、間 26、角 32)
    static let rowsGap: CGFloat = 1077.5 - 1064
    static let rowLeft: CGFloat = 30.5
    static let rowRight: CGFloat = 818.5
    static let rowHeight: CGFloat = 128.5
    static let rowGap: CGFloat = 26
    static let rowRadius: CGFloat = 32
    static let rowTop = Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x19 / 255)
    static let rowBottom = Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x17 / 255)
    /// 行の印の四角(左 24.5、90×90、角 26、柿色 11%)と印・名前・補足・矢印
    static let tileLeft: CGFloat = 24.5
    static let tileSize: CGFloat = 90
    static let tileRadius: CGFloat = 26
    static let tileOrange = Color(red: 1, green: 0x83 / 255, blue: 0x09 / 255)
    static let tileTextGap: CGFloat = 34
    static let rowTitleFont: CGFloat = 15.6
    static let rowSubFont: CGFloat = 12.8
    static let rowLineGap: CGFloat = 8.8
    /// 名前と補足の組の縦のずれ(下へ)
    static let rowTextDY: CGFloat = 2.1
    static let chevronFont: CGFloat = 19.8
    static let chevronRight: CGFloat = 39
    static let filmFont: CGFloat = 22
    static let cropFont: CGFloat = 23
    /// ヒントのカード(上 1556.5、高さ 97.5。電球は左 40.5・幅 35、文字は 141 から)
    static let tipGap: CGFloat = 1556.5 - 1515
    static let tipHeight: CGFloat = 97.5
    static let tipTop = Color(red: 0x10 / 255, green: 0x10 / 255, blue: 0x12 / 255)
    static let tipBottom = Color(red: 0x0F / 255, green: 0x0F / 255, blue: 0x11 / 255)
    static let bulbLeft: CGFloat = 40.5
    static let bulbWidth: CGFloat = 35
    static let tipTextGap: CGFloat = 30
    static let tipFont: CGFloat = 14.25
}

/// 原画の画素 → pt(k = 欄の幅 / 850)と、文字の大きさ(6.9 インチの標準の文字で design pt。z = 欄の幅 / 440)
struct ResultScale {
    let k: CGFloat
    /// 文字の大きさの設定の倍率(標準 = 1)
    let type: CGFloat
    var z: CGFloat { k * ResultLayout.mockWidth / 440 }
    func m(_ px: CGFloat) -> CGFloat { px * k }
    func font(_ design: CGFloat) -> CGFloat { design * z * type }
    /// 文字の大きさの設定で変えない大きさ(上の帯の印)
    func fixedFont(_ design: CGFloat) -> CGFloat { design * z }
}

/// できあがりの背景: 地の黒 + 原画の板。6.9 インチ(高さが原画とほぼ同じ)では板をそのまま上から、
/// ほかの高さでは上の部分(0〜1000 の行)を上に、下の部分(フィルムと光)を画面の下に付ける。広い画面では左右を地の黒へ
struct ResultBackdrop: View {
    let k: CGFloat
    let column: CGFloat
    var lift: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let plate = OwnerPlate.result
            let s = plate.size
            let narrow = column < geo.size.width - 1
            let fade: CGFloat = narrow ? 160 : 0
            ZStack {
                OwnerArt.ink
                if narrow {
                    PlatePiece(name: plate.name, plateSize: s,
                               rect: CGRect(x: s.width - 340, y: s.height - 560, width: 340, height: 560),
                               k: k, fadeTop: 280, fadeLeading: 200)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                if abs(geo.size.height + lift - s.height * k) <= 8 {
                    PlatePiece(name: plate.name, plateSize: s, rect: CGRect(origin: .zero, size: s), k: k,
                               fadeLeading: fade, fadeTrailing: fade)
                        .frame(width: column)
                        .offset(y: -lift)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    PlatePiece(name: plate.name, plateSize: s, rect: CGRect(x: 0, y: 0, width: s.width, height: plate.split),
                               k: k, fadeBottom: 120, fadeLeading: fade, fadeTrailing: fade)
                        .frame(width: column)
                        .offset(y: -lift)
                        .frame(maxHeight: .infinity, alignment: .top)
                    PlatePiece(name: plate.name, plateSize: s,
                               rect: CGRect(x: 0, y: plate.split, width: s.width, height: s.height - plate.split),
                               k: k, fadeTop: 120, fadeLeading: fade, fadeTrailing: fade)
                        .frame(width: column)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 「他の操作もできます」の行: 暗いガラスの面、左に柿色の印の四角、名前と補足、右に矢印
struct ResultRow<Icon: View>: View {
    let sc: ResultScale
    let title: String
    let subtitle: String
    /// 印(引数は四角の一辺の pt)
    @ViewBuilder let icon: (CGFloat) -> Icon
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let tile = sc.m(ResultLayout.tileSize)
        HStack(spacing: 0) {
            if !typeSize.isAccessibilitySize {
                icon(tile)
                    .foregroundStyle(ResultLayout.tileOrange)
                    .frame(width: tile, height: tile)
                    .background(RoundedRectangle(cornerRadius: sc.m(ResultLayout.tileRadius), style: .continuous)
                        .fill(ResultLayout.tileOrange.opacity(0.11)))
                    .padding(.leading, sc.m(ResultLayout.tileLeft))
                    .padding(.trailing, sc.m(ResultLayout.tileTextGap))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: sc.m(ResultLayout.rowLineGap)) {
                Text(Self.tightLatin(title, kern: -sc.font(4.2)))
                    .font(.system(size: sc.font(ResultLayout.rowTitleFont), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
                Text(Self.tightLatin(subtitle, kern: -sc.font(2)))
                    .font(.system(size: sc.font(ResultLayout.rowSubFont)))
                    .foregroundStyle(Color.white.opacity(0.785))
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .padding(.leading, typeSize.isAccessibilitySize ? 20 : 0)
            .padding(.vertical, sc.m(12))
            .offset(y: typeSize.isAccessibilitySize ? 0 : sc.m(ResultLayout.rowTextDY))
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: sc.font(ResultLayout.chevronFont), weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))
                .padding(.trailing, sc.m(ResultLayout.chevronRight))
                .padding(.leading, 8)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(ResultLayout.rowHeight))
        .background(ResultCardFill(radius: sc.m(ResultLayout.rowRadius), top: ResultLayout.rowTop, bottom: ResultLayout.rowBottom,
                                   edge: .white.opacity(0.09), lineWidth: sc.m(3)))
        .contentShape(RoundedRectangle(cornerRadius: sc.m(ResultLayout.rowRadius), style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension ResultRow {
    /// 英字と日本語の間を原画どおりに詰める(iOS は「AIに」「SNSで」の英字の後ろに少し間を空けるため、最後の英字の後ろを kern だけ詰める)
    static func tightLatin(_ text: String, kern: CGFloat) -> AttributedString {
        var a = AttributedString(text)
        let chars = Array(text)
        for i in chars.indices.dropLast() where chars[i].isASCII && chars[i].isLetter && !chars[i + 1].isASCII {
            let start = a.index(a.startIndex, offsetByCharacters: i)
            let end = a.index(start, offsetByCharacters: 1)
            a[start..<end].kern = kern
        }
        return a
    }
}

/// できあがりの行・ヒントのカードの面(原画: 上下でほぼ同じ明るさの細い縁)
struct ResultCardFill: View {
    let radius: CGFloat
    let top: Color
    let bottom: Color
    let edge: Color
    let lineWidth: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(edge, lineWidth: lineWidth))
    }
}

/// 原画のホームの印: 角の丸い五角形の家(屋根は高さの 1/3 まで)と、床につながる戸
struct HouseIcon: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let lw = lineWidth, w = size.width - lw, h = size.height - lw, o = lw / 2
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o + x * w, y: o + y * h) }
            var house = Path()
            house.move(to: p(0, 1))
            house.addLine(to: p(0, 0.36))
            house.addLine(to: p(0.5, 0))
            house.addLine(to: p(1, 0.36))
            house.addLine(to: p(1, 1))
            house.closeSubpath()
            var door = Path()
            door.move(to: p(0.33, 1))
            door.addLine(to: p(0.33, 0.6))
            door.addLine(to: p(0.67, 0.6))
            door.addLine(to: p(0.67, 1))
            let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
            ctx.stroke(house, with: .foreground, style: style)
            ctx.stroke(door, with: .foreground, style: style)
        }
    }
}

/// 原画の「編集する」の印: 左下を向いた輪郭の鉛筆(先は平ら、上の端の近くに口金の線)
struct PencilIcon: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height), lw = lineWidth
            let d = CGPoint(x: 0.7071, y: -0.7071), n = CGPoint(x: 0.7071, y: 0.7071)
            func at(_ t: CGFloat, _ u: CGFloat) -> CGPoint {
                let x = 0.13 + d.x * t + n.x * u, y = 0.87 + d.y * t + n.y * u
                return CGPoint(x: lw / 2 + x * (s - lw), y: lw / 2 + y * (s - lw))
            }
            let hw: CGFloat = 0.155, len: CGFloat = 1.06
            var body = Path()
            body.move(to: at(0, -hw * 0.55))
            body.addLine(to: at(0.2, -hw))
            body.addLine(to: at(len, -hw))
            body.addLine(to: at(len, hw))
            body.addLine(to: at(0.2, hw))
            body.addLine(to: at(0, hw * 0.55))
            body.closeSubpath()
            var band = Path()
            band.move(to: at(len - 0.26, -hw))
            band.addLine(to: at(len - 0.26, hw))
            let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
            ctx.stroke(body, with: .foreground, style: style)
            ctx.stroke(band, with: .foreground, style: style)
        }
    }
}

/// 原画のヒントの電球: 丸い球・すぼまった首と横の線・下に離れた丸い口金
struct BulbIcon: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let lw = lineWidth, w = size.width, h = size.height
            let r = (w - lw) / 2
            let c = CGPoint(x: w / 2, y: lw / 2 + r)
            var glass = Path()
            // 球の左下から上を回って右下へ(首の上の端 = 球の下の 35° ずつ手前)
            glass.addArc(center: c, radius: r, startAngle: .degrees(130), endAngle: .degrees(50), clockwise: false)
            let neckY = h * 0.70
            glass.addLine(to: CGPoint(x: w * 0.68, y: neckY))
            glass.addLine(to: CGPoint(x: w * 0.32, y: neckY))
            glass.closeSubpath()
            var cap = Path()
            cap.move(to: CGPoint(x: w * 0.30, y: h * 0.83))
            cap.addQuadCurve(to: CGPoint(x: w * 0.70, y: h * 0.83), control: CGPoint(x: w * 0.5, y: h * 1.07))
            let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
            ctx.stroke(glass, with: .foreground, style: style)
            ctx.stroke(cap, with: .foreground, style: style)
        }
    }
}

/// 「写真に保存」の印: 開いた箱(下の角が丸い U の形)に、上から下向きの矢印
struct TrayArrowDown: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, lw = lineWidth
            var tray = Path()
            let r = w * 0.2
            tray.move(to: CGPoint(x: lw / 2, y: h * 0.42))
            tray.addLine(to: CGPoint(x: lw / 2, y: h - lw / 2 - r))
            tray.addQuadCurve(to: CGPoint(x: lw / 2 + r, y: h - lw / 2), control: CGPoint(x: lw / 2, y: h - lw / 2))
            tray.addLine(to: CGPoint(x: w - lw / 2 - r, y: h - lw / 2))
            tray.addQuadCurve(to: CGPoint(x: w - lw / 2, y: h - lw / 2 - r), control: CGPoint(x: w - lw / 2, y: h - lw / 2))
            tray.addLine(to: CGPoint(x: w - lw / 2, y: h * 0.42))
            var arrow = Path()
            arrow.move(to: CGPoint(x: w / 2, y: lw / 2))
            arrow.addLine(to: CGPoint(x: w / 2, y: h * 0.66))
            arrow.move(to: CGPoint(x: w / 2 - w * 0.24, y: h * 0.44))
            arrow.addLine(to: CGPoint(x: w / 2, y: h * 0.67))
            arrow.addLine(to: CGPoint(x: w / 2 + w * 0.24, y: h * 0.44))
            let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
            ctx.stroke(tray, with: .foreground, style: style)
            ctx.stroke(arrow, with: .foreground, style: style)
        }
    }
}

/// 「シェアする」の印: 3 つの輪(左・右上・右下)を 2 本の線でつなぐ
struct ShareNodes: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, lw = lineWidth
            let r = w * 0.17
            let a = CGPoint(x: r + lw / 2, y: h / 2)
            let b = CGPoint(x: w - r - lw / 2, y: r + lw / 2)
            let c = CGPoint(x: w - r - lw / 2, y: h - r - lw / 2)
            let style = StrokeStyle(lineWidth: lw, lineCap: .round)
            for p in [a, b, c] {
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .foreground, style: style)
            }
            func edge(_ p: CGPoint, _ q: CGPoint) -> Path {
                let dx = q.x - p.x, dy = q.y - p.y, d = max(1, hypot(dx, dy))
                var path = Path()
                path.move(to: CGPoint(x: p.x + dx / d * r, y: p.y + dy / d * r))
                path.addLine(to: CGPoint(x: q.x - dx / d * r, y: q.y - dy / d * r))
                return path
            }
            ctx.stroke(edge(a, b), with: .foreground, style: style)
            ctx.stroke(edge(a, c), with: .foreground, style: style)
        }
    }
}

/// 動画の面(AVPlayerLayer。カードいっぱいに、はみ出す所は切る)。再生の操作の部品は出さない(真ん中の再生の丸で操作する)
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.playerLayer.videoGravity = .resizeAspectFill
        v.playerLayer.player = player
        v.backgroundColor = .black
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ uiView: LayerView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }
}

/// 「編集する」「動画を編集する」: 編集の道具を選ぶ(場面を外す = カット・字幕を直す = 文字・音楽)。選ぶと閉じて、その道具のシートを開く
struct EditToolsSheet: View {
    let result: EditResult
    let onPick: (ResultSheet) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(ResultScreen.metaRest(duration: result.duration, style: result.style))
                        .font(.footnote)
                        .foregroundStyle(OwnerArt.textSoft)
                    tool("scenesButton", icon: "film.stack", title: "AIが選んだ場面",
                         detail: result.context != nil ? "\(result.plan.segments.count)場面・いらない場面を外せます（カット）"
                                                       : "\(result.plan.segments.count)場面・選んだ理由を見られます",
                         next: .scenes)
                    if result.canEditSubtitles, let edits = result.subtitleEdits {
                        tool("editSubtitles", icon: "captions.bubble", title: "字幕を直す",
                             detail: "\(edits.items.count)件・字幕の文字を直す・消す", next: .subtitles)
                    }
                    if result.context != nil {
                        tool("musicButton", icon: "music.note", title: "音楽",
                             detail: result.musicOn ? "おまかせ" : "なし（元の音だけ）", next: .music)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .navigationTitle("編集する")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        // とても大きな文字では、はじめから全部の高さで開く(半分の高さでは道具が 1 つしか見えない)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .ownerSheet()
    }

    private func tool(_ id: String, icon: String, title: String, detail: String, next: ResultSheet) -> some View {
        Button {
            onPick(next)
            dismiss()
        } label: {
            HStack(spacing: 14) {
                OwnerIconBadge(systemName: icon, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(OwnerArt.text)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(OwnerArt.textSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(OwnerArt.textDim)
            }
            .padding(16)
            .frame(minHeight: 64)
            .background(GlassFill(radius: OwnerArt.cardRadius))
            .contentShape(RoundedRectangle(cornerRadius: OwnerArt.cardRadius, style: .continuous))
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityIdentifier(id)
    }
}

/// 「AIに再編集を依頼」: 別のスタイルを選んで、同じ動画から AI に場面を選び直してもらう(解析はやり直さない)。
/// 今のスタイルは選べない。もう作ってあるスタイルは、作り直さずにそれを出す
struct RestyleSheet: View {
    let current: String
    /// もう作ってあるスタイル(今のも含む)
    let made: Set<String>
    let onPick: (EditStyle) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("同じ動画から、AIが別のスタイルで場面を選び直して作ります。今の動画もそのまま残ります。")
                        .font(.footnote)
                        .foregroundStyle(OwnerArt.textSoft)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(EditStyle.all, id: \.id) { s in option(s) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .navigationTitle("別のスタイルで作り直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("別のスタイルで作り直す")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .ownerSheet()
    }

    /// 識別子: SNS は前からの「makeSNS」、ほかは「remake-<スタイル>」
    nonisolated static func identifier(_ id: String) -> String {
        id == EditStyle.sns.id ? "makeSNS" : "remake-\(id)"
    }

    private func option(_ s: EditStyle) -> some View {
        let isCurrent = s.id == current
        let exists = made.contains(s.id) && !isCurrent
        let state = isCurrent ? "今の動画" : (exists ? "作ってあります" : nil)
        return Button {
            onPick(s)
            dismiss()
        } label: {
            HStack(spacing: 14) {
                OwnerIconBadge(systemName: s.id == EditStyle.sns.id ? "rectangle.portrait" : "rectangle", size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.cardName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(OwnerArt.text)
                    Text(PrepareView.cardLines(s.id).replacingOccurrences(of: "\n", with: ""))
                        .font(.subheadline)
                        .foregroundStyle(OwnerArt.textSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    if let state {
                        Text(state)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(OwnerArt.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                OwnerSelectMark(selected: isCurrent)
            }
            .padding(16)
            .background(OwnerSelectableFill(selected: isCurrent))
            .contentShape(RoundedRectangle(cornerRadius: OwnerArt.cardRadius, style: .continuous))
        }
        .buttonStyle(PressDimStyle(pressed: 0.85))
        .disabled(isCurrent)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(s.id == EditStyle.sns.id ? ResultScreen.makeSNSTitle : "\(s.cardName)も作る")
        .accessibilityValue(state ?? (s.id == EditStyle.sns.id ? ResultScreen.makeSNSValue : "横の動画を追加"))
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .accessibilityIdentifier(Self.identifier(s.id))
    }
}

/// AI が選んだ場面(場面の絵・わかる言葉の理由)。場面を外して作り直せる(解析はやり直さない)
struct ScenesSheet: View {
    let result: EditResult
    let canRemove: Bool
    let onApply: ([Int]) -> Void
    /// 開いたときに外してあった場面(「動画を編集する」の画面の直し)。これと同じなら「反映する」は押せない
    private let initial: Set<Int>
    @State private var removed: Set<Int>
    @State private var thumbs: [Int: UIImage] = [:]

    init(result: EditResult, canRemove: Bool, removed: Set<Int> = [], onApply: @escaping ([Int]) -> Void) {
        self.result = result
        self.canRemove = canRemove
        self.onApply = onApply
        initial = removed
        _removed = State(initialValue: removed)
    }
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
                        .minimumScaleFactor(0.5)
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
                        .disabled(removed == initial)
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

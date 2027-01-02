import AVFoundation
import AVKit
import SwiftUI
import VAECore

/// 「動画を編集する」(オーナーの原画 EditA-owner-mock.jpeg、644×1199、2026-12-31「これも再現して」)。
/// できあがりの「編集する」「動画を編集する」から開く。上の帯(‹・「動画を編集する」・ガラスの「リセット」)、動画のカード(再生の丸・長さの札)、
/// ガラスのタブ(カット・字幕・音楽・その他)、カットのタブは切り取り(開始・終了の吹き出しと柿色の取っ手、できあがりのコマの帯)、
/// 再生の行(再生・時刻・全画面)、「BGMを選ぶ」の行(原画は「BGMを追加する」。2027-01-01「文言を直して」)、柿色の「編集を完了する」。
/// 背景は原画から切り出した上の帯(左上のフィルム)と下の板(左下の光・右下のフィルム)、間は原画の地の色の無地(EditLayout.bg)。
/// 原画は 6.9 インチより縦が短い(644×1199 = 440×819pt)ので、上から並べ、「編集を完了する」と下の板は画面の下に付ける。
/// 直しは画面の中だけに持ち(EditDraft)、「編集を完了する」でまとめて 1 回書き出し直す(EditTrim.application → EditorModel.rerender(.edits))
struct EditVideoView: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    /// 「編集を完了する」: 書き出し直す設定(直しが無ければ nil = 閉じるだけ)
    let onFinish: (EditApplication?) -> Void
    /// ‹(直しを捨てて閉じる)
    let onCancel: () -> Void

    @State private var draft: EditDraft?
    @State private var initial: EditDraft?
    @State private var tab: EditTab = .cut
    @State private var sheet: EditVideoSheet?
    @State private var fullScreen = false
    @State private var confirmLeave = false
    @State private var thumbs: [Int: UIImage] = [:]
    @State private var dragOrigin: Double?
    @StateObject private var player = TrimPlayer()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var typeUnit: CGFloat = 100

    private var result: EditResult? { model.result(id) }
    private var changed: Bool { draft != nil && draft != initial }

    var body: some View {
        GeometryReader { geo in
            let col = Self.columnWidth(geo.size)
            let sc = EditScale(k: col / EditLayout.mockWidth, type: typeUnit / 100)
            let lift = Self.topLift(geo.size, k: sc.k)
            let bottomInset = OwnerArt.windowInsets().bottom
            ZStack(alignment: .top) {
                EditBackdrop(k: sc.k, column: col, lift: lift)
                VStack(spacing: 0) {
                    header(sc, lift: lift)
                        .frame(width: col)
                    if let r = result, let d = draft {
                        ScrollView {
                            content(r, d, sc)
                                .padding(.top, sc.m(EditLayout.videoTop - EditLayout.headerBottom))
                                .padding(.bottom, sc.m(20))
                                .frame(width: col)
                                .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .noTopEdgeEffect()
                        finishBar(r, d, sc, bottomInset: bottomInset)
                            .frame(width: col)
                    } else {
                        Spacer()
                    }
                }
                .frame(width: geo.size.width)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .background(EditLayout.bg.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .onAppear(perform: start)
        .onDisappear { if !fullScreen { player.teardown() } }
        .onChange(of: draft?.start) { _, _ in syncRange() }
        .onChange(of: draft?.end) { _, _ in syncRange() }
        .confirmationDialog("編集した内容を破棄しますか？", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("破棄して戻る", role: .destructive) { leave() }
            Button("編集を続ける", role: .cancel) {}
        } message: {
            Text("「編集を完了する」を押すまで、動画は変わりません")
        }
        .sheet(item: $sheet) { s in
            sheetContent(s)
                .screenshotAppearance()
        }
        .fullScreenCover(isPresented: $fullScreen, onDismiss: { player.syncAfterFullScreen() }) {
            FullScreenPreview(player: player.player)
                .screenshotAppearance()
        }
    }

    /// 欄の幅(pt)。iPhone は画面の幅。iPad はほかの原画の画面と同じ 560pt を下限に、縦で原画の高さが入る幅まで(680 まで)
    nonisolated static func columnWidth(_ size: CGSize) -> CGFloat {
        guard size.width > 560 else { return size.width }
        let fit = (size.height - 40) * EditLayout.mockWidth / EditLayout.mockHeight
        return min(size.width, max(560, min(680, fit)))
    }

    /// 縦の短い iPhone(SE、状態の表示 20pt)で上を詰める量。原画の上の 80 画素(6.9 インチで 55pt)は状態の表示の分
    nonisolated static func topLift(_ size: CGSize, k: CGFloat) -> CGFloat {
        OwnerArt.isShortPhone(size) ? max(0, (80 * k - 24).rounded()) : 0
    }

    private func start() {
        guard let r = result else { return }
        if draft == nil {
            let d = EditDraft(result: r, baseShortSide: model.renderShortSide)
            draft = d
            initial = d
        }
        if let d = draft { player.load(r.outputURL, start: d.start, end: d.end) }
        if thumbs.isEmpty { Task { await loadThumbs(r) } }
    }

    private func syncRange() {
        guard let d = draft else { return }
        player.setRange(d.start, d.end)
    }

    private func leave() {
        player.pause()
        onCancel()
    }

    private func finish() {
        guard let r = result, let d = draft else { return }
        player.pause()
        onFinish(changed ? EditTrim.application(for: r, draft: d, baseShortSide: model.renderShortSide) : nil)
    }

    private func reset() {
        guard let i = initial else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { draft = i }
        player.pause()
        player.seek(i.start)
    }

    /// 帯のコマ(できあがりの動画を同じ間隔で)
    private func loadThumbs(_ r: EditResult) async {
        let n = EditLayout.thumbCount
        for i in 0..<n {
            let t = r.duration * (Double(i) + 0.5) / Double(n)
            if let img = await Thumbnailer.image(r.outputURL, at: t, maxSide: 240) { thumbs[i] = img }
        }
    }

    // MARK: 上の帯

    private func header(_ sc: EditScale, lift: CGFloat) -> some View {
        let cy = max(sc.m(EditLayout.headerCenterY) - lift, 42)
        let hf = min(sc.type, 1.3)
        // ‹・リセットの押す所。状態の表示にかけない(印・ガラスの位置は原画のまま。OwnerArt.headerHit)
        let backSide = max(44, sc.m(66))
        let backHit = OwnerArt.headerHit(cy: cy, side: backSide)
        let resetSide = max(44, sc.m(EditLayout.resetHeight), 34)
        let resetHit = OwnerArt.headerHit(cy: cy, side: resetSide)
        return ZStack(alignment: .topLeading) {
            Color.clear
            Text("動画を編集する")
                .font(.system(size: sc.fixedFont(EditLayout.titleFont) * hf, weight: .bold))
                .tracking(sc.fixedFont(EditLayout.titleTracking))
                .foregroundStyle(OwnerArt.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: sc.m(360))
                .position(x: sc.m(EditLayout.titleX), y: cy)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("editVideoTitle")
            Button {
                if changed { confirmLeave = true } else { leave() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: sc.fixedFont(EditLayout.backFont), weight: .regular))
                    .foregroundStyle(OwnerArt.text)
                    .offset(y: backHit.dy)
                    .frame(width: backSide, height: backSide)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle())
            .position(x: sc.m(EditLayout.backX), y: backHit.center)
            .accessibilityLabel("戻る")
            .accessibilityHint(changed ? "編集した内容を破棄して、できあがりに戻ります" : "できあがりに戻ります")
            .accessibilityIdentifier("editBack")
            Button(action: reset) {
                Text("リセット")
                    .font(.system(size: sc.fixedFont(EditLayout.resetFont) * hf, weight: .semibold))
                    .tracking(sc.fixedFont(EditLayout.resetTracking))
                    .foregroundStyle(changed ? OwnerArt.text : OwnerArt.text.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: sc.m(EditLayout.resetRight - EditLayout.resetLeft), height: max(sc.m(EditLayout.resetHeight), 34))
                    .background(GlassFill(top: EditLayout.resetTop, bottom: EditLayout.resetBottom, edge: .white.opacity(0.07)))
                    .offset(y: resetHit.dy)
                    .frame(minHeight: resetSide)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle())
            .disabled(!changed)
            .position(x: sc.m((EditLayout.resetLeft + EditLayout.resetRight) / 2), y: resetHit.center)
            .accessibilityHint("この画面で直した内容を、すべて元に戻します")
            .accessibilityIdentifier("editReset")
        }
        .frame(height: sc.m(EditLayout.headerBottom) - lift)
    }

    // MARK: 中身

    private func content(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            videoCard(r, d, sc)
            tabBar(sc)
                .padding(.top, sc.m(EditLayout.tabsTop - EditLayout.videoBottom))
            Group {
                switch tab {
                case .cut: cutTab(r, d, sc)
                case .subtitles: subtitlesTab(r, d, sc)
                case .music: musicTab(r, d, sc)
                case .other: otherTab(r, d, sc)
                }
            }
            .frame(maxWidth: .infinity, minHeight: sc.m(EditLayout.tabContentHeight), alignment: .top)
            controls(r, d, sc)
            bgmRow(r, d, sc)
                .padding(.top, sc.m(EditLayout.bgmTop - EditLayout.controlsBottom))
        }
        .disabled(model.isBusy)
    }

    // MARK: 動画のカード

    private func videoCard(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        let shape = RoundedRectangle(cornerRadius: sc.m(EditLayout.videoRadius), style: .continuous)
        let len = EditTrim.length(r.plan, removing: d.removedScenes, from: d.start, to: d.end)
        return Button {
            player.toggle()
        } label: {
            ZStack {
                Color.black
                // 縦の動画(SNS用)は横のカードで切り抜くと上下の 7 割が見えない(切り取りの確かめにならない)ので、切らずに収める
                PlayerLayerView(player: player.player, gravity: EditTrim.previewGravity(r.outputSize))
                if !player.playing {
                    Circle()
                        .fill(Color.black.opacity(EditLayout.playOpacity))
                        .frame(width: sc.m(EditLayout.playDiameter), height: sc.m(EditLayout.playDiameter))
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: sc.m(EditLayout.playGlyph), weight: .regular))
                                .foregroundStyle(.white)
                                .offset(x: sc.m(EditLayout.playGlyphDX), y: sc.m(EditLayout.playGlyphDY))
                        }
                        .offset(x: sc.m(EditLayout.playDX), y: sc.m(EditLayout.playDY))
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                Text(EditTrim.badge(len))
                    .font(.system(size: sc.font(EditLayout.badgeFont), weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, sc.m(10))
                    .frame(minWidth: sc.m(EditLayout.badgeWidth), minHeight: sc.m(EditLayout.badgeHeight))
                    .background(RoundedRectangle(cornerRadius: sc.m(EditLayout.badgeRadius), style: .continuous)
                        .fill(Color.black.opacity(EditLayout.badgeOpacity)))
                    .padding(.trailing, sc.m(EditLayout.badgeRightInset))
                    .padding(.bottom, sc.m(EditLayout.badgeBottomInset))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .accessibilityHidden(true)
            }
            .frame(width: sc.m(EditLayout.videoRight - EditLayout.videoLeft), height: sc.m(EditLayout.videoHeight))
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(PressDimStyle(pressed: 0.92))
        .accessibilityLabel("編集中の動画、\(Format.seconds(len))")
        .accessibilityValue(player.playing ? "再生中" : "停止中")
        .accessibilityHint(player.playing ? "ダブルタップで一時停止します" : "ダブルタップで、残す所を再生します")
        .accessibilityIdentifier("editPreview")
        .padding(.leading, sc.m(EditLayout.videoLeft))
    }

    // MARK: タブ

    private func tabBar(_ sc: EditScale) -> some View {
        let shape = RoundedRectangle(cornerRadius: sc.m(EditLayout.tabsRadius), style: .continuous)
        let h = max(sc.m(EditLayout.tabsHeight), sc.font(EditLayout.tabLabelFont) * 1.4 + sc.m(EditLayout.iconBox) + sc.m(30))
        return ZStack(alignment: .topLeading) {
            shape.fill(EditLayout.tabsFill)
                .overlay(shape.strokeBorder(Color.white.opacity(0.055), lineWidth: 1))
            ForEach(EditTab.allCases) { t in
                tabButton(t, sc, height: h)
                    .frame(width: sc.m(EditLayout.cellWidth), height: h - sc.m(EditLayout.cellTopInset + EditLayout.cellBottomInset))
                    .position(x: sc.m(EditLayout.tabCenters[t.index] - EditLayout.tabsLeft),
                              y: sc.m(EditLayout.cellTopInset) + (h - sc.m(EditLayout.cellTopInset + EditLayout.cellBottomInset)) / 2)
            }
        }
        .frame(width: sc.m(EditLayout.tabsRight - EditLayout.tabsLeft), height: h)
        .padding(.leading, sc.m(EditLayout.tabsLeft))
        .accessibilityElement(children: .contain)
    }

    private func tabButton(_ t: EditTab, _ sc: EditScale, height: CGFloat) -> some View {
        let selected = t == tab
        let cellShape = UnevenRoundedRectangle(topLeadingRadius: sc.m(EditLayout.cellRadius), bottomLeadingRadius: 0,
                                               bottomTrailingRadius: 0, topTrailingRadius: sc.m(EditLayout.cellRadius),
                                               style: .continuous)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { tab = t }
        } label: {
            ZStack(alignment: .bottom) {
                if selected {
                    cellShape.fill(LinearGradient(colors: [EditLayout.cellTop, EditLayout.cellBottom], startPoint: .top, endPoint: .bottom))
                    Rectangle()
                        .fill(EditLayout.underline)
                        .frame(height: sc.m(EditLayout.underlineHeight))
                        .padding(.horizontal, sc.m(EditLayout.underlineInset))
                        .padding(.bottom, sc.m(EditLayout.underlineBottom))
                }
                VStack(spacing: 0) {
                    t.icon(sc, selected: selected)
                        .frame(width: sc.m(EditLayout.iconBox), height: sc.m(EditLayout.iconBox))
                        .foregroundStyle(selected ? EditLayout.iconOrange : Color.white.opacity(0.95))
                        .padding(.top, sc.m(EditLayout.iconCenterY - EditLayout.cellTopInset - EditLayout.tabsTop - EditLayout.iconBox / 2))
                    Text(t.title)
                        .font(.system(size: sc.font(EditLayout.tabLabelFont), weight: selected ? .bold : .semibold))
                        .tracking(sc.font(EditLayout.tabLabelTracking))
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.94))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.top, sc.m(EditLayout.labelGap))
                    Spacer(minLength: 0)
                }
            }
            // タブのます全体を押す所に(選んでいないタブも。文字の幅だけだと 21pt ほどだった)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .accessibilityLabel(t.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(t.identifier)
    }

    // MARK: カット(切り取り)

    private func cutTab(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        // 吹き出しは文字の大きさの設定で 1.6 倍まで(取っ手の間に収まるように)
        let bubbleScale = max(1, min(sc.type, 1.6))
        let bubbleH = sc.m(EditLayout.bubbleHeight) * bubbleScale
        let extra = bubbleH - sc.m(EditLayout.bubbleHeight)
        let bodyBottom = sc.m(EditLayout.bubbleTop - EditLayout.tabsBottom) + bubbleH
        let tw = sc.m(EditLayout.tailWidth), th = sc.m(EditLayout.tailHeight)
        let dur = max(r.duration, 0.1)
        let xL = sc.m(EditLayout.lineLeft + EditLayout.lineSpan * d.start / dur)
        let xR = sc.m(EditLayout.lineLeft + EditLayout.lineSpan * d.end / dur)
        let stripTop = sc.m(EditLayout.stripTop - EditLayout.tabsBottom) + extra
        let lineTop = sc.m(EditLayout.lineTop - EditLayout.tabsBottom) + extra
        return ZStack(alignment: .topLeading) {
            Color.clear
            // 吹き出し(開始・終了の時刻)。取っ手について動き、重なるときは離す
            BubblePair(left: xL, right: xR, inset: sc.m(EditLayout.bubbleTailInset), gap: sc.m(8), edge: sc.m(8)) {
                bubble("開始 " + EditTrim.bubbleTime(d.start), sc, scale: bubbleScale)
                    .accessibilityIdentifier("trimStartLabel")
                bubble("終了 " + EditTrim.bubbleTime(d.end), sc, scale: bubbleScale)
                    .accessibilityIdentifier("trimEndLabel")
            }
            .frame(height: bubbleH)
            .offset(y: sc.m(EditLayout.bubbleTop - EditLayout.tabsBottom))
            // 吹き出しの先(取っ手の線を指す。吹き出しの下の縁の線を 1pt 隠す)
            ForEach(0..<2, id: \.self) { i in
                let x = i == 0 ? xL : xR
                BubbleTail()
                    .fill(EditLayout.bubbleFill)
                    .overlay(BubbleTail(open: true).stroke(EditLayout.bubbleEdge, lineWidth: 1))
                    .frame(width: tw, height: th + 1.5)
                    .position(x: x, y: bodyBottom - 1.5 + (th + 1.5) / 2)
                    .accessibilityHidden(true)
            }
            // コマの帯(できあがりの動画)。残さない所・外す場面は暗く
            filmstrip(r, d, sc, xL: xL, xR: xR)
                .offset(x: sc.m(EditLayout.stripLeft), y: stripTop)
            handle(.start, r, d, sc, x: xL)
                .offset(y: lineTop)
            handle(.end, r, d, sc, x: xR)
                .offset(y: lineTop)
        }
        .frame(height: sc.m(EditLayout.tabContentHeight) + extra)
        .disabled(r.context == nil)
    }

    private func bubble(_ text: String, _ sc: EditScale, scale: CGFloat) -> some View {
        Text(text)
            .font(.system(size: sc.fixedFont(EditLayout.bubbleFont) * scale, weight: .medium))
            .tracking(sc.fixedFont(EditLayout.bubbleTracking))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, sc.m(EditLayout.bubblePadding))
            .frame(height: sc.m(EditLayout.bubbleHeight) * scale)
            .background(Capsule(style: .continuous).fill(EditLayout.bubbleFill)
                .overlay(Capsule(style: .continuous).strokeBorder(EditLayout.bubbleEdge, lineWidth: 1)))
            .accessibilityHidden(true)
    }

    private func filmstrip(_ r: EditResult, _ d: EditDraft, _ sc: EditScale, xL: CGFloat, xR: CGFloat) -> some View {
        let w = sc.m(EditLayout.stripRight - EditLayout.stripLeft)
        let h = sc.m(EditLayout.stripHeight)
        let n = EditLayout.thumbCount
        let dur = max(r.duration, 0.1)
        let starts = EditTrim.starts(r.plan)
        let x0 = sc.m(EditLayout.stripLeft)
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(0..<n, id: \.self) { i in
                    Color.white.opacity(0.06)
                        .overlay {
                            if let img = thumbs[i] {
                                Image(uiImage: img).resizable().scaledToFill()
                            }
                        }
                        .frame(width: w / CGFloat(n), height: h)
                        .clipped()
                }
            }
            // 外す場面
            ForEach(Array(d.removedScenes).sorted(), id: \.self) { i in
                if r.plan.segments.indices.contains(i) {
                    let a = sc.m(EditLayout.lineLeft + EditLayout.lineSpan * starts[i] / dur) - x0
                    let b = sc.m(EditLayout.lineLeft + EditLayout.lineSpan * (starts[i] + r.plan.segments[i].dur) / dur) - x0
                    Rectangle()
                        .fill(Color.black.opacity(0.62))
                        .overlay(Image(systemName: "scissors").font(.system(size: min(h * 0.32, 16), weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.75)))
                        .frame(width: max(0, min(w, b) - max(0, a)), height: h)
                        .offset(x: max(0, a))
                }
            }
            // 残さない所
            Rectangle().fill(Color.black.opacity(0.55))
                .frame(width: max(0, xL - x0), height: h)
            Rectangle().fill(Color.black.opacity(0.55))
                .frame(width: max(0, x0 + w - xR), height: h)
                .offset(x: xR - x0)
            // 再生の位置(再生中・途中で止めたとき)
            if player.time > d.start + 0.05 && player.time < d.end - 0.05 {
                Rectangle().fill(Color.white)
                    .frame(width: max(2, sc.m(2.5)), height: h + sc.m(10))
                    .offset(x: sc.m(EditLayout.lineLeft + EditLayout.lineSpan * player.time / dur) - x0 - max(1, sc.m(1.25)), y: -sc.m(5))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func handle(_ edge: EditTrim.TrimEdge, _ r: EditResult, _ d: EditDraft, _ sc: EditScale, x: CGFloat) -> some View {
        let isStart = edge == .start
        let bw = sc.m(EditLayout.handleWidth)
        let line = sc.m(EditLayout.lineWidth)
        let hit = max(44, bw + line + sc.m(16))
        let lineH = sc.m(EditLayout.lineHeight)
        let handleH = sc.m(EditLayout.handleHeight)
        let dur = max(r.duration, 0.1)
        let shape = UnevenRoundedRectangle(topLeadingRadius: isStart ? sc.m(EditLayout.handleRadius) : 0,
                                           bottomLeadingRadius: isStart ? sc.m(EditLayout.handleRadius) : 0,
                                           bottomTrailingRadius: isStart ? 0 : sc.m(EditLayout.handleRadius),
                                           topTrailingRadius: isStart ? 0 : sc.m(EditLayout.handleRadius), style: .continuous)
        let value = isStart ? d.start : d.end
        return ZStack(alignment: .topLeading) {
            // 取っ手の柿色の面(開始は線の左、終了は線の右)と、真ん中のつまみ
            shape.fill(EditLayout.handleOrange)
                .overlay {
                    RoundedRectangle(cornerRadius: sc.m(2), style: .continuous)
                        .fill(EditLayout.grip)
                        .frame(width: sc.m(EditLayout.gripWidth), height: sc.m(EditLayout.gripHeight))
                        .offset(x: sc.m(isStart ? EditLayout.gripDX : -EditLayout.gripDX), y: sc.m(EditLayout.gripDY))
                }
                .frame(width: bw, height: handleH)
                .offset(x: isStart ? -line / 2 - bw : line / 2, y: sc.m(EditLayout.handleTop - EditLayout.lineTop))
            Rectangle()
                .fill(EditLayout.line)
                .frame(width: line, height: lineH)
                .offset(x: -line / 2)
        }
        .frame(width: 0, height: lineH, alignment: .topLeading)
        .offset(x: x)
        .overlay(alignment: .topLeading) {
            // 押す所(44pt 以上。見た目の取っ手より広い)
            Color.clear
                .frame(width: hit, height: max(44, lineH))
                .contentShape(Rectangle())
                .offset(x: isStart ? x + line / 2 + sc.m(6) - hit : x - line / 2 - sc.m(6))
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { g in
                        guard var nd = draft else { return }
                        if dragOrigin == nil {
                            dragOrigin = value
                            player.pause()
                        }
                        let t = (dragOrigin ?? value) + Double(g.translation.width / max(1, sc.m(EditLayout.lineSpan))) * dur
                        let c = EditTrim.clamp(start: isStart ? t : nd.start, end: isStart ? nd.end : t, duration: r.duration, moving: edge)
                        nd.start = c.start
                        nd.end = c.end
                        if nd != draft { draft = nd }
                        player.seek(isStart ? c.start : max(c.start, c.end - 0.05))
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                        if let nd = draft { player.seek(nd.start) }
                    })
                .accessibilityElement()
                .accessibilityLabel(isStart ? "開始の位置" : "終了の位置")
                .accessibilityValue(EditTrim.bubbleTime(value))
                .accessibilityHint("上下にスワイプすると、0.5秒ずつ動きます")
                .accessibilityAdjustableAction { dir in
                    guard var nd = draft else { return }
                    let delta = dir == .increment ? 0.5 : (dir == .decrement ? -0.5 : 0)
                    let c = EditTrim.clamp(start: isStart ? nd.start + delta : nd.start, end: isStart ? nd.end : nd.end + delta,
                                           duration: r.duration, moving: edge)
                    nd.start = c.start
                    nd.end = c.end
                    draft = nd
                }
                .accessibilityIdentifier(isStart ? "trimStart" : "trimEnd")
        }
    }

    // MARK: 字幕

    private func subtitlesTab(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        VStack(alignment: .leading, spacing: sc.m(14)) {
            if r.canEditSubtitles, let edits = d.subtitleEdits {
                let changedCount = edits.editedCount + edits.removedCount
                optionRow(sc, id: "editSubtitles", title: "字幕を直す",
                          subtitle: "\(edits.items.count)件・字幕の文字を直す・消す", icon: { side in
                              Image(systemName: "captions.bubble").font(.system(size: side * 0.42, weight: .semibold))
                          }) {
                    sheet = .subtitles
                }
                if changedCount > 0 {
                    note(sc, "直した字幕 \(edits.editedCount)件・消した字幕 \(edits.removedCount)件。「編集を完了する」で動画に入れます")
                }
            } else {
                note(sc, "この動画には字幕がありません（会話の入った動画で「字幕」を入れて作ると、ここで直せます）")
            }
        }
        .padding(.top, sc.m(24))
        .padding(.horizontal, sc.m(EditLayout.bgmLeft))
    }

    // MARK: 音楽

    private func musicTab(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        let aiMood = MusicMood.label(r.context?.plan.mood ?? "bright")
        return VStack(alignment: .leading, spacing: sc.m(14)) {
            HStack(spacing: sc.m(14)) {
                musicChip(.auto, "おまかせ", d, sc, id: "musicAuto")
                musicChip(.off, "なし", d, sc, id: "musicOff")
            }
            HStack(spacing: sc.m(14)) {
                ForEach(MusicMood.allCases) { m in
                    musicChip(.mood(m.rawValue), m.label, d, sc, id: "music-\(m.rawValue)")
                }
            }
            note(sc, "アプリが動画の長さに合わせて作る音楽です。おまかせは、AIが動画に合わせて選んだ雰囲気（今は「\(aiMood)」）。会話の間は音楽を小さくします")
        }
        .padding(.top, sc.m(24))
        .padding(.horizontal, sc.m(EditLayout.bgmLeft))
        .disabled(r.context == nil)
    }

    private func musicChip(_ m: EditDraft.Music, _ title: String, _ d: EditDraft, _ sc: EditScale, id: String) -> some View {
        let selected = d.music == m
        return Button {
            draft?.music = m
        } label: {
            Text(title)
                .font(.system(size: sc.font(13.5), weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, sc.m(14))
                .frame(maxWidth: .infinity, minHeight: max(44, sc.m(70)))
                .background(OwnerSelectableFill(selected: selected, radius: max(22, sc.m(35))))
                .contentShape(Capsule())
        }
        .buttonStyle(PressDimStyle(pressed: 0.85))
        .accessibilityLabel(m == .off ? "音楽なし（元の音だけ）" : (m == .auto ? "おまかせ" : "音楽 \(title)"))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(id)
    }

    // MARK: その他

    private func otherTab(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        VStack(alignment: .leading, spacing: sc.m(14)) {
            let removed = d.removedScenes.count
            optionRow(sc, id: "scenesButton", title: "AIが選んだ場面",
                      subtitle: removed > 0 ? "\(r.plan.segments.count)場面・\(removed)場面を外します"
                                            : "\(r.plan.segments.count)場面・いらない場面を外せます（カット）",
                      icon: { side in Image(systemName: "film.stack").font(.system(size: side * 0.4, weight: .semibold)) }) {
                sheet = .scenes
            }
            if EditTrim.titleAvailable(r) {
                Toggle(isOn: Binding(get: { draft?.title ?? false }, set: { draft?.title = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("撮影日のタイトル")
                            .font(.system(size: sc.font(14.3), weight: .bold))
                            .foregroundStyle(OwnerArt.text)
                        Text("最初に撮った日を出します")
                            .font(.system(size: sc.font(11.5)))
                            .foregroundStyle(EditLayout.subText)
                    }
                }
                .tint(OwnerArt.orange)
                .padding(.horizontal, sc.m(30))
                .frame(minHeight: max(56, sc.m(96)))
                .background(GlassFill(radius: sc.m(EditLayout.bgmRadius), top: EditLayout.rowTop, bottom: EditLayout.rowBottom,
                                      edge: .white.opacity(0.06)))
                .accessibilityIdentifier("editTitleToggle")
            }
            VStack(alignment: .leading, spacing: sc.m(10)) {
                Text("画質")
                    .font(.system(size: sc.font(14.3), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
                Picker("画質", selection: Binding(get: { draft?.quality ?? .standard }, set: { draft?.quality = $0 })) {
                    ForEach(RenderQuality.allCases) { q in Text(q.label).tag(q) }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
                .accessibilityIdentifier("editQuality")
            }
            .padding(.horizontal, sc.m(30))
            .padding(.vertical, sc.m(18))
            .background(GlassFill(radius: sc.m(EditLayout.bgmRadius), top: EditLayout.rowTop, bottom: EditLayout.rowBottom,
                                  edge: .white.opacity(0.06)))
        }
        .padding(.top, sc.m(24))
        .padding(.horizontal, sc.m(EditLayout.bgmLeft))
        .disabled(r.context == nil)
    }

    private func note(_ sc: EditScale, _ text: String) -> some View {
        Text(text)
            .font(.system(size: sc.font(11.5)))
            .foregroundStyle(EditLayout.subText)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, sc.m(8))
    }

    /// BGM の行と同じ形の行(印の丸・名前と補足・矢印)
    private func optionRow<Icon: View>(_ sc: EditScale, id: String, title: String, subtitle: String,
                                       @ViewBuilder icon: @escaping (CGFloat) -> Icon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            EditRowLabel(sc: sc, title: title, subtitle: subtitle, icon: icon)
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .accessibilityIdentifier(id)
    }

    // MARK: 再生の行

    private func controls(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        let len = max(0, d.end - d.start)
        let pos = min(max(0, player.time - d.start), len)
        let disc = sc.m(EditLayout.ctrlDisc)
        return ZStack(alignment: .topLeading) {
            Color.clear
            // 進み具合の線(原画の細い線。再生した所は柿色)
            Capsule().fill(EditLayout.divider)
                .frame(width: sc.m(EditLayout.dividerRight - EditLayout.dividerLeft), height: max(1, sc.m(1.5)))
                .overlay(alignment: .leading) {
                    Capsule().fill(OwnerArt.orange)
                        .frame(width: len > 0 ? sc.m(EditLayout.dividerRight - EditLayout.dividerLeft) * pos / len : 0)
                }
                .offset(x: sc.m(EditLayout.dividerLeft), y: sc.m(EditLayout.dividerY - EditLayout.controlsTop))
                .accessibilityHidden(true)
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: sc.m(EditLayout.ctrlGlyph), weight: .regular))
                    .foregroundStyle(.white)
                    .offset(x: player.playing ? 0 : sc.m(EditLayout.ctrlGlyphDX), y: sc.m(EditLayout.ctrlGlyphDY))
                    .frame(width: disc, height: disc)
                    .background(Circle().fill(EditLayout.ctrlFill)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.05), lineWidth: 1)))
                    .frame(width: max(44, disc), height: max(44, disc))
                    .contentShape(Circle())
            }
            .buttonStyle(PressDimStyle())
            .position(x: sc.m(EditLayout.ctrlDiscX), y: sc.m(EditLayout.ctrlCenterY - EditLayout.controlsTop))
            .accessibilityLabel(player.playing ? "一時停止" : "再生")
            .accessibilityHint("残す所を再生します")
            .accessibilityIdentifier("editPlay")
            (Text(EditTrim.clockTime(pos)).foregroundStyle(Color.white)
             + Text(" / " + EditTrim.clockTime(len)).foregroundStyle(EditLayout.timeGray))
                .font(.system(size: sc.font(EditLayout.timeFont), weight: .medium))
                .tracking(sc.font(EditLayout.timeTracking))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: sc.m(320))
                .position(x: sc.m(EditLayout.timeX), y: sc.m(EditLayout.timeCenterY - EditLayout.controlsTop))
                .accessibilityLabel("再生の位置 \(EditTrim.clockTime(pos))、長さ \(EditTrim.clockTime(len))")
                .accessibilityIdentifier("editTime")
            Button {
                player.pause()
                fullScreen = true
            } label: {
                CornersIcon(lineWidth: sc.m(EditLayout.fullLine))
                    .foregroundStyle(.white)
                    .frame(width: sc.m(EditLayout.fullSize), height: sc.m(EditLayout.fullSize))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle())
            .position(x: sc.m(EditLayout.fullX), y: sc.m(EditLayout.fullCenterY - EditLayout.controlsTop))
            .accessibilityLabel("全画面で見る")
            .accessibilityIdentifier("editFullscreen")
        }
        .frame(height: max(sc.m(EditLayout.controlsBottom - EditLayout.controlsTop), sc.font(EditLayout.timeFont) * 1.6 + sc.m(40)))
    }

    // MARK: BGM の行

    private func bgmRow(_ r: EditResult, _ d: EditDraft, _ sc: EditScale) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { tab = .music }
        } label: {
            EditRowLabel(sc: sc, title: "BGMを選ぶ", subtitle: "音楽の雰囲気を選べます") { side in
                BeamedNotes(lineWidth: sc.m(3.2))
                    .frame(width: side * 31 / 57, height: side * 36 / 57)
                    .offset(x: sc.m(-1), y: sc.m(0.5))
            }
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .disabled(r.context == nil)
        .accessibilityLabel("BGMを選ぶ")
        .accessibilityValue(musicName(d.music, r))
        .accessibilityHint("音楽の雰囲気を選べます")
        .accessibilityIdentifier("bgmRow")
        .padding(.leading, sc.m(EditLayout.bgmLeft))
        .padding(.trailing, sc.m(EditLayout.mockWidth - EditLayout.bgmRight))
    }

    private func musicName(_ m: EditDraft.Music, _ r: EditResult) -> String {
        switch m {
        case .auto: return "今は おまかせ"
        case .off: return "今は 音楽なし"
        case .mood(let id): return "今は \(MusicMood.label(id))"
        }
    }

    // MARK: 編集を完了する

    private func finishBar(_ r: EditResult, _ d: EditDraft, _ sc: EditScale, bottomInset: CGFloat) -> some View {
        let tooShort = !EditTrim.canFinish(r, d)
        return VStack(spacing: 0) {
            if tooShort {
                // 原画に無い。残す所のほとんどが外す場面で、1 秒より短い(押せない理由を出す。前は黙って押せなかった)
                Text(EditTrim.tooShortMessage)
                    .font(.system(size: sc.font(12), weight: .semibold))
                    .foregroundStyle(OwnerArt.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, sc.m(30))
                    .padding(.top, sc.m(10))
                    .accessibilityIdentifier("editTooShort")
            }
            finishButton(sc, tooShort: tooShort, bottomInset: bottomInset)
        }
    }

    private func finishButton(_ sc: EditScale, tooShort: Bool, bottomInset: CGFloat) -> some View {
        Button(action: finish) {
            Text("編集を完了する")
                .font(.system(size: sc.font(EditLayout.doneFont), weight: .bold))
                .tracking(sc.font(EditLayout.doneTracking))
                .multilineTextAlignment(.center)
                .padding(.horizontal, sc.m(20))
                .offset(x: sc.m(EditLayout.doneTextDX), y: sc.m(EditLayout.doneTextDY))
        }
        .buttonStyle(EditDoneButtonStyle(height: sc.m(EditLayout.doneHeight)))
        .disabled(model.isBusy || tooShort)
        .accessibilityHint(tooShort ? EditTrim.tooShortMessage : (changed ? "直した内容で動画を作り直します" : "できあがりに戻ります"))
        .accessibilityIdentifier("finishEdit")
        .padding(.leading, sc.m(EditLayout.doneLeft))
        .padding(.trailing, sc.m(EditLayout.mockWidth - EditLayout.doneRight))
        .padding(.top, sc.m(EditLayout.doneTopGap))
        .padding(.bottom, max(sc.m(EditLayout.doneBottomGap), bottomInset + 8))
    }

    // MARK: シート

    @ViewBuilder
    private func sheetContent(_ s: EditVideoSheet) -> some View {
        if let r = result, let d = draft {
            switch s {
            case .scenes:
                ScenesSheet(result: r, canRemove: r.context != nil, removed: d.removedScenes) { removed in
                    draft?.removedScenes = Set(removed)
                }
            case .subtitles:
                if let edits = d.subtitleEdits, let ctx = r.context {
                    SubtitleEditView(videoURL: r.outputURL, videoSize: r.outputSize, edits: edits,
                                     layout: ctx.subtitleLayout) { newEdits in
                        draft?.subtitleEdits = newEdits
                    }
                }
            }
        }
    }
}

/// 「動画を編集する」のシート
enum EditVideoSheet: String, Identifiable {
    case scenes, subtitles
    var id: String { rawValue }
}

/// タブ(原画: カット・字幕・音楽・その他)
enum EditTab: String, CaseIterable, Identifiable {
    case cut, subtitles, music, other
    var id: String { rawValue }
    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    var title: String {
        switch self {
        case .cut: return "カット"
        case .subtitles: return "字幕"
        case .music: return "音楽"
        case .other: return "その他"
        }
    }

    /// 識別子(音楽のタブは前の「音楽」の道具と同じ musicButton)
    var identifier: String {
        switch self {
        case .cut: return "editTab-cut"
        case .subtitles: return "editTab-subtitles"
        case .music: return "musicButton"
        case .other: return "editTab-other"
        }
    }

    @MainActor @ViewBuilder
    func icon(_ sc: EditScale, selected: Bool) -> some View {
        switch self {
        case .cut:
            ScissorsIcon(lineWidth: sc.m(2.7))
                .frame(width: sc.m(34), height: sc.m(31))
        case .subtitles:
            Text("T")
                .font(.system(size: sc.m(EditLayout.tGlyph), weight: .regular, design: .serif))
                .offset(y: sc.m(1))
        case .music:
            BeamedNotes(lineWidth: sc.m(2.7))
                .frame(width: sc.m(28), height: sc.m(33))
        case .other:
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: sc.m(EditLayout.slidersGlyph), weight: .regular))
        }
    }
}

/// 「動画を編集する」の寸法(オーナーの原画の画素。644 幅。6.9 インチでは 1pt = 1.464 画素)と色
enum EditLayout {
    static let mockWidth: CGFloat = 644
    static let mockHeight: CGFloat = 1199
    /// 地の色(原画の無地の所 #090909)
    static let bg = Color(red: 9 / 255, green: 9 / 255, blue: 9 / 255)
    // 上の帯(‹ 中心 50.5・名前 325.5・リセット 510〜621、縦の真ん中 113)
    static let headerBottom: CGFloat = 150
    static let headerCenterY: CGFloat = 113
    static let backX: CGFloat = 52.5
    static let backFont: CGFloat = 22.5
    static let titleX: CGFloat = 327.5
    static let titleFont: CGFloat = 18.2
    static let titleTracking: CGFloat = 0.3
    static let resetLeft: CGFloat = 510
    static let resetRight: CGFloat = 621
    static let resetHeight: CGFloat = 46
    static let resetFont: CGFloat = 13.2
    static let resetTracking: CGFloat = 1.0
    static let resetTop = Color(red: 0x1E / 255, green: 0x1E / 255, blue: 0x20 / 255)
    static let resetBottom = Color(red: 0x19 / 255, green: 0x19 / 255, blue: 0x1B / 255)
    // 動画のカード(24〜625、158〜477、角 17)
    static let videoTop: CGFloat = 158
    static let videoBottom: CGFloat = 477
    static let videoLeft: CGFloat = 24
    static let videoRight: CGFloat = 625
    static let videoHeight: CGFloat = 319
    static let videoRadius: CGFloat = 17
    /// 再生の丸(直径 100、真ん中は (326, 316.5))・三角
    static let playDiameter: CGFloat = 100
    static let playOpacity: Double = 0.55
    static let playGlyph: CGFloat = 46
    static let playGlyphDX: CGFloat = 1
    static let playGlyphDY: CGFloat = 1
    static let playDX: CGFloat = 1.5
    static let playDY: CGFloat = -1
    /// 長さの札(64×29、右 14・下 15、角 9)
    static let badgeWidth: CGFloat = 64
    static let badgeHeight: CGFloat = 29
    static let badgeRadius: CGFloat = 9
    static let badgeRightInset: CGFloat = 14
    static let badgeBottomInset: CGFloat = 13.5
    static let badgeFont: CGFloat = 14
    static let badgeOpacity: Double = 0.55
    // タブ(24〜625、503〜612、角 20)。選んだタブの面(上の角 12)・下の線(5 画素)
    static let tabsTop: CGFloat = 503
    static let tabsBottom: CGFloat = 612
    static let tabsLeft: CGFloat = 24
    static let tabsRight: CGFloat = 625
    static let tabsHeight: CGFloat = 109
    static let tabsRadius: CGFloat = 20
    static let tabsFill = Color(red: 0x19 / 255, green: 0x18 / 255, blue: 0x1C / 255)
    static let tabCenters: [CGFloat] = [107, 256.5, 404, 551.5]
    static let cellWidth: CGFloat = 148
    static let cellTopInset: CGFloat = 11
    static let cellBottomInset: CGFloat = 2
    static let cellRadius: CGFloat = 12
    static let cellTop = Color(red: 54 / 255, green: 39 / 255, blue: 23 / 255)
    static let cellBottom = Color(red: 79 / 255, green: 49 / 255, blue: 23 / 255)
    static let underline = Color(red: 226 / 255, green: 134 / 255, blue: 60 / 255)
    static let underlineHeight: CGFloat = 5
    static let underlineInset: CGFloat = 2
    static let underlineBottom: CGFloat = 1
    static let iconOrange = Color(red: 238 / 255, green: 138 / 255, blue: 66 / 255)
    static let iconCenterY: CGFloat = 544.5
    static let iconBox: CGFloat = 36
    static let labelGap: CGFloat = 8
    static let tabLabelFont: CGFloat = 14.1
    static let tabLabelTracking: CGFloat = 0.3
    static let tGlyph: CGFloat = 43
    static let slidersGlyph: CGFloat = 36
    // カットのタブ(612〜815)
    static let tabContentHeight: CGFloat = 815 - 612
    /// 吹き出し(上 637、高さ 42、文字の左右 18、先は取っ手の線から 28.5 の所が吹き出しの端)
    static let bubbleTop: CGFloat = 637
    static let bubbleHeight: CGFloat = 42
    static let bubblePadding: CGFloat = 18
    static let bubbleTailInset: CGFloat = 28.5
    static let bubbleFont: CGFloat = 12.9
    static let bubbleTracking: CGFloat = 0.2
    static let bubbleFill = Color(red: 0x1B / 255, green: 0x1B / 255, blue: 0x1D / 255)
    static let bubbleEdge = Color.white.opacity(0.14)
    static let tailWidth: CGFloat = 15
    static let tailHeight: CGFloat = 11
    /// 取っ手の線(開始 74.5・終了 574.5 = 動画の 0 秒・最後。幅 3、699〜805)と柿色の面(幅 24、701〜802、外の角 12)
    static let lineLeft: CGFloat = 74.5
    static let lineSpan: CGFloat = 500
    static let lineTop: CGFloat = 699
    static let lineHeight: CGFloat = 106
    static let lineWidth: CGFloat = 3
    static let line = Color(red: 244 / 255, green: 201 / 255, blue: 115 / 255)
    static let handleTop: CGFloat = 701
    static let handleHeight: CGFloat = 101
    static let handleWidth: CGFloat = 24
    static let handleRadius: CGFloat = 12
    static let handleOrange = Color(red: 233 / 255, green: 123 / 255, blue: 49 / 255)
    static let grip = Color(red: 252 / 255, green: 192 / 255, blue: 118 / 255)
    static let gripWidth: CGFloat = 4
    static let gripHeight: CGFloat = 23
    static let gripDX: CGFloat = 0.5
    static let gripDY: CGFloat = 1.5
    /// コマの帯(76〜573、709〜795)
    static let stripLeft: CGFloat = 76
    static let stripRight: CGFloat = 573
    static let stripTop: CGFloat = 709
    static let stripHeight: CGFloat = 86
    static let thumbCount = 5
    // 再生の行(815〜905): 細い線(128〜600、822)・再生の丸(中心 79.5, 858.5、直径 71)・時刻(中心 324.5, 860.5)・全画面(中心 589.5, 859.5)
    static let controlsTop: CGFloat = 815
    static let controlsBottom: CGFloat = 905
    static let dividerY: CGFloat = 821
    static let dividerLeft: CGFloat = 128
    static let dividerRight: CGFloat = 600
    static let divider = Color(red: 0x18 / 255, green: 0x18 / 255, blue: 0x18 / 255)
    static let ctrlDiscX: CGFloat = 79.5
    static let ctrlCenterY: CGFloat = 858.5
    static let ctrlDisc: CGFloat = 71
    static let ctrlGlyph: CGFloat = 32
    static let ctrlGlyphDX: CGFloat = 0.5
    static let ctrlGlyphDY: CGFloat = 1
    static let ctrlFill = Color(red: 0x1B / 255, green: 0x1B / 255, blue: 0x1D / 255)
    static let timeX: CGFloat = 324.5
    static let timeCenterY: CGFloat = 860.5
    static let timeFont: CGFloat = 13.7
    static let timeTracking: CGFloat = 0.2
    static let timeGray = Color.white.opacity(0.78)
    static let fullX: CGFloat = 589.5
    static let fullCenterY: CGFloat = 859.5
    static let fullSize: CGFloat = 29
    static let fullLine: CGFloat = 3
    // BGM の行(33〜616、911〜1018、角 25)。丸(中心 87.5, 966、直径 57)・名前(左 144、中心 952)・補足(中心 980)・矢印(右 28)
    static let bgmTop: CGFloat = 911
    static let bgmLeft: CGFloat = 33
    static let bgmRight: CGFloat = 616
    static let bgmHeight: CGFloat = 107
    static let bgmRadius: CGFloat = 25
    static let rowTop = Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1C / 255)
    static let rowBottom = Color(red: 0x19 / 255, green: 0x18 / 255, blue: 0x1D / 255)
    static let discLeft: CGFloat = 59 - 33
    static let disc: CGFloat = 57
    static let discFill = Color(red: 1, green: 0x84 / 255, blue: 0x2E / 255).opacity(0.13)
    static let discOrange = Color(red: 214 / 255, green: 128 / 255, blue: 62 / 255)
    static let rowTextLeft: CGFloat = 141.5 - 33
    static let rowTitleFont: CGFloat = 14.9
    static let rowSubFont: CGFloat = 12.4
    static let rowLineGap: CGFloat = 4.5
    static let rowTextDY: CGFloat = 1
    static let subText = Color.white.opacity(0.76)
    static let chevronFont: CGFloat = 18
    static let chevronRight: CGFloat = 26.5
    // 編集を完了する(34〜616、1058〜1135。画面の下から 64)
    static let doneLeft: CGFloat = 34
    static let doneRight: CGFloat = 616
    static let doneHeight: CGFloat = 77
    static let doneTopGap: CGFloat = 18
    static let doneBottomGap: CGFloat = 64
    static let doneFont: CGFloat = 17
    static let doneTracking: CGFloat = 0.6
    static let doneTextDX: CGFloat = 0.5
    static let doneTextDY: CGFloat = 1.5
    static let doneTop = Color(red: 237 / 255, green: 138 / 255, blue: 53 / 255)
    static let doneBottom = Color(red: 235 / 255, green: 118 / 255, blue: 48 / 255)
    /// 下の板(原画の 1022〜1199 の行。画面の下に付ける)
    static let bottomPlateTop: CGFloat = 1022
}

/// 原画の画素 → pt(k = 欄の幅 / 644)と、文字の大きさ(6.9 インチの標準の文字で design pt。z = 欄の幅 / 440)
struct EditScale {
    let k: CGFloat
    /// 文字の大きさの設定の倍率(標準 = 1)
    let type: CGFloat
    var z: CGFloat { k * EditLayout.mockWidth / 440 }
    func m(_ px: CGFloat) -> CGFloat { px * k }
    func font(_ design: CGFloat) -> CGFloat { design * z * type }
    /// 文字の大きさの設定で変えない大きさ
    func fixedFont(_ design: CGFloat) -> CGFloat { design * z }
}

/// 背景: 地の色 + 上の帯の板(左上のフィルム)+ 下の板(左下の光・右下のフィルム。画面の下に付ける)
struct EditBackdrop: View {
    let k: CGFloat
    let column: CGFloat
    var lift: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let narrow = column < geo.size.width - 1
            let fade: CGFloat = narrow ? 120 : 0
            let top = CGSize(width: EditLayout.mockWidth, height: EditLayout.headerBottom)
            let bottom = CGSize(width: EditLayout.mockWidth, height: EditLayout.mockHeight - EditLayout.bottomPlateTop)
            ZStack {
                EditLayout.bg
                PlatePiece(name: "OwnerEditTopPlate", plateSize: top, rect: CGRect(origin: .zero, size: top), k: k,
                           fadeLeading: fade, fadeTrailing: fade)
                    .frame(width: column)
                    .offset(y: -lift)
                    .frame(maxHeight: .infinity, alignment: .top)
                PlatePiece(name: "OwnerEditBottomPlate", plateSize: bottom, rect: CGRect(origin: .zero, size: bottom), k: k,
                           fadeLeading: fade, fadeTrailing: fade)
                    .frame(width: column)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// BGM の行・字幕・場面の行: 暗いガラスの面(角 25)、左に柿色の印の丸、名前と補足、右に矢印
struct EditRowLabel<Icon: View>: View {
    let sc: EditScale
    let title: String
    let subtitle: String
    @ViewBuilder let icon: (CGFloat) -> Icon
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let d = sc.m(EditLayout.disc)
        HStack(spacing: 0) {
            if !typeSize.isAccessibilitySize {
                icon(d)
                    .foregroundStyle(EditLayout.discOrange)
                    .frame(width: d, height: d)
                    .background(Circle().fill(EditLayout.discFill))
                    .padding(.leading, sc.m(EditLayout.discLeft))
                    .padding(.trailing, sc.m(EditLayout.rowTextLeft - EditLayout.discLeft - EditLayout.disc))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: sc.m(EditLayout.rowLineGap)) {
                Text(ResultRow<EmptyView>.tightLatin(title, kern: -sc.font(3)))
                    .font(.system(size: sc.font(EditLayout.rowTitleFont), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
                Text(subtitle)
                    .font(.system(size: sc.font(EditLayout.rowSubFont)))
                    .foregroundStyle(EditLayout.subText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .padding(.leading, typeSize.isAccessibilitySize ? 20 : 0)
            .padding(.vertical, sc.m(12))
            .offset(y: typeSize.isAccessibilitySize ? 0 : sc.m(EditLayout.rowTextDY))
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: sc.font(EditLayout.chevronFont), weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.trailing, sc.m(EditLayout.chevronRight))
                .padding(.leading, 8)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(EditLayout.bgmHeight))
        .background(GlassFill(radius: sc.m(EditLayout.bgmRadius), top: EditLayout.rowTop, bottom: EditLayout.rowBottom,
                              edge: .white.opacity(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: sc.m(EditLayout.bgmRadius), style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 「編集を完了する」: 原画の柿色(できあがりの主ボタンより落ち着いた #ED8A35 → #EB7630)のカプセル。光は下の板にある。
/// 「コントラストを上げる」では白い文字が 4.5:1 以上の濃い柿色に(ほかの主ボタンと同じ)
struct EditDoneButtonStyle: ButtonStyle {
    let height: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        EditDoneButton(configuration: configuration, height: height)
    }
}

private struct EditDoneButton: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = Capsule(style: .continuous)
        let high = contrast == .increased
        configuration.label
            .foregroundStyle(isEnabled ? Color.white : Color.white.opacity(0.62))
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                if isEnabled {
                    shape.fill(LinearGradient(colors: high ? [OwnerArt.buttonTopHigh, OwnerArt.buttonBottomHigh]
                                                           : [EditLayout.doneTop, EditLayout.doneBottom],
                                              startPoint: .top, endPoint: .bottom))
                } else {
                    shape.fill(Color.white.opacity(0.12))
                }
            }
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// 2 つの吹き出しを、先(left・right の x)に合わせて置く。開始は先から inset だけ左が端、終了は先から inset だけ右が端。
/// 重なるときは 2 つの先の真ん中で離し、画面の端(edge)からはみ出さない
struct BubblePair: Layout {
    let left: CGFloat
    let right: CGFloat
    let inset: CGFloat
    let gap: CGFloat
    let edge: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let h = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: proposal.width ?? 0, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let a = subviews[0].sizeThatFits(.unspecified), b = subviews[1].sizeThatFits(.unspecified)
        // left・right は欄の左からの x(この並びの左 = 欄の左)
        let lo = edge, hi = bounds.width - edge
        var lx = left - inset
        var rx = right + inset - b.width
        if lx + a.width + gap > rx {
            let mid = (left + right) / 2
            lx = mid - gap / 2 - a.width
            rx = mid + gap / 2
        }
        if lx < lo {
            let d = lo - lx
            lx += d
            rx = max(rx, lx + a.width + gap)
        }
        if rx + b.width > hi {
            let d = rx + b.width - hi
            rx -= d
            lx = min(lx, rx - gap - a.width)
        }
        subviews[0].place(at: CGPoint(x: bounds.minX + lx, y: bounds.minY), anchor: .topLeading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.minX + rx, y: bounds.minY), anchor: .topLeading, proposal: .unspecified)
    }
}

/// 吹き出しの先(下向きの三角)。open = 上の辺を描かない(縁の線だけ)
struct BubbleTail: Shape {
    var open = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        if open {
            p.move(to: CGPoint(x: r.minX, y: r.minY + 1))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + 1))
        } else {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.closeSubpath()
        }
        return p
    }
}

/// はさみ(原画のカットのタブ: 下に 2 つの輪、刃は上で交わる)。枠いっぱいに線で描く
struct ScissorsIcon: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let r = w * 0.17
            let lc = CGPoint(x: w * 0.2, y: h - r - lineWidth / 2)
            let rc = CGPoint(x: w * 0.8, y: h - r - lineWidth / 2)
            let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            ctx.stroke(Path(ellipseIn: CGRect(x: lc.x - r, y: lc.y - r, width: 2 * r, height: 2 * r)), with: .foreground, style: style)
            ctx.stroke(Path(ellipseIn: CGRect(x: rc.x - r, y: rc.y - r, width: 2 * r, height: 2 * r)), with: .foreground, style: style)
            var a = Path()
            a.move(to: CGPoint(x: lc.x + r * 0.55, y: lc.y - r * 0.85))
            a.addLine(to: CGPoint(x: w * 0.84, y: lineWidth / 2))
            var b = Path()
            b.move(to: CGPoint(x: rc.x - r * 0.55, y: rc.y - r * 0.85))
            b.addLine(to: CGPoint(x: w * 0.16, y: lineWidth / 2))
            ctx.stroke(a, with: .foreground, style: style)
            ctx.stroke(b, with: .foreground, style: style)
        }
    }
}

/// 2 つの八分音符(♫。原画の音楽のタブ・BGM の行)。玉は輪、棒と旗の線
struct BeamedNotes: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            let rx = w * 0.19, ry = h * 0.13
            let l = CGPoint(x: w * 0.23, y: h * 0.83), r = CGPoint(x: w * 0.77, y: h * 0.73)
            ctx.stroke(Path(ellipseIn: CGRect(x: l.x - rx, y: l.y - ry, width: 2 * rx, height: 2 * ry)), with: .foreground, style: style)
            ctx.stroke(Path(ellipseIn: CGRect(x: r.x - rx, y: r.y - ry, width: 2 * rx, height: 2 * ry)), with: .foreground, style: style)
            var p = Path()
            p.move(to: CGPoint(x: l.x + rx, y: l.y))
            p.addLine(to: CGPoint(x: l.x + rx, y: h * 0.2))
            p.addLine(to: CGPoint(x: r.x + rx, y: lineWidth / 2 + h * 0.02))
            p.addLine(to: CGPoint(x: r.x + rx, y: r.y))
            ctx.stroke(p, with: .foreground, style: style)
            var q = Path()
            q.move(to: CGPoint(x: l.x + rx, y: h * 0.36))
            q.addLine(to: CGPoint(x: r.x + rx, y: h * 0.18))
            ctx.stroke(q, with: .foreground, style: style)
        }
    }
}

/// 全画面の印(四隅のかぎ)
struct CornersIcon: View {
    let lineWidth: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, a = w * 0.3, o = lineWidth / 2
            var p = Path()
            p.move(to: CGPoint(x: o, y: a)); p.addLine(to: CGPoint(x: o, y: o)); p.addLine(to: CGPoint(x: a, y: o))
            p.move(to: CGPoint(x: w - a, y: o)); p.addLine(to: CGPoint(x: w - o, y: o)); p.addLine(to: CGPoint(x: w - o, y: a))
            p.move(to: CGPoint(x: w - o, y: h - a)); p.addLine(to: CGPoint(x: w - o, y: h - o)); p.addLine(to: CGPoint(x: w - a, y: h - o))
            p.move(to: CGPoint(x: a, y: h - o)); p.addLine(to: CGPoint(x: o, y: h - o)); p.addLine(to: CGPoint(x: o, y: h - a))
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt, lineJoin: .miter))
        }
    }
}

/// 切り取りの確かめの再生: 残す所(開始〜終了)だけを再生し、終わりまで来たら開始に戻って止まる
@MainActor
final class TrimPlayer: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var time: Double = 0
    @Published private(set) var playing = false
    private var observer: Any?
    private var url: URL?
    private var start = 0.0
    private var end = 0.0

    func load(_ url: URL, start: Double, end: Double) {
        if url != self.url {
            self.url = url
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
        }
        if observer == nil {
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
                MainActor.assumeIsolated { self?.tick(t.seconds) }
            }
        }
        setRange(start, end)
        seek(start)
    }

    func setRange(_ a: Double, _ b: Double) {
        start = a
        end = b
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: b, preferredTimescale: 600)
        player.currentItem?.reversePlaybackEndTime = CMTime(seconds: a, preferredTimescale: 600)
        if !playing && (time < a - 0.001 || time > b + 0.001) { seek(a) }
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        time = t
        if playing && (t >= end - 0.04 || player.rate == 0) && player.timeControlStatus != .waitingToPlayAtSpecifiedRate {
            if t >= end - 0.25 {
                playing = false
                player.pause()
                seek(start)
            }
        }
    }

    func toggle() { playing ? pause() : play() }

    func play() {
        if time >= end - 0.05 || time < start { seek(start) }
        player.play()
        playing = true
    }

    func pause() {
        player.pause()
        playing = false
    }

    func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        time = t
    }

    /// 全画面から戻ったとき(全画面の操作で止めた・動かした所に合わせる)
    func syncAfterFullScreen() {
        player.pause()
        playing = false
        let t = player.currentTime().seconds
        if t.isFinite { time = min(max(t, start), end) }
    }

    func teardown() {
        player.pause()
        playing = false
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
    }
}

/// 全画面で見る(AVKit の再生の画面。残す所だけを再生する)
struct FullScreenPreview: View {
    let player: AVPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player)
                .ignoresSafeArea()
                .onAppear { player.play() }
            Button {
                player.pause()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.black.opacity(0.55)))
            }
            .buttonStyle(PressDimStyle())
            .padding(16)
            .accessibilityLabel("閉じる")
            .accessibilityIdentifier("closeFullscreen")
        }
        .environment(\.colorScheme, .dark)
    }
}

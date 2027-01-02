import SwiftUI
import VAECore

/// C 処理中(全画面。オーナーの原画 Working-owner-mock.png、2026-12-29): 写真の札 3 枚と光の輪・フィルム(背景の板の絵)、
/// 「1本にまとめています」(「1本」だけ柿色)、今の段階(「動画を見ています (1/3)」)、光る柿色の進み具合、
/// 「アプリを閉じると止まります」のカプセル、「✕ 中止」。最初の作成と、できあがりの書き出し直しで共通。
/// 自分の動画のときは、札に自分の動画のコマを重ねる(前 = 今見ている動画、左 = その前、右 = その次)
struct WorkingView: View {
    @ObservedObject var model: EditorModel
    @State private var confirmCancel = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var typeUnit: CGFloat = 100

    /// 見出しから進み具合まで・カプセルから下の端までの高さ(原画の画素 = pt / k。縦の短い iPhone で絵を出せるかを決めるために測る)
    @State private var upperPx: CGFloat = 0
    @State private var lowerPx: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let fit = Self.fit(width: geo.size.width, height: geo.size.height, ax: typeSize.isAccessibilitySize,
                               upper: upperPx, lower: lowerPx)
            let k = fit.k
            let width = OwnerArt.mockWidth * k
            let sc = OwnerScale(k: k, type: typeUnit / 100)
            ZStack(alignment: .top) {
                PlateBackdrop(plate: .working, k: k, column: width)
                if fit.showArt {
                    Group {
                        PlateTop(plate: .working, k: k, narrow: width < geo.size.width - 1)
                        if !model.stagedSamples {
                            WorkingHeroCards(model: model, k: k)
                                .frame(width: width, height: sc.m(OwnerPlate.working.split), alignment: .topLeading)
                        }
                    }
                    .offset(y: -fit.shift)
                }
                content(sc, showArt: fit.showArt, shift: fit.shift)
                    .frame(width: width, height: geo.size.height)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .background(OwnerArt.ink.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        // 状態の表示(時計など)も白く。fullScreenCover の中だけに効く
        .preferredColorScheme(.dark)
        .confirmationDialog("作るのを中止しますか？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("中止する", role: .destructive) { model.cancel() }
            Button("続ける", role: .cancel) {}
        }
    }

    /// 倍率と絵の出し方。縦に原画の高さがほぼ入り、とても大きな文字でないときは前と同じ(絵を出す。k は幅と高さの小さい方)。
    /// 縦の短い iPhone(SE の 375×667): 幅の倍率のまま、進み具合とカプセルの間の空きを詰めて絵を出す。それでも入らなければ、
    /// 絵(写真の札と光の輪)を上へずらす(shift、pt。上の光とフィルムが画面の上に隠れる。札が状態の表示にかかるほどなら絵は出さない)
    nonisolated static func fit(width: CGFloat, height: CGFloat, ax: Bool, upper: CGFloat, lower: CGFloat)
        -> (k: CGFloat, showArt: Bool, shift: CGFloat) {
        let col = OwnerArt.columnWidth(width)
        let k = max(0.40, min(col / OwnerArt.mockWidth, height / OwnerArt.screenHeight))
        if ax { return (k, false, 0) }
        if height >= OwnerArt.screenHeight * k * 0.95 { return (k, true, 0) }
        // iPhone の縦だけ(iPad・横向きは前のまま)。まだ測っていなければ前のまま
        guard col <= 440, upper > 0, lower > 0 else { return (k, false, 0) }
        let kw = col / OwnerArt.mockWidth
        let room = height / kw - upper - lower - WorkingLayout.minGap      // 見出しの上に使える高さ(原画の画素)
        let shift = max(0, WorkingLayout.titleTop - room)
        guard shift <= WorkingLayout.maxArtShift else { return (k, false, 0) }
        return (kw, true, (shift * kw).rounded(.up))
    }

    private func content(_ sc: OwnerScale, showArt: Bool, shift: CGFloat) -> some View {
        VStack(spacing: 0) {
            if showArt {
                Color.clear.frame(height: sc.m(WorkingLayout.titleTop) - shift)
            } else {
                Spacer(minLength: 24)
            }
            upper(sc)
                .readHeight { upperPx = $0 / sc.k }
            Spacer(minLength: sc.m(WorkingLayout.minGap))
            lower(sc)
                .readHeight { lowerPx = $0 / sc.k }
        }
    }

    /// 見出し・段階の文・進み具合
    private func upper(_ sc: OwnerScale) -> some View {
        VStack(spacing: 0) {
            Text(highlighted(model.workTitle, "1本"))
                .font(.system(size: sc.font(33.3), weight: .heavy))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, sc.m(40))
                .offset(x: sc.m(3))
                .accessibilityLabel(model.workTitle)
                .accessibilityAddTraits(.isHeader)
            Text(Self.displayStatus(model.status))
                .font(.system(size: sc.font(19.5)))
                .foregroundStyle(OwnerArt.textSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, sc.m(40))
                .padding(.top, sc.m(WorkingLayout.statusGap))
                .accessibilityLabel(model.status)
                .accessibilityIdentifier("workStatus")
            ProgressView(value: model.progress)
                .progressViewStyle(OwnerProgressStyle(height: sc.m(17)))
                .padding(.leading, sc.m(84))
                .padding(.trailing, sc.m(85))
                .padding(.top, sc.m(WorkingLayout.barGap))
                .accessibilityLabel("進み具合")
                .accessibilityValue("\(Int(model.progress * 100))パーセント、\(model.status)")
                .accessibilityIdentifier("progress")
        }
    }

    /// 「アプリを閉じると止まります」・「中止」・下の余白
    private func lower(_ sc: OwnerScale) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: sc.m(29)) {
                Image(systemName: "iphone")
                    .font(.system(size: sc.font(16), weight: .medium))
                    .accessibilityHidden(true)
                Text("アプリを閉じると止まります")
                    .font(.system(size: sc.font(14.6)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(OwnerArt.text.opacity(0.9))
            .padding(.horizontal, sc.m(38))
            .frame(minHeight: sc.m(82))
            .background(Capsule(style: .continuous).fill(Color.white.opacity(0.075)))
            .padding(.horizontal, sc.m(30))
            .accessibilityElement(children: .combine)
            Button {
                confirmCancel = true
            } label: {
                HStack(spacing: sc.m(27)) {
                    Image(systemName: "xmark")
                        .font(.system(size: sc.font(15), weight: .bold))
                    Text("中止")
                        .font(.system(size: sc.font(16.5), weight: .bold))
                }
                .foregroundStyle(OwnerArt.text)
                .frame(width: sc.m(308))
                // 押す所は 44pt 以上(原画の 94 画素は 6.9 インチで 48pt。SE・mini では 38〜41pt になるため)
                .frame(minHeight: max(44, sc.m(94)))
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.095)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressDimStyle())
            .padding(.top, sc.m(WorkingLayout.cancelGap))
            .accessibilityLabel("中止")
            .accessibilityIdentifier("cancelEdit")
            .accessibilityHint("作るのを途中でやめます")
            Color.clear.frame(height: sc.m(WorkingLayout.bottom))
        }
    }

    /// 状態の文の「（1/3）」から、今見ている動画の番号(1 から)。無ければ nil
    nonisolated static func currentIndex(status: String) -> Int? {
        guard let open = status.lastIndex(of: "（"), let slash = status[open...].firstIndex(of: "/") else { return nil }
        return Int(status[status.index(after: open)..<slash])
    }

    /// 画面に出す形(原画「動画を見ています (1/3)」: 番号だけ半角のかっこと前の空き)。ほかの文はそのまま
    nonisolated static func displayStatus(_ status: String) -> String {
        guard let open = status.lastIndex(of: "（"), let close = status[open...].firstIndex(of: "）") else { return status }
        let inner = status[status.index(after: open)..<close]
        guard inner.contains("/"), inner.allSatisfy({ $0.isNumber || $0 == "/" }) else { return status }
        return String(status[..<open]) + " (" + inner + ")" + String(status[status.index(after: close)...])
    }
}

/// 処理中の進み具合: 暗い溝に、光る柿色(左が明るい)。原画の高さ 17 画素
struct OwnerProgressStyle: ProgressViewStyle {
    let height: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        let f = min(max(configuration.fractionCompleted ?? 0, 0), 1)
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(red: 0x25 / 255, green: 0x22 / 255, blue: 0x23 / 255))
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 1, green: 0.78, blue: 0.36), Color(red: 1, green: 0.60, blue: 0.10)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, g.size.width * f))
                    .shadow(color: OwnerArt.buttonGlow.opacity(0.8), radius: height * 0.7)
            }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.3), value: f)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// 自分の動画のとき: 板の写真の札 3 枚に、自分の動画のコマを重ねる。今見ている動画を前に、その前・次を左右に。
/// 書き出し直しのときは、できあがりの絵を前に。読み上げには出さない
private struct WorkingHeroCards: View {
    @ObservedObject var model: EditorModel
    let k: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let left = CardQuad(tl: CGPoint(x: 21.5, y: 555.7), tr: CGPoint(x: 231, y: 507.8),
                               br: CGPoint(x: 275.4, y: 669), bl: CGPoint(x: 65.8, y: 717))
    static let right = CardQuad(tl: CGPoint(x: 600, y: 462), tr: CGPoint(x: 838, y: 504.3),
                                br: CGPoint(x: 800, y: 672), bl: CGPoint(x: 562, y: 629.7))
    static let front = CardQuad(tl: CGPoint(x: 188.5, y: 491.3), tr: CGPoint(x: 636.9, y: 445.4),
                                br: CGPoint(x: 665.3, y: 712.1), bl: CGPoint(x: 217.3, y: 756.9))

    /// 今の番号(0 から)の前・次(くり返しでつなぐ)
    nonisolated static func neighbors(current: Int, count: Int) -> (prev: Int, next: Int) {
        guard count > 0 else { return (0, 0) }
        return ((current - 1 + count) % count, (current + 1) % count)
    }

    var body: some View {
        let clips = model.usableClips.filter { $0.thumbnail != nil }
        let n = clips.count
        let cur = n == 0 ? 0 : min(max((WorkingView.currentIndex(status: model.status) ?? 1) - 1, 0), n - 1)
        let nb = Self.neighbors(current: cur, count: n)
        ZStack(alignment: .topLeading) {
            if n > 0 {
                QuadCard(quad: Self.left, k: k, radius: 26, border: 6) { FrameFill(image: clips[nb.prev].thumbnail) }
                QuadCard(quad: Self.right, k: k, radius: 26, border: 6) { FrameFill(image: clips[nb.next].thumbnail) }
            }
            if let front = model.workingPreview ?? (n > 0 ? clips[cur].thumbnail : nil) {
                QuadCard(quad: Self.front, k: k, radius: 34, border: 7) {
                    ZStack {
                        FrameFill(image: front)
                        Circle().fill(Color.black.opacity(0.42))
                            .frame(width: 100, height: 100)
                            .overlay(Image(systemName: "play.fill").font(.system(size: 42, weight: .bold))
                                .foregroundStyle(.white).offset(x: 4))
                    }
                }
                .id(cur)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: cur)
        .accessibilityHidden(true)
    }
}

/// 処理中の縦の間(原画の画素)
enum WorkingLayout {
    /// 見出しの文字の枠の上(文字の上 905 の少し上)
    static let titleTop: CGFloat = 895
    /// 見出しの枠の下 → 段階の文の枠の上
    static let statusGap: CGFloat = 23
    /// 段階の文の枠の下 → 進み具合(1078)
    static let barGap: CGFloat = 38
    /// カプセルの下(1569)→「中止」(1605)
    static let cancelGap: CGFloat = 36
    /// 「中止」の下(1699)→ 画面の下
    static let bottom: CGFloat = 152
    /// 進み具合とカプセルの間の空きの最小(原画では約 390)
    static let minGap: CGFloat = 40
    /// 縦の短い画面で、絵を上へずらしてよい量(写真の札の上 430 が、SE の状態の表示 20pt = 45 画素より下に残る)
    static let maxArtShift: CGFloat = 380
}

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

    var body: some View {
        GeometryReader { geo in
            let col = OwnerArt.columnWidth(geo.size.width)
            let k = max(0.40, min(col / OwnerArt.mockWidth, geo.size.height / OwnerArt.screenHeight))
            let width = OwnerArt.mockWidth * k
            let sc = OwnerScale(k: k, type: typeUnit / 100)
            // 絵(写真の札)を出すのは、縦に原画の高さがほぼ入り、とても大きな文字でないとき
            let showArt = !typeSize.isAccessibilitySize && geo.size.height >= OwnerArt.screenHeight * k * 0.95
            ZStack(alignment: .top) {
                PlateBackdrop(plate: .working, k: k, column: width)
                if showArt {
                    PlateTop(plate: .working, k: k, narrow: width < geo.size.width - 1)
                    if !model.stagedSamples {
                        WorkingHeroCards(model: model, k: k)
                            .frame(width: width, height: sc.m(OwnerPlate.working.split), alignment: .topLeading)
                    }
                }
                content(sc, showArt: showArt)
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

    private func content(_ sc: OwnerScale, showArt: Bool) -> some View {
        VStack(spacing: 0) {
            if showArt {
                Color.clear.frame(height: sc.m(WorkingLayout.titleTop))
            } else {
                Spacer(minLength: 24)
            }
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
            Spacer(minLength: sc.m(40))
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
}

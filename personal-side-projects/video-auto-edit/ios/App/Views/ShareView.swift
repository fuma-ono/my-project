import AVFoundation
import SwiftUI
import UIKit
import VAECore

/// 原画の画素 → pt と文字の大きさ(シェアする・AIに再編集を依頼)。k = 欄の幅 / 原画の幅、z = 欄の幅 / 440(6.9 インチで 1)
struct MockScale {
    let k: CGFloat
    /// 文字の大きさの設定の倍率(標準 = 1)
    let type: CGFloat
    let column: CGFloat
    var z: CGFloat { column / 440 }
    func m(_ px: CGFloat) -> CGFloat { px * k }
    /// 文字の pt(6.9 インチの標準の文字の大きさで design pt)
    func font(_ design: CGFloat) -> CGFloat { design * z * type }
    /// 文字の大きさの設定で変えない大きさ(上の帯の印)
    func fixedFont(_ design: CGFloat) -> CGFloat { design * z }
}

/// 原画の板の背景(シェアする・AIに再編集を依頼)。板の高さが画面とほぼ同じなら上からそのまま、
/// 違えば上の部分(0〜split の行)を上に・下の部分(フィルムと光)を画面の下に付ける。広い画面では左右を地の黒へ
struct MockBackdrop: View {
    let name: String
    let plateSize: CGSize
    let split: CGFloat
    let k: CGFloat
    let column: CGFloat
    var lift: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let narrow = column < geo.size.width - 1
            let fade: CGFloat = narrow ? 160 : 0
            ZStack {
                OwnerArt.ink
                if abs(geo.size.height + lift - plateSize.height * k) <= 8 {
                    PlatePiece(name: name, plateSize: plateSize, rect: CGRect(origin: .zero, size: plateSize), k: k,
                               fadeLeading: fade, fadeTrailing: fade)
                        .frame(width: column)
                        .offset(y: -lift)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    PlatePiece(name: name, plateSize: plateSize, rect: CGRect(x: 0, y: 0, width: plateSize.width, height: split),
                               k: k, fadeBottom: 120, fadeLeading: fade, fadeTrailing: fade)
                        .frame(width: column)
                        .offset(y: -lift)
                        .frame(maxHeight: .infinity, alignment: .top)
                    PlatePiece(name: name, plateSize: plateSize,
                               rect: CGRect(x: 0, y: split, width: plateSize.width, height: plateSize.height - split),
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

/// 上の帯(原画の板の 0〜bottom の行をスクロールした中身の上に重ね、‹・名前・ホームの印を置く)
struct MockHeader: View {
    let plate: String
    let plateSize: CGSize
    let sc: MockScale
    let lift: CGFloat
    let narrow: Bool
    let bottom: CGFloat
    let centerY: CGFloat
    let backX: CGFloat
    let titleX: CGFloat
    let homeX: CGFloat?
    let title: String
    let titleFont: CGFloat
    let backFont: CGFloat
    let titleID: String
    let backLabel: String
    let backID: String
    let homeID: String
    var disabled = false
    let onBack: () -> Void
    var onHome: () -> Void = {}

    var body: some View {
        let cy = max(sc.m(centerY) - lift, 42)
        let hf = min(sc.type, 1.3)
        // ‹・ホームの印の押す所(44pt 以上)。状態の表示にかけない(印の位置は原画のまま)
        let side = max(44, sc.column * 0.1)
        let hit = OwnerArt.headerHit(cy: cy, side: side)
        ZStack(alignment: .topLeading) {
            PlatePiece(name: plate, plateSize: plateSize, rect: CGRect(x: 0, y: 0, width: plateSize.width, height: bottom), k: sc.k,
                       fadeBottom: 6, fadeLeading: narrow ? 160 : 0, fadeTrailing: narrow ? 160 : 0)
                .offset(y: -lift)
            LinearGradient(colors: [OwnerArt.ink.opacity(0.9), OwnerArt.ink.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: sc.m(8))
                .offset(y: sc.m(bottom) - lift)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: sc.fixedFont(titleFont) * hf, weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: sc.column * 0.62)
                .position(x: sc.m(titleX), y: cy)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(titleID)
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: sc.fixedFont(backFont), weight: .regular))
                    .foregroundStyle(OwnerArt.text)
                    .offset(y: hit.dy)
                    .frame(width: side, height: side)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle())
            .position(x: sc.m(backX), y: hit.center)
            .disabled(disabled)
            .accessibilityLabel(backLabel)
            .accessibilityIdentifier(backID)
            if let homeX {
                Button(action: onHome) {
                    HouseIcon(lineWidth: sc.fixedFont(1.86))
                        .foregroundStyle(OwnerArt.text)
                        .frame(width: sc.fixedFont(20.2), height: sc.fixedFont(20.7))
                        .offset(y: hit.dy)
                        .frame(width: side, height: side)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressDimStyle())
                .position(x: sc.m(homeX), y: hit.center)
                .disabled(disabled)
                .accessibilityLabel("ホームに戻る")
                .accessibilityHint("作った動画を閉じて、最初の画面に戻ります")
                .accessibilityIdentifier(homeID)
            }
        }
        .frame(height: sc.m(bottom) - lift, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// 動画のカード(できあがりと同じ: 押すと再生・もう一度で止める、真ん中に再生の丸、右下に長さの札)
struct MockVideoCard: View {
    let result: EditResult
    @ObservedObject var player: LoopingPlayer
    let size: CGSize
    let radius: CGFloat
    let playDiameter: CGFloat
    let playGlyph: CGFloat
    let playDY: CGFloat
    var badge: (font: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat, right: CGFloat, bottom: CGFloat)?
    let id: String
    @State private var playing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Button {
            if playing { player.pause() } else { player.player.play() }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { playing.toggle() }
        } label: {
            ZStack {
                Color.black
                PlayerLayerView(player: player.player)
                if !playing {
                    Circle()
                        .fill(Color.black.opacity(0.60))
                        .frame(width: playDiameter, height: playDiameter)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: playGlyph, weight: .regular))
                                .foregroundStyle(.white)
                                .offset(x: playDiameter * 0.029, y: playDiameter * 0.014)
                        }
                        .offset(y: playDY)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                if let b = badge {
                    Text(Format.duration(result.duration))
                        .font(.system(size: b.font, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, b.height * 0.25)
                        .frame(minWidth: b.width, minHeight: b.height)
                        .background(RoundedRectangle(cornerRadius: b.radius, style: .continuous).fill(Color.black.opacity(0.58)))
                        .padding(.trailing, b.right)
                        .padding(.bottom, b.bottom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(PressDimStyle(pressed: 0.92))
        .accessibilityLabel("できあがった動画、\(Format.seconds(result.duration))")
        .accessibilityValue(playing ? "再生中" : "停止中")
        .accessibilityHint(playing ? "ダブルタップで一時停止します" : "ダブルタップで再生します")
        .accessibilityIdentifier(id)
        .onDisappear { player.pause(); playing = false }
        .onChange(of: result.outputURL) { _, _ in playing = false }
    }

    /// カードの大きさ: 横の動画は原画のカード(幅 w・高さ h)、縦の動画(SNS)は高さ h × 1.9 で 9:16
    static func size(aspect a: CGFloat, width w: CGFloat, height h: CGFloat) -> CGSize {
        if a < 1 {
            let ph = min(w / a, h * 1.9)
            return CGSize(width: ph * a, height: ph)
        }
        return CGSize(width: w, height: h)
    }
}

/// シェアするの寸法(オーナーの原画 EditB-owner-mock.jpeg の画素。644 幅。6.9 インチでは 1pt = 1.464 画素)
enum ShareLayout {
    static let mockWidth: CGFloat = 644
    static let mockHeight: CGFloat = 1193
    /// 板の上と下の分かれ目(原画は 6.9 インチより縦が短い。下の部分 = 左下の光と右下のフィルムを画面の下に付ける)
    static let split: CGFloat = 800
    static let headerBottom: CGFloat = 128
    static let headerCenterY: CGFloat = 98
    static let backX: CGFloat = 48
    static let titleX: CGFloat = 322.5
    static let homeX: CGFloat = 593.5
    static let titleFont: CGFloat = 16
    static let backFont: CGFloat = 20.2
    /// 動画のカード(左 21.5・右 620.3・上 134.5・高さ 296.8、角 20)
    static let videoTop: CGFloat = 134.5
    static let videoLeft: CGFloat = 21.5
    static let videoRight: CGFloat = 620.3
    static let videoHeight: CGFloat = 296.8
    static let videoRadius: CGFloat = 20
    /// 再生の丸(直径 92、真ん中はカードの真ん中より 8.6 下)
    static let playDiameter: CGFloat = 92
    static let playGlyph: CGFloat = 42
    static let playDY: CGFloat = 8.6
    /// 長さの札(69.5×39、右 12.8・下 16.8、角 19.5)
    static let badgeWidth: CGFloat = 69.5
    static let badgeHeight: CGFloat = 39
    static let badgeRadius: CGFloat = 19.5
    static let badgeRight: CGFloat = 12.8
    static let badgeBottom: CGFloat = 16.8
    static let badgeFont: CGFloat = 16
    /// チェックと見出し(枠 452〜500、丸の直径 38、丸と文字の間 20)
    static let doneGap: CGFloat = 452 - 431.3
    static let doneSlot: CGFloat = 48
    static let checkDiameter: CGFloat = 38
    static let checkGlyph: CGFloat = 18.6
    static let checkGap: CGFloat = 20
    /// 見出しは太字(heavy ではない。CI の画像と重ねて 1 回目から 1.15 倍に)
    static let doneFont: CGFloat = 19.6
    static let doneDX: CGFloat = 0
    /// 原画のチェックの丸の柿色(ほかの画面より落ち着いた色)
    static let checkOrange = Color(red: 0xEB / 255, green: 0x86 / 255, blue: 0x36 / 255)
    /// 下の文(枠 500〜530)
    static let subSlot: CGFloat = 30
    static let subFont: CGFloat = 13.3
    static let subTracking: CGFloat = 0.68
    /// 写真に保存(27〜617、上 553.5・高さ 77)
    static let saveGap: CGFloat = 553.5 - 530
    static let saveLeft: CGFloat = 27
    static let saveRight: CGFloat = 617
    static let saveHeight: CGFloat = 77
    static let saveFont: CGFloat = 17.2
    static let saveIconW: CGFloat = 30
    static let saveIconH: CGFloat = 32
    static let saveIconGap: CGFloat = 31
    static let saveGlow: CGFloat = 20
    static let saveGlowOpacity: Double = 0.18
    /// 原画の「写真に保存」の面(ほかの画面の主ボタンより落ち着いた柿色。上 #EE8636 → 下 #E6642A)
    static let saveTop = Color(red: 0xEE / 255, green: 0x86 / 255, blue: 0x36 / 255)
    static let saveBottom = Color(red: 0xE6 / 255, green: 0x64 / 255, blue: 0x2A / 255)
    /// 「他の方法でシェア」(枠 658〜694、左 28)
    static let sectionGap: CGFloat = 658 - 630.5
    static let sectionSlot: CGFloat = 36
    static let sectionX: CGFloat = 28
    static let sectionFont: CGFloat = 15.45
    /// 4 つの行(左 27.5・右 617.5、上 700、高さ 82.5、間 11、角 24)
    static let rowsGap: CGFloat = 700 - 694
    static let rowLeft: CGFloat = 27.5
    static let rowRight: CGFloat = 617.5
    static let rowHeight: CGFloat = 82.5
    static let rowGap: CGFloat = 11
    static let rowRadius: CGFloat = 24
    static let rowTop = Color(red: 0x1D / 255, green: 0x1C / 255, blue: 0x21 / 255)
    static let rowBottom = Color(red: 0x1D / 255, green: 0x1D / 255, blue: 0x20 / 255)
    /// 印の真ん中(行の左から)・名前の左(行ごと。原画どおり Instagram・TikTok は 146、YouTube・その他は 150)
    static let logoCenterX: CGFloat = 84 - 27.5
    static let textX: [CGFloat] = [146 - 27.5, 146 - 27.5, 150 - 27.5, 150 - 27.5]
    /// 名前の大きさ(行ごと。英字の名前の行は iOS の英字が原画より広いので小さめ)
    static let rowTitleFonts: [CGFloat] = [13.55, 13.55, 13.65, 14.55]
    static let rowSubFont: CGFloat = 11.6
    static let rowLineGap: CGFloat = 6.5
    /// 行ごとの縦のずれ(原画の画素、下へ。原画は行ごとに印・文字・矢印の高さが少し違う)
    static let rowTextDY: [CGFloat] = [4.4, 4.4, 2.1, 1.2]
    static let rowLogoDY: [CGFloat] = [3.9, 1.7, 1.2, -2.0]
    static let rowChevronDY: [CGFloat] = [2.2, 1.5, 0, -0.5]
    static let chevronFont: CGFloat = 15.3
    /// 矢印の真ん中(行の右から)
    static let chevronRight: CGFloat = 617.5 - 578.5
    static let shareGlyphFont: CGFloat = 22
    /// ホームに戻る(81〜562、上 1095.5・高さ 61.5)
    static let homeGap: CGFloat = 1095.5 - 1063
    static let homeLeft: CGFloat = 81
    static let homeRight: CGFloat = 562
    static let homeHeight: CGFloat = 61.5
    static let homeFont: CGFloat = 14.7
}

/// シェアする(オーナーの原画 EditB-owner-mock.jpeg、2026-12-31「これも再現して」): ‹・「シェアする」・ホームの印、動画のカード、
/// 柿色のチェックと「動画の準備ができました！」・下の文、柿色の「写真に保存」、「他の方法でシェア」と Instagram・TikTok・YouTube・
/// その他のアプリの行、輪郭の「ホームに戻る」。アプリが自分で投稿することは無い(行は写真に保存してからアプリ・共有の画面を開く)
struct ShareScreen: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @StateObject private var player = LoopingPlayer()
    @State private var confirmHome = false
    @State private var note: String?
    @State private var noteTask: Task<Void, Never>?
    @State private var working: SocialTarget?
    @State private var activity = false
    @State private var savedBounce = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var typeUnit: CGFloat = 100

    private typealias L = ShareLayout

    var body: some View {
        GeometryReader { geo in
            let col = OwnerArt.columnWidth(geo.size.width)
            let sc = MockScale(k: col / L.mockWidth, type: typeUnit / 100, column: col)
            let lift = OwnerArt.topLift(geo.size, k: sc.k)
            let narrow = col < geo.size.width - 1
            ZStack(alignment: .top) {
                MockBackdrop(name: "OwnerSharePlate", plateSize: CGSize(width: L.mockWidth, height: L.mockHeight), split: L.split,
                             k: sc.k, column: col, lift: lift)
                if let r = model.result(id) {
                    ScrollView {
                        content(r, sc)
                            .padding(.top, sc.m(L.videoTop) - lift)
                            .padding(.bottom, max(24, OwnerArt.windowInsets().bottom + sc.m(40)))
                            .frame(width: col)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .noTopEdgeEffect()
                }
                MockHeader(plate: "OwnerSharePlate", plateSize: CGSize(width: L.mockWidth, height: L.mockHeight), sc: sc, lift: lift,
                           narrow: narrow, bottom: L.headerBottom, centerY: L.headerCenterY, backX: L.backX, titleX: L.titleX,
                           homeX: L.homeX, title: "シェアする", titleFont: L.titleFont, backFont: L.backFont, titleID: "shareTitle",
                           backLabel: "できあがりに戻る", backID: "shareBack", homeID: "shareHome", disabled: model.isBusy,
                           onBack: { dismiss() }, onHome: goHome)
                    .frame(width: col)
                if let note {
                    noteView(note)
                        .padding(.bottom, max(20, OwnerArt.windowInsets().bottom + 12))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .background(OwnerArt.ink.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .onAppear {
            if let r = model.result(id) { player.load(r.outputURL, autoplay: false) }
        }
        .onChange(of: model.result(id)?.outputURL) { _, url in
            if let url { player.load(url, autoplay: false) }
        }
        .onDisappear {
            player.pause()
            noteTask?.cancel()
        }
        .confirmationDialog("保存していない動画があります", isPresented: $confirmHome, titleVisibility: .visible) {
            Button("保存して終わる") { model.saveAndFinish() }
            Button("保存しないで終わる", role: .destructive) { model.finish() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("終わると、作った動画はこの端末から消えます")
        }
        .sheet(isPresented: $activity) {
            if let r = model.result(id) {
                ActivityView(items: [r.outputURL]) { activity = false }
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
            }
        }
    }

    private func goHome() {
        if model.hasUnsavedResults { confirmHome = true } else { model.finish() }
    }

    // MARK: 中身

    private func content(_ r: EditResult, _ sc: MockScale) -> some View {
        let a = r.outputSize.height > 0 ? r.outputSize.width / r.outputSize.height : 16.0 / 9.0
        let size = MockVideoCard.size(aspect: a, width: sc.m(L.videoRight - L.videoLeft), height: sc.m(L.videoHeight))
        return VStack(alignment: .leading, spacing: 0) {
            MockVideoCard(result: r, player: player, size: size, radius: sc.m(L.videoRadius), playDiameter: sc.m(L.playDiameter),
                          playGlyph: sc.m(L.playGlyph), playDY: a < 1 ? 0 : sc.m(L.playDY),
                          badge: (sc.font(L.badgeFont), sc.m(L.badgeWidth), sc.m(L.badgeHeight), sc.m(L.badgeRadius),
                                  sc.m(L.badgeRight), sc.m(L.badgeBottom)),
                          id: "shareVideo")
                .padding(.leading, a < 1 ? 0 : sc.m(L.videoLeft))
                .frame(maxWidth: .infinity, alignment: a < 1 ? .center : .leading)
            doneLine(sc)
                .frame(maxWidth: .infinity, minHeight: sc.m(L.doneSlot))
                .padding(.top, sc.m(L.doneGap))
            Text("この動画をシェアしたり、保存したりできます")
                .font(.system(size: sc.font(L.subFont)))
                .tracking(sc.font(L.subTracking))
                .foregroundStyle(Color.white.opacity(0.84))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, sc.m(30))
                .frame(maxWidth: .infinity, minHeight: sc.m(L.subSlot))
            messages(r, sc)
            saveButton(r, sc)
                .padding(.top, sc.m(L.saveGap))
                .padding(.leading, sc.m(L.saveLeft))
                .padding(.trailing, sc.m(L.mockWidth - L.saveRight))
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
                .padding(.top, sc.m(6))
                .accessibilityIdentifier("shareOpenPhotos")
            }
            Text("他の方法でシェア")
                .font(.system(size: sc.font(L.sectionFont), weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: sc.m(L.sectionSlot))
                .padding(.leading, sc.m(L.sectionX))
                .padding(.top, sc.m(L.sectionGap))
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: sc.m(L.rowGap)) {
                ForEach(Array(SocialTarget.allCases.enumerated()), id: \.element) { i, t in
                    socialRow(t, index: i, r, sc)
                }
                otherAppsRow(r, sc)
            }
            .padding(.top, sc.m(L.rowsGap))
            .padding(.leading, sc.m(L.rowLeft))
            .padding(.trailing, sc.m(L.mockWidth - L.rowRight))
            .disabled(model.isBusy)
            Button(action: goHome) {
                Text("ホームに戻る")
                    .font(.system(size: sc.font(L.homeFont), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, sc.m(20))
                    .frame(maxWidth: .infinity, minHeight: max(44, sc.m(L.homeHeight)))
                    .background(Capsule(style: .continuous).fill(Color.white.opacity(0.015)))
                    .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.24), lineWidth: max(1, sc.m(2))))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressDimStyle())
            .disabled(model.isBusy)
            .padding(.top, sc.m(L.homeGap))
            .padding(.leading, sc.m(L.homeLeft))
            .padding(.trailing, sc.m(L.mockWidth - L.homeRight))
            .accessibilityHint("作った動画を閉じて、最初の画面に戻ります")
            .accessibilityIdentifier("shareGoHome")
        }
    }

    private func doneLine(_ sc: MockScale) -> some View {
        let cz = min(sc.type, 1.8)
        return HStack(spacing: sc.m(L.checkGap)) {
            Image(systemName: "checkmark")
                .font(.system(size: sc.m(L.checkGlyph) * cz, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: sc.m(L.checkDiameter) * cz, height: sc.m(L.checkDiameter) * cz)
                .background(Circle().fill(L.checkOrange).shadow(color: L.checkOrange.opacity(0.45), radius: sc.m(6)))
                .accessibilityHidden(true)
            Text("動画の準備ができました！")
                .font(.system(size: sc.font(L.doneFont), weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, sc.m(24))
        .offset(x: sc.m(L.doneDX))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("shareDone")
    }

    /// 知らせ(保存できなかった・時間がかかっている など)。原画に無い。あるときだけ
    @ViewBuilder
    private func messages(_ r: EditResult, _ sc: MockScale) -> some View {
        if let msg = model.resultMessage {
            OwnerNoteLine(text: msg)
                .ownerCard(padding: 13, radius: 14)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("shareMessage")
                .padding(.horizontal, sc.m(L.rowLeft))
                .padding(.top, sc.m(12))
        }
    }

    // MARK: 写真に保存

    @ViewBuilder
    private func saveButton(_ r: EditResult, _ sc: MockScale) -> some View {
        if r.savedToPhotos {
            HStack(spacing: sc.m(20)) {
                Image(systemName: "checkmark")
                    .font(.system(size: sc.font(16), weight: .heavy))
                    .foregroundStyle(OwnerArt.orange)
                    .symbolEffect(.bounce, value: savedBounce)
                Text("保存しました")
                    .font(.system(size: sc.font(L.saveFont), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
            }
            .padding(.horizontal, sc.m(20))
            .frame(maxWidth: .infinity, minHeight: sc.m(L.saveHeight))
            .background(GlassFill(top: ResultLayout.glassTop, bottom: ResultLayout.glassBottom, edge: .white.opacity(0.16)))
            .onAppear { if !reduceMotion { savedBounce += 1 } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("shareSavedLabel")
        } else {
            let saving = model.isSaving(r.id)
            Button {
                model.saveToPhotos(r.id)
            } label: {
                HStack(spacing: sc.m(L.saveIconGap)) {
                    if saving {
                        ProgressView().tint(.white)
                    } else {
                        TrayArrowDown(lineWidth: sc.m(3))
                            .frame(width: sc.m(L.saveIconW), height: sc.m(L.saveIconH))
                            .accessibilityHidden(true)
                    }
                    Text(saving ? "保存しています" : "写真に保存")
                        .font(.system(size: sc.font(L.saveFont), weight: .heavy))
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, sc.m(20))
            }
            .buttonStyle(ShareSaveButtonStyle(height: sc.m(L.saveHeight), glow: sc.m(L.saveGlow)))
            .disabled(saving || model.isBusy || working != nil)
            .accessibilityLabel(saving ? "保存しています" : "写真に保存")
            .accessibilityIdentifier("shareSaveButton")
        }
    }

    // MARK: 行

    private func socialRow(_ t: SocialTarget, index: Int, _ r: EditResult, _ sc: MockScale) -> some View {
        Button {
            Task { await shareTo(t) }
        } label: {
            ShareRow(sc: sc, index: index, title: "\(t.name)にシェア", subtitle: t.detail, busy: working == t) {
                Image(t.logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: sc.m(Self.logoSize(t).width), height: sc.m(Self.logoSize(t).height))
            }
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .disabled(working != nil || model.isSaving(r.id))
        .accessibilityLabel("\(t.name)にシェア")
        .accessibilityHint("写真に保存してから、\(t == .instagram ? "Instagram" : "共有の画面")を開きます。アプリが自分で投稿することはありません")
        .accessibilityIdentifier(t.identifier)
    }

    /// 原画から切り出した印の大きさ(原画の画素)
    nonisolated static func logoSize(_ t: SocialTarget) -> CGSize {
        switch t {
        case .instagram, .tiktok: return CGSize(width: 59, height: 59)
        case .youtube: return CGSize(width: 63, height: 49)
        }
    }

    /// 「その他のアプリで共有」: iOS の共有の画面(ShareLink 1 つ)
    private func otherAppsRow(_ r: EditResult, _ sc: MockScale) -> some View {
        // 再編集で作った動画は、帯と同じカードの名前(「ゆったり」「ナチュラル」「エネルギッシュ」。前は中の名前で出て、画面の名前と違うことがあった)
        let title = "Clipwrap・" + [r.day.map(Format.day), r.reeditName ?? r.style.cardName].compactMap { $0 }.joined(separator: "・")
        let preview = r.thumbnail.map { Image(uiImage: $0) } ?? Image(systemName: "film")
        return ShareLink(item: r.outputURL, preview: SharePreview(title, image: preview)) {
            ShareRow(sc: sc, index: 3, title: "その他のアプリで共有", subtitle: "他のアプリに送信できます", busy: false) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: sc.font(L.shareGlyphFont), weight: .regular))
                    .foregroundStyle(OwnerArt.text)
            }
        }
        .buttonStyle(PressDimStyle(pressed: 0.8))
        .accessibilityLabel("その他のアプリで共有")
        .accessibilityHint("iOS の共有の画面を開きます")
        .accessibilityIdentifier("shareOther")
    }

    // MARK: Instagram・TikTok・YouTube

    /// 写真に保存(まだなら)→ Instagram は公開された口で開く・ほかは共有の画面。何をしたかを画面の下に知らせる
    private func shareTo(_ t: SocialTarget) async {
        guard working == nil, let r = model.result(id) else { return }
        working = t
        defer { working = nil }
        var saved = r.savedToPhotos
        if !saved { saved = await model.save(id) }
        let localID = saved ? model.result(id)?.photosLocalID : nil
        // Instagram が入っているか(LSApplicationQueriesSchemes の instagram。ほかのアプリは確かめない)
        let installed = t == .instagram && localID.flatMap(SocialShare.instagramURL).map { UIApplication.shared.canOpenURL($0) } == true
        let (plan, text) = SocialShare.outcome(t, saved: saved, localID: localID) { _ in installed }
        show(text)
        try? await Task.sleep(for: .milliseconds(700))
        switch plan {
        case .openApp(let url):
            openURL(url)
        case .shareSheet:
            activity = true
        }
    }

    private func show(_ text: String) {
        noteTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { note = text }
        UIAccessibility.post(notification: .announcement, argument: text)
        noteTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.3)) { note = nil }
        }
    }

    private func noteView(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(OwnerArt.text)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(GlassFill(radius: 18, edge: .white.opacity(0.18)))
            .padding(.horizontal, 24)
            .accessibilityIdentifier("shareNote")
    }
}

/// シェアするの行: 暗い面、左に印、名前と補足、右に矢印
struct ShareRow<Icon: View>: View {
    let sc: MockScale
    /// 何番目の行か(原画の行ごとの文字の位置・大きさ)
    let index: Int
    let title: String
    let subtitle: String
    let busy: Bool
    @ViewBuilder let icon: () -> Icon
    @Environment(\.dynamicTypeSize) private var typeSize

    private typealias L = ShareLayout

    var body: some View {
        let ax = typeSize.isAccessibilitySize
        HStack(spacing: 0) {
            if !ax {
                ZStack {
                    if busy { ProgressView().tint(.white) } else { icon() }
                }
                .offset(y: sc.m(L.rowLogoDY[index]))
                .frame(width: sc.m(L.logoCenterX) * 2, alignment: .center)
                .frame(width: sc.m(L.textX[index]), alignment: .leading)
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: sc.m(L.rowLineGap)) {
                Text(ResultRow<EmptyView>.tightLatin(title, kern: -sc.font(3.0)))
                    .font(.system(size: sc.font(L.rowTitleFonts[index]), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
                Text(subtitle)
                    .font(.system(size: sc.font(L.rowSubFont)))
                    .foregroundStyle(Color.white.opacity(0.80))
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .padding(.leading, ax ? 20 : 0)
            .padding(.vertical, sc.m(10))
            .offset(y: ax ? 0 : sc.m(L.rowTextDY[index]))
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: sc.font(L.chevronFont), weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: sc.m(30))
                .offset(y: ax ? 0 : sc.m(L.rowChevronDY[index]))
                .padding(.trailing, sc.m(L.chevronRight - 15))
                .padding(.leading, 8)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: max(44, sc.m(L.rowHeight)))
        .background(ResultCardFill(radius: sc.m(L.rowRadius), top: L.rowTop, bottom: L.rowBottom,
                                   edge: .white.opacity(0.065), lineWidth: sc.m(2.5)))
        .contentShape(RoundedRectangle(cornerRadius: sc.m(L.rowRadius), style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// シェアするの「写真に保存」: 原画の落ち着いた柿色のカプセル(上が明るい縦のグラデーション)と弱い光。
/// 「コントラストを上げる」では、ほかの主ボタンと同じ濃い柿色(白い文字が 4.5:1 以上)
struct ShareSaveButtonStyle: ButtonStyle {
    let height: CGFloat
    let glow: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        ShareSaveButton(configuration: configuration, height: height, glow: glow)
    }
}

private struct ShareSaveButton: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let glow: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = Capsule(style: .continuous)
        let high = contrast == .increased
        configuration.label
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                ZStack {
                    shape.fill(LinearGradient(colors: high ? [OwnerArt.buttonTopHigh, OwnerArt.buttonBottomHigh]
                                                           : [ShareLayout.saveTop, ShareLayout.saveBottom],
                                              startPoint: .top, endPoint: .bottom))
                    shape.fill(LinearGradient(colors: [.white.opacity(0.06), .clear, .black.opacity(0.03)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.strokeBorder(.white.opacity(0.10), lineWidth: 1)
                }
                .shadow(color: OwnerArt.buttonGlow.opacity(ShareLayout.saveGlowOpacity), radius: glow * 0.9, y: glow * 0.15)
            }
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

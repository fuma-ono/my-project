import SwiftUI
import UIKit
import VAECore

/// AIに再編集を依頼の寸法(オーナーの原画 Reedit-owner-mock.png の画素。851 幅。6.9 インチでは 1pt = 1.934 画素)
enum ReeditLayout {
    static let mockWidth: CGFloat = 851
    static let mockHeight: CGFloat = 1847
    static let split: CGFloat = 1000
    static let headerBottom: CGFloat = 200
    static let headerCenterY: CGFloat = 150
    static let backX: CGFloat = 64.4
    static let titleX: CGFloat = 425.5
    static let titleFont: CGFloat = 18.0
    static let backFont: CGFloat = 20.8
    /// 動画のカード(左 21.5・右 829.5・上 209.5・高さ 426.5、角 26)。再生の丸は直径 124、真ん中より 6 下
    static let videoTop: CGFloat = 209.5
    static let videoLeft: CGFloat = 21.5
    static let videoRight: CGFloat = 829.5
    static let videoHeight: CGFloat = 426.5
    static let videoRadius: CGFloat = 26
    static let playDiameter: CGFloat = 124
    static let playGlyph: CGFloat = 57
    static let playDY: CGFloat = 6
    /// 選択中の動画のカード(左 29.5・右 819.5・上 657.5・高さ 98、角 22)
    static let infoGap: CGFloat = 657.5 - 636
    static let infoLeft: CGFloat = 29.5
    static let infoRight: CGFloat = 819.5
    static let infoHeight: CGFloat = 98
    static let infoRadius: CGFloat = 26
    static let infoTop = Color(red: 22 / 255, green: 21 / 255, blue: 25 / 255)
    static let infoBottom = Color(red: 20 / 255, green: 19 / 255, blue: 24 / 255)
    /// 印の四角(原画から切り出し 78×76、カードの左から 26.5)・文字の左(133.5)
    static let tileLeft: CGFloat = 26.5
    static let tileSize = CGSize(width: 78, height: 76)
    static let infoTextLeft: CGFloat = 133.5
    static let infoTitleFont: CGFloat = 15.0
    static let infoSubFont: CGFloat = 12.05
    static let infoTextGap: CGFloat = 8
    /// 長さの札(81×46、カードの右から 22.5、角 14)
    static let badgeWidth: CGFloat = 81
    static let badgeHeight: CGFloat = 46
    static let badgeRight: CGFloat = 22.5
    static let badgeRadius: CGFloat = 14
    static let badgeFont: CGFloat = 13.4
    /// 見出し(柿色の棒 11×34 は左 31。文字は左 66)。仕上がりスタイル: 枠 795〜840、修正したい内容: 枠 1185〜1230
    static let section1Gap: CGFloat = 795 - 755.5
    static let section2Gap: CGFloat = 1185 - 1133
    static let sectionSlot: CGFloat = 45
    static let barLeft: CGFloat = 31
    static let barSize = CGSize(width: 11, height: 34)
    static let sectionTextLeft: CGFloat = 66
    static let section1Font: CGFloat = 16.6
    static let section2Font: CGFloat = 15.9
    /// スタイルのカード(上 855.5・高さ 277.5、角 22。左右は原画のカードごと)
    static let cardsGap: CGFloat = 855.5 - 840
    static let cardHeight: CGFloat = 277.5
    static let cardRadius: CGFloat = 26
    static let cardX: [(CGFloat, CGFloat)] = [(33, 288), (304.5, 545.5), (563.5, 817)]
    /// 写真(カードの左上から。高さ 132、角 14)
    static let photoX: [(CGFloat, CGFloat)] = [(11.5, 230.5), (11, 219), (10.5, 232)]
    static let photoTop: CGFloat = 13
    static let photoHeight: CGFloat = 132
    static let photoRadius: CGFloat = 14
    /// 名前の枠(カードの上から 155〜203、真ん中 179)・説明の 2 行(真ん中 216・243)
    static let cardTitleTop: CGFloat = 155
    static let cardTitleSlot: CGFloat = 48
    static let cardTitleFont: CGFloat = 13.9
    static let cardLineFont: CGFloat = 11.45
    static let cardLine1Y: CGFloat = 215.5
    static let cardLinePitch: CGFloat = 27
    /// 選んだ印(直径 55、カードの右から 25・上から 22.5 が真ん中)
    static let checkDiameter: CGFloat = 55
    static let checkGlyph: CGFloat = 14
    static let checkRight: CGFloat = 25
    static let checkTop: CGFloat = 22.5
    static let cardTop = Color(red: 30 / 255, green: 30 / 255, blue: 35 / 255)
    static let cardBottom = Color(red: 29 / 255, green: 29 / 255, blue: 34 / 255)
    /// 文の欄(左 31.5・右 819.5・上 1244.5・高さ 181、角 24)。例の文は左 35.5、1 行目の真ん中 51・行の間 36.5
    static let boxGap: CGFloat = 1244.5 - 1230
    static let boxLeft: CGFloat = 31.5
    static let boxRight: CGFloat = 819.5
    static let boxHeight: CGFloat = 181
    static let boxRadius: CGFloat = 26
    static let boxFill = Color(red: 23 / 255, green: 23 / 255, blue: 28 / 255)
    static let boxTextLeft: CGFloat = 35.5
    static let boxLine1Y: CGFloat = 53.2
    static let boxLinePitch: CGFloat = 37.2
    static let boxFont: CGFloat = 14.55
    /// 「0 / 200」(右の端 814、枠 1430〜1473)
    static let counterGap: CGFloat = 1430 - 1425.5
    static let counterSlot: CGFloat = 43
    static let counterRight: CGFloat = 851 - 816.3
    static let counterFont: CGFloat = 14
    /// 再編集を依頼する(31〜820、上 1528.5・高さ 107.5)
    static let buttonGap: CGFloat = 1528.5 - 1473
    static let buttonLeft: CGFloat = 31
    static let buttonRight: CGFloat = 820
    static let buttonHeight: CGFloat = 107.5
    static let buttonFont: CGFloat = 18.25
    static let sparkleFont: CGFloat = 19
    /// 印(左右を反転した sparkles = 原画の、左下に大きな星・右上に小さな星)の横のずれ
    static let sparkleDX: CGFloat = 1.3
    /// 下の説明の横のずれ(原画は真ん中より少し左)
    static let infoLineDX: CGFloat = -6.2
    static let sparkleGap: CGFloat = 26
    static let buttonGlow: CGFloat = 22
    static let buttonGlowOpacity: Double = 0.2
    /// 下の説明(枠 1655〜1698。印は左 128・29 画素)
    static let infoLineGap: CGFloat = 1655 - 1636
    static let infoLineSlot: CGFloat = 43
    static let infoIconFont: CGFloat = 15
    static let infoLineFont: CGFloat = 12.8
}

/// 3 つの仕上がりスタイル(原画のカード)。ゆったり = cinema(作る前の確認の「ゆったり」と同じ名前。原画は「シネマ風」で、オーナーの「文言を直して」で
/// 2027-01-01 に直した)、ナチュラル = vlog、エネルギッシュ = energetic
struct ReeditOption: Identifiable, Equatable, Sendable {
    let style: EditStyle
    let name: String
    let lines: String
    let art: String
    var id: String { style.id }

    static let all: [ReeditOption] = [
        ReeditOption(style: .cinema, name: "ゆったり", lines: "ゆっくり流れる\n落ち着いた仕上がり", art: "OwnerReeditCinema"),
        ReeditOption(style: .vlog, name: "ナチュラル", lines: "自然でやさしい\n雰囲気", art: "OwnerReeditNatural"),
        ReeditOption(style: .energetic, name: "エネルギッシュ", lines: "より鮮やかで\n印象的に", art: "OwnerReeditEnergetic"),
    ]

    /// 最初に選んでおくカード: 今の動画と違うスタイルのうち最初のもの(Vlog の動画では原画どおり左のゆったり)
    static func initial(current: String) -> ReeditOption {
        all.first { $0.style.id != current } ?? all[0]
    }
}

/// AIに再編集を依頼(オーナーの原画 Reedit-owner-mock.png、2026-12-31「それも作って」): ‹・名前、動画のカード、選択中の動画のカード、
/// 「仕上がりスタイルを選択」の 3 つの写真のカード、「修正したい内容を教えてください（任意）」の文の欄と「0 / 200」、
/// 柿色の「✦ 再編集を依頼する」、下の説明。依頼すると、同じ解析から別の動画を作る(元の動画は残す)。
/// 文は端末の中の決まりで読み替え(ReeditRequest)、作る前に「反映する内容」と「この内容は反映できません」を出す
struct ReeditScreen: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    /// 依頼する(スタイル・読み替えた依頼・カードの名前)。画面を閉じてから作る(呼んだ側)
    let onRequest: @MainActor (EditStyle, ReeditRequest, String) -> Void
    @StateObject private var player = LoopingPlayer()
    @State private var selected: ReeditOption?
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var typeUnit: CGFloat = 100

    private typealias L = ReeditLayout
    private var ax: Bool { typeSize.isAccessibilitySize }

    /// 識別子: SNS は前からの「makeSNS」、ほかは「remake-<スタイル>」(前の別のスタイルのシートと同じ)
    nonisolated static func identifier(_ id: String) -> String {
        id == EditStyle.sns.id ? "makeSNS" : "remake-\(id)"
    }

    /// 例の文(原画の 2 行)
    nonisolated static let placeholder = "例：もう少し明るくしてください\nテロップを追加してください　など"

    var body: some View {
        GeometryReader { geo in
            let col = OwnerArt.columnWidth(geo.size.width)
            let sc = MockScale(k: col / L.mockWidth, type: typeUnit / 100, column: col)
            let lift = OwnerArt.topLift(geo.size, k: sc.k)
            let narrow = col < geo.size.width - 1
            ZStack(alignment: .top) {
                MockBackdrop(name: "OwnerReeditPlate", plateSize: CGSize(width: L.mockWidth, height: L.mockHeight), split: L.split,
                             k: sc.k, column: col, lift: lift)
                if let r = model.result(id) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            content(r, sc)
                                .padding(.top, sc.m(L.videoTop) - lift)
                                .padding(.bottom, max(24, OwnerArt.windowInsets().bottom + sc.m(30)))
                                .frame(width: col)
                                .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollDismissesKeyboard(.interactively)
                        .noTopEdgeEffect()
                        .onChange(of: focused) { _, f in
                            if f { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo("reeditBox", anchor: .center) } }
                        }
                    }
                }
                MockHeader(plate: "OwnerReeditPlate", plateSize: CGSize(width: L.mockWidth, height: L.mockHeight), sc: sc, lift: lift,
                           narrow: narrow, bottom: L.headerBottom, centerY: L.headerCenterY, backX: L.backX, titleX: L.titleX,
                           homeX: nil, title: "AIに再編集を依頼", titleFont: L.titleFont, backFont: L.backFont, titleID: "reeditTitle",
                           backLabel: "できあがりに戻る", backID: "reeditBack", homeID: "", disabled: model.isBusy,
                           onBack: { dismiss() })
                    .frame(width: col)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea(.container)
        .background(OwnerArt.ink.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完了") { focused = false }
            }
        }
        .onAppear {
            if let r = model.result(id) {
                player.load(r.outputURL, autoplay: false)
                if selected == nil { selected = ReeditOption.initial(current: r.styleID) }
            }
        }
        .onDisappear { player.pause() }
    }

    private var request: ReeditRequest { ReeditRequest.parse(text) }

    /// 打っている間に 200 字を超えてよい分(変換の途中の読みがな)。欄を離れると 200 字に切る
    nonisolated static let typingSlack = 40

    /// 200 字を超えている(打っている途中)。数を柿色にする(超えた分は読まない・欄を離れると切る)
    private var over: Bool { text.count > ReeditRequest.maxLength }

    private var chosen: ReeditOption { selected ?? ReeditOption.all[0] }

    /// 依頼のうち、この動画・選んだカードで反映できる所(「反映する内容」に出すもの = 作る動画に入るもの)
    private var applicable: ReeditRequest { model.reeditApplicable(request, for: id, style: chosen.style) }

    /// 今と同じ動画になる(今のスタイルを選び、反映できる文の依頼も無い)
    private func sameAsNow(_ r: EditResult) -> Bool {
        let a = applicable
        return a.isEmpty && a.resolvedStyle(chosen.style).id == r.styleID && r.reeditApplied.isEmpty
    }

    // MARK: 中身

    private func content(_ r: EditResult, _ sc: MockScale) -> some View {
        let a = r.outputSize.height > 0 ? r.outputSize.width / r.outputSize.height : 16.0 / 9.0
        let size = MockVideoCard.size(aspect: a, width: sc.m(L.videoRight - L.videoLeft), height: sc.m(L.videoHeight))
        return VStack(alignment: .leading, spacing: 0) {
            MockVideoCard(result: r, player: player, size: size, radius: sc.m(L.videoRadius), playDiameter: sc.m(L.playDiameter),
                          playGlyph: sc.m(L.playGlyph), playDY: a < 1 ? 0 : sc.m(L.playDY), badge: nil, id: "reeditVideo")
                .padding(.leading, a < 1 ? 0 : sc.m(L.videoLeft))
                .frame(maxWidth: .infinity, alignment: a < 1 ? .center : .leading)
            infoCard(r, sc)
                .padding(.top, sc.m(L.infoGap))
                .padding(.leading, sc.m(L.infoLeft))
                .padding(.trailing, sc.m(L.mockWidth - L.infoRight))
            section("仕上がりスタイルを選択", optional: nil, font: L.section1Font, sc)
                .padding(.top, sc.m(L.section1Gap))
            cards(r, sc)
                .padding(.top, sc.m(L.cardsGap))
            section("修正したい内容を教えてください", optional: "（任意）", font: L.section2Font, sc)
                .padding(.top, sc.m(L.section2Gap))
            textBox(sc)
                .id("reeditBox")
                .padding(.top, sc.m(L.boxGap))
                .padding(.leading, sc.m(L.boxLeft))
                .padding(.trailing, sc.m(L.mockWidth - L.boxRight))
            Text("\(text.count) / \(ReeditRequest.maxLength)")
                .font(.system(size: sc.font(L.counterFont)).monospacedDigit())
                .foregroundStyle(over ? OwnerArt.orange : Color.white.opacity(0.71))
                .frame(maxWidth: .infinity, minHeight: sc.m(L.counterSlot), alignment: .trailing)
                .padding(.trailing, sc.m(L.counterRight))
                .offset(y: -sc.m(1.3))
                .padding(.top, sc.m(L.counterGap))
                .accessibilityLabel(over ? "\(text.count)文字。\(ReeditRequest.maxLength)文字より後は読みません"
                                         : "\(text.count)文字、\(ReeditRequest.maxLength)文字まで")
                .accessibilityIdentifier("reeditCounter")
            summary(r, sc)
            submitButton(r, sc)
                .padding(.top, sc.m(L.buttonGap))
                .padding(.leading, sc.m(L.buttonLeft))
                .padding(.trailing, sc.m(L.mockWidth - L.buttonRight))
            HStack(spacing: sc.m(16)) {
                Image(systemName: "info.circle")
                    .font(.system(size: sc.font(L.infoIconFont)))
                    .accessibilityHidden(true)
                Text("AIが最適な編集を行い、別の動画として作成します")
                    .font(.system(size: sc.font(L.infoLineFont)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color.white.opacity(0.8))
            .multilineTextAlignment(.center)
            .padding(.horizontal, sc.m(30))
            .offset(x: ax ? 0 : sc.m(L.infoLineDX))
            .frame(maxWidth: .infinity, minHeight: sc.m(L.infoLineSlot))
            .padding(.top, sc.m(L.infoLineGap))
            .accessibilityElement(children: .combine)
            snsChip(r, sc)
        }
    }

    // MARK: 選択中の動画

    private func infoCard(_ r: EditResult, _ sc: MockScale) -> some View {
        // 元にした動画の本数(解析した動画。サンプルは 3 本)
        let n = r.context?.clips.count ?? Set(r.plan.segments.map(\.clip)).count
        let sub = n > 0 ? "\(n)本の動画から作成した動画" : "作成した動画"
        let shape = RoundedRectangle(cornerRadius: sc.m(L.infoRadius), style: .continuous)
        return HStack(spacing: 0) {
            if !ax {
                Image("OwnerReeditFilmTile")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: sc.m(L.tileSize.width), height: sc.m(L.tileSize.height))
                    .clipShape(RoundedRectangle(cornerRadius: sc.m(18), style: .continuous))
                    .padding(.leading, sc.m(L.tileLeft))
                    .padding(.trailing, sc.m(L.infoTextLeft - L.tileLeft - L.tileSize.width))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: sc.m(L.infoTextGap)) {
                Text("選択中の動画")
                    .font(.system(size: sc.font(L.infoTitleFont), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
                Text(sub)
                    .font(.system(size: sc.font(L.infoSubFont)))
                    .foregroundStyle(Color.white.opacity(0.80))
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, ax ? 16 : 0)
            .padding(.vertical, sc.m(12))
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.duration(r.duration))
                .font(.system(size: sc.font(L.badgeFont), weight: .semibold))
                .foregroundStyle(OwnerArt.text)
                .lineLimit(1)
                .fixedSize()
                .offset(y: sc.m(1.9))
                .frame(minWidth: sc.m(L.badgeWidth), minHeight: sc.m(L.badgeHeight))
                .background(RoundedRectangle(cornerRadius: sc.m(L.badgeRadius), style: .continuous).fill(Color.black.opacity(0.5)))
                .padding(.trailing, sc.m(L.badgeRight))
                .padding(.leading, 8)
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(L.infoHeight))
        .background(ResultCardFill(radius: sc.m(L.infoRadius), top: L.infoTop, bottom: L.infoBottom,
                                   edge: .white.opacity(0.075), lineWidth: sc.m(3.5)))
        .clipShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("選択中の動画、\(sub)、\(Format.seconds(r.duration))")
        .accessibilityIdentifier("reeditSelected")
    }

    // MARK: 見出し

    private func section(_ title: String, optional: String?, font: CGFloat, _ sc: MockScale) -> some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: sc.m(L.barSize.width / 2), style: .continuous)
                .fill(OwnerArt.orange)
                .frame(width: sc.m(L.barSize.width), height: sc.m(L.barSize.height))
                .padding(.trailing, sc.m(L.sectionTextLeft - L.barLeft - L.barSize.width))
                .accessibilityHidden(true)
            (Text(title).font(.system(size: sc.font(font), weight: .bold)).foregroundStyle(OwnerArt.text)
                + Text(optional ?? "").font(.system(size: sc.font(font))).foregroundStyle(Color.white.opacity(0.85)))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(L.sectionSlot), alignment: .leading)
        .padding(.leading, sc.m(L.barLeft))
        .padding(.trailing, sc.m(30))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: スタイルのカード

    @ViewBuilder
    private func cards(_ r: EditResult, _ sc: MockScale) -> some View {
        if ax {
            VStack(spacing: sc.m(19)) {
                ForEach(Array(ReeditOption.all.enumerated()), id: \.element.id) { i, o in card(o, index: i, r, sc, wide: true) }
            }
            .padding(.horizontal, sc.m(33))
        } else {
            // 原画のカードの左右の位置(カードごとに少し違う)をそのまま
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(ReeditOption.all.enumerated()), id: \.element.id) { i, o in
                    let x = L.cardX[i]
                    card(o, index: i, r, sc, wide: false)
                        .frame(width: sc.m(x.1 - x.0))
                        .padding(.leading, sc.m(x.0 - (i == 0 ? 0 : L.cardX[i - 1].1)))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card(_ o: ReeditOption, index i: Int, _ r: EditResult, _ sc: MockScale, wide: Bool) -> some View {
        let isSelected = chosen.id == o.id
        let made = model.plainVersion(of: r.parentID ?? r.id, style: o.style.id) != nil
        let shape = RoundedRectangle(cornerRadius: sc.m(L.cardRadius), style: .continuous)
        let px = L.photoX[i]
        return Button {
            selected = o
        } label: {
            VStack(spacing: 0) {
                Image(o.art)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: wide ? nil : sc.m(px.1), height: sc.m(L.photoHeight))
                    .frame(maxWidth: wide ? .infinity : nil)
                    .clipShape(RoundedRectangle(cornerRadius: sc.m(L.photoRadius), style: .continuous))
                    .padding(.top, sc.m(L.photoTop))
                    .padding(.leading, wide ? sc.m(12) : sc.m(px.0))
                    .padding(.trailing, wide ? sc.m(12) : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(o.name)
                    .font(.system(size: sc.font(L.cardTitleFont), weight: .bold))
                    .foregroundStyle(OwnerArt.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, sc.m(6))
                    .frame(minHeight: sc.m(L.cardTitleSlot))
                    .padding(.top, sc.m(L.cardTitleTop - L.photoTop - L.photoHeight))
                Text(o.lines)
                    .font(.system(size: sc.font(L.cardLineFont)))
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineSpacing(max(0, sc.m(L.cardLinePitch) - sc.font(L.cardLineFont) * 1.2))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, sc.m(8))
                    .padding(.top, sc.m(L.cardLine1Y - L.cardLinePitch / 2 - L.cardTitleTop - L.cardTitleSlot))
                Spacer(minLength: sc.m(14))
            }
            .frame(maxWidth: .infinity, minHeight: sc.m(L.cardHeight), alignment: .top)
            .background {
                ZStack {
                    shape.fill(LinearGradient(colors: [L.cardTop, L.cardBottom], startPoint: .top, endPoint: .bottom))
                    if isSelected {
                        shape.strokeBorder(LinearGradient(colors: [Color(red: 1, green: 0.50, blue: 0.13), Color(red: 0.95, green: 0.42, blue: 0.08)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: sc.m(6))
                            .shadow(color: OwnerArt.buttonGlow.opacity(0.3), radius: sc.m(10))
                    } else {
                        shape.strokeBorder(Color.white.opacity(0.13), lineWidth: sc.m(3.5))
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: sc.font(L.checkGlyph), weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: sc.m(L.checkDiameter), height: sc.m(L.checkDiameter))
                        .background(Circle().fill(OwnerArt.orange))
                        .padding(.top, sc.m(L.checkTop - L.checkDiameter / 2))
                        .padding(.trailing, sc.m(L.checkRight - L.checkDiameter / 2))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(shape)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: isSelected)
        }
        .buttonStyle(PressDimStyle(pressed: 0.85))
        .disabled(model.isBusy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(o.name)
        .accessibilityValue(o.lines.replacingOccurrences(of: "\n", with: "") + (made ? "、作ってあります" : ""))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
        .accessibilityIdentifier(Self.identifier(o.style.id))
    }

    // MARK: 文の欄

    private func textBox(_ sc: MockScale) -> some View {
        let shape = RoundedRectangle(cornerRadius: sc.m(L.boxRadius), style: .continuous)
        let lineSpacing = max(0, sc.m(L.boxLinePitch) - sc.font(L.boxFont) * 1.2)
        let top = sc.m(L.boxLine1Y) - sc.font(L.boxFont) * 0.6 - lineSpacing / 2
        return ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(Self.placeholder)
                    .font(.system(size: sc.font(L.boxFont)))
                    .lineSpacing(lineSpacing)
                    .foregroundStyle(Color.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, top)
                    .padding(.leading, sc.m(L.boxTextLeft))
                    .padding(.trailing, sc.m(24))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            TextField("", text: $text, axis: .vertical)
                .font(.system(size: sc.font(L.boxFont)))
                .lineSpacing(lineSpacing)
                .foregroundStyle(OwnerArt.text)
                .tint(OwnerArt.orange)
                .lineLimit(3...8)
                .focused($focused)
                .padding(.top, top)
                .padding(.leading, sc.m(L.boxTextLeft))
                .padding(.trailing, sc.m(24))
                .padding(.bottom, sc.m(20))
                .accessibilityLabel("修正したい内容（任意）")
                .accessibilityHint("例：もう少し明るくしてください、テロップを追加してください。200文字まで")
                .accessibilityIdentifier("reeditText")
                .onChange(of: text) { _, t in
                    // 打っている間は切らない(日本語の変換の途中で切ると、変換中の文字が確定したり消えたりする。
                    // 200 字の手前で「きょう」→「今日」と変換できなかった)。欄を離れたときに 200 字にする。貼り付けで大きく超えたときだけ、すぐ切る
                    if t.count > ReeditRequest.maxLength + Self.typingSlack || (!focused && t.count > ReeditRequest.maxLength) {
                        text = String(t.prefix(ReeditRequest.maxLength))
                    }
                }
                .onChange(of: focused) { _, f in
                    if !f && text.count > ReeditRequest.maxLength { text = String(text.prefix(ReeditRequest.maxLength)) }
                    #if DEBUG
                    if f, text.isEmpty, let demo = ScreenshotHooks.reeditDemoText { text = demo }
                    #endif
                }
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(L.boxHeight), alignment: .topLeading)
        .background(shape.fill(L.boxFill))
        .overlay(shape.strokeBorder(Color.white.opacity(focused ? 0.34 : 0.15), lineWidth: sc.m(3)))
        .contentShape(shape)
        .onTapGesture { focused = true }
    }

    // MARK: 反映する内容(文を書いたときだけ)

    @ViewBuilder
    private func summary(_ r: EditResult, _ sc: MockScale) -> some View {
        let req = applicable
        let notApplicable = req.unknown.map { "「\($0)」" } + model.reeditNotApplicable(request, for: id, style: chosen.style)
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if !req.applied.isEmpty {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("反映する内容")
                                .font(.system(size: sc.font(12.5), weight: .bold))
                                .foregroundStyle(OwnerArt.text)
                            Text(req.applied.joined(separator: "、"))
                                .font(.system(size: sc.font(13.5), weight: .semibold))
                                .foregroundStyle(OwnerArt.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(OwnerArt.orange)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("reeditApplied")
                }
                if !notApplicable.isEmpty {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("この内容は反映できません")
                                .font(.system(size: sc.font(12.5), weight: .bold))
                                .foregroundStyle(OwnerArt.text)
                            Text(notApplicable.joined(separator: "\n"))
                                .font(.system(size: sc.font(12.5)))
                                .foregroundStyle(OwnerArt.textSoft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(OwnerArt.textSoft)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("reeditNotApplied")
                }
                if req.applied.isEmpty && notApplicable.isEmpty {
                    OwnerNoteLine(text: "反映できる内容が見つかりませんでした")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .ownerCard(padding: 14, radius: 16)
            .padding(.horizontal, sc.m(L.boxLeft))
            .padding(.top, sc.m(8))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reeditSummary")
        }
    }

    // MARK: 再編集を依頼する

    private func submitButton(_ r: EditResult, _ sc: MockScale) -> some View {
        let same = sameAsNow(r)
        return Button {
            focused = false
            onRequest(chosen.style, request, chosen.name)
        } label: {
            HStack(spacing: sc.m(L.sparkleGap)) {
                Image(systemName: "sparkles")
                    .font(.system(size: sc.font(L.sparkleFont), weight: .semibold))
                    .scaleEffect(x: -1, y: 1)
                    .offset(x: sc.m(L.sparkleDX))
                    .accessibilityHidden(true)
                Text("再編集を依頼する")
                    .font(.system(size: sc.font(L.buttonFont), weight: .heavy))
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, sc.m(20))
        }
        .buttonStyle(OwnerPrimaryButtonStyle(height: sc.m(L.buttonHeight), glow: sc.m(L.buttonGlow), glowOpacity: L.buttonGlowOpacity))
        .disabled(model.isBusy || r.context == nil || same)
        .accessibilityHint(same ? "今の動画と同じです。スタイルを変えるか、修正したい内容を書いてください"
                                : "\(chosen.name)で、別の動画として作ります。元の動画は残ります")
        .accessibilityIdentifier("reeditSubmit")
    }

    // MARK: SNS用（縦）(原画に無い。前の「別のスタイル」のシートの SNS用（縦）を残すため、いちばん下に小さく)

    private func snsChip(_ r: EditResult, _ sc: MockScale) -> some View {
        let made = model.plainVersion(of: r.parentID ?? r.id, style: EditStyle.sns.id) != nil
        let current = r.styleID == EditStyle.sns.id
        return Button {
            focused = false
            onRequest(.sns, ReeditRequest(), EditStyle.sns.cardName)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.portrait")
                Text(ResultScreen.makeSNSDisplayTitle)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.system(size: sc.font(13.5), weight: .semibold))
            .foregroundStyle(OwnerArt.orange)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressDimStyle())
        .disabled(model.isBusy || r.context == nil || current)
        .frame(maxWidth: .infinity)
        .padding(.top, sc.m(6))
        .accessibilityLabel(ResultScreen.makeSNSTitle)
        .accessibilityValue(made ? "作ってあります" : ResultScreen.makeSNSValue)
        .accessibilityIdentifier("makeSNS")
    }
}

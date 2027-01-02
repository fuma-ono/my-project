import PhotosUI
import SwiftUI
import VAECore

/// B 作る前の確認(オーナーの原画 Prepare-owner-mock.png、2026-12-29): 見出し(「試す」だけ柿色)と 2 行の説明、写真の札 3 枚と
/// フィルム(背景の板の絵)、「選択した動画」のカード、「仕上がりスタイル」の 3 つのカード(横に並べる)、詳細設定の行、
/// 柿色の「1本にまとめる」、鍵の行。寸法は原画の画素(m)で書き、欄の幅 / 852 倍にする(OwnerArt)。
/// 自分の動画のときは、見出しを「選んだ動画で作る」に、写真の札・カードの絵を自分の動画のコマにする(並べ方は同じ)
struct PrepareView: View {
    @ObservedObject var model: EditorModel
    @State private var showDetails = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var typeUnit: CGFloat = 100
    /// 中身がスクロールして、状態の表示・戻るボタンの後ろに来た
    @State private var scrolled = false
    /// 縦の短い iPhone(SE)か(下にホームのバーが無いので、下の帯の下の余白を詰める)
    @State private var shortPhone = false
    /// 作れなかった・止めたのカードの高さ(スクロールの目印のため)
    @State private var problemHeight: CGFloat = 0

    private var ax: Bool { typeSize.isAccessibilitySize }
    private var samples: Bool { model.stagedSamples }

    var body: some View {
        GeometryReader { geo in
            let col = Self.columnWidth(geo.size, largeText: ax)
            let k = col / OwnerArt.mockWidth
            let narrow = col < geo.size.width - 1
            let sc = OwnerScale(k: k, type: typeUnit / 100)
            let lift = OwnerArt.topLift(geo.size, k: k)
            ZStack(alignment: .bottom) {
                PlateBackdrop(plate: .prepare, k: k, column: col)
                ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .top) {
                        // とても大きな文字: 写真の札の絵は出さない(大きな見出しが絵に重なるため)。上の光とフィルムだけ
                        PlateTop(plate: .prepare, k: k, narrow: narrow, topOnly: ax ? 420 : nil)
                        if !samples && !ax {
                            PrepareHeroCards(model: model, k: k)
                                .frame(width: col, height: sc.m(OwnerPlate.prepare.split), alignment: .topLeading)
                        }
                        content(sc)
                            .frame(width: col)
                    }
                    // 縦の短い iPhone: 状態の表示が低い分だけ、絵ごと上へ(SE で約 29pt)。ほかの端末では 0
                    .padding(.top, -lift)
                    .frame(maxWidth: .infinity)
                    .reportScrolled(in: "prepareScroll") { scrolled = $0 }
                }
                .coordinateSpace(name: "prepareScroll")
                .scrollBounceBehavior(.basedOnSize)
                .noTopEdgeEffect()
                // 作れなかった・止めたの知らせが出たら、そのカード(と「動画を選び直す」)が下の「1本にまとめる」の上に見えるまでスクロールする
                // (SE・大きな文字では、カードが下の帯の後ろに隠れていた)。もう見えていれば動かない
                .onChange(of: model.phase) { _, phase in
                    switch phase {
                    case .failed, .stopped:
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 150_000_000)
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { proxy.scrollTo("problemCard", anchor: nil) }
                        }
                    default:
                        break
                    }
                }
                }
                // 下の「1本にまとめる」の後ろに来た中身は薄くして消す(原画の下の光・地がそのまま見えるように)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: sc.m(30))
                        Color.clear.frame(height: bottomBarHeight(sc))
                    }
                }
                bottomBar(sc)
                    .frame(width: col)
                ScrolledScrim(visible: scrolled, height: sc.m(121 + 88 + 30) - lift)
                backButton(sc, lift: lift)
                    .frame(width: col, height: geo.size.height, alignment: .topLeading)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { shortPhone = OwnerArt.isShortPhone(geo.size) }
            .onChange(of: geo.size) { _, size in shortPhone = OwnerArt.isShortPhone(size) }
        }
        .ignoresSafeArea()
        .background(OwnerArt.ink.ignoresSafeArea())
        .navigationTitle(samples ? "サンプルで試す" : "選んだ動画で作る")
        .navigationBarTitleDisplayMode(.inline)
        // 上の帯は出さない(名前は画面の中に大きく出す)。戻るボタンは原画どおりの暗い丸に白い矢印を、画面の左上に描く
        // (OS の戻るボタンはアプリの柿色のガラスになり、原画と違うため)
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: model.styleID)
    }

    /// 欄の幅(pt)。iPhone の縦は画面の幅(6.9 インチの並びはそのまま)。欄より広い画面(iPad・横向き)では、ほかの原画の画面と同じ
    /// 560pt を上限に、原画の高さ(1851 画素)が画面の高さに入る幅まで縮める(L12、2027-01-01: iPad の横では原画が画面に入らず、
    /// スタイルのカードの下半分が下の「1本にまとめる」の後ろに隠れていた)。縦横の比は変えない(小さな iPhone と同じ縮め方)。
    /// いちばん小さな iPhone の幅 375pt より狭くはしない(それでも入らない低い画面はスクロール)。とても大きな文字では縮めない(スクロール)
    nonisolated static func columnWidth(_ size: CGSize, largeText: Bool) -> CGFloat {
        let col = OwnerArt.columnWidth(size.width)
        guard !largeText, col < size.width - 1 else { return col }
        let fit = (size.height * OwnerArt.mockWidth / PrepareLayout.screenHeight).rounded(.down)
        return min(col, max(375, fit))
    }

    /// 戻るボタン(原画: 中心 (81, 165)・直径 88 画素の暗い丸、白い矢印)。スクロールしても同じ所
    private func backButton(_ sc: OwnerScale, lift: CGFloat) -> some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: sc.font(19), weight: .semibold))
                .foregroundStyle(.white)
                .offset(x: sc.m(-2))
                .frame(width: sc.m(88), height: sc.m(88))
                .background {
                    Circle().fill(Color.black.opacity(0.42))
                        .overlay(Circle().fill(Color.white.opacity(0.07)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressDimStyle())
        .padding(.leading, sc.m(37))
        .padding(.top, sc.m(121) - lift)
        .accessibilityLabel("戻る")
        .accessibilityIdentifier("backButton")
    }

    // MARK: 中身(原画の画素の位置)

    private func content(_ sc: OwnerScale) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            title(sc)
                .padding(.top, sc.m(PrepareLayout.titleTop))
            subline(sc)
                .padding(.top, sc.m(PrepareLayout.subGap))
            Color.clear.frame(height: ax ? sc.m(40) : sc.m(PrepareLayout.heroGap))
            sectionHeader("選択した動画", sc)
            selectedCard(sc)
                .padding(.top, sc.m(PrepareLayout.cardGap))
            problemCard(sc)
                .readHeight { problemHeight = $0 }
                // スクロールの目印: カードの下に、下の帯の高さを足した所まで(scrollTo でカードが帯の上に出るように)
                .overlay(alignment: .top) {
                    Color.clear
                        .frame(height: problemHeight + bottomBarHeight(sc) + 12)
                        .id("problemCard")
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            sectionHeader("仕上がりスタイル", sc)
                .padding(.top, sc.m(PrepareLayout.section2Gap))
            styleCards(sc)
                .padding(.top, sc.m(PrepareLayout.stylesGap))
            detailsSection(sc)
                .padding(.top, sc.m(PrepareLayout.detailsGap))
            Color.clear.frame(height: bottomBarHeight(sc) + sc.m(30))
        }
    }

    private func title(_ sc: OwnerScale) -> some View {
        Text(samples ? highlighted("サンプルで試す", "試す") : highlighted("選んだ動画で作る", "作る"))
            .font(.system(size: sc.font(36.5), weight: .heavy))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, sc.m(52))
            .padding(.trailing, sc.m(40))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("prepareTitle")
    }

    private func subline(_ sc: OwnerScale) -> some View {
        // サンプルの説明: 原画の 2 行の形のまま、オーナーの「文言を直して」(2026-12-30) で実際の動きに合う文にした(テンプレートの機能は無い)
        let text = samples ? "用意したサンプル動画で、\nAIの編集を体験してみましょう" : "AIが良い場面を選んで、\n1本の動画にまとめます"
        return Text(text)
            .font(.system(size: sc.font(15.8), weight: .medium))
            .lineSpacing(sc.font(2.8))
            .foregroundStyle(OwnerArt.textSoft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, sc.m(51))
            .padding(.trailing, sc.m(40))
            .accessibilityLabel(text.replacingOccurrences(of: "\n", with: ""))
    }

    /// 見出し(左に柿色の縦の棒)
    private func sectionHeader(_ text: String, _ sc: OwnerScale) -> some View {
        HStack(spacing: sc.m(24)) {
            Capsule()
                .fill(OwnerArt.orange)
                .frame(width: sc.m(9), height: sc.m(28))
            Text(text)
                .font(.system(size: sc.font(15.2), weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, sc.m(39))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: 選択した動画

    /// 「12月27日・3本を1本に」(撮影日が無いときは「3本を1本に」)
    nonisolated static func cardTitle(days: String?, count: Int) -> String {
        [days, "\(count)本を1本に"].compactMap { $0 }.joined(separator: "・")
    }

    /// 「約 0:21 の動画」(選んだ動画の長さの合計。1 秒未満なら nil)
    nonisolated static func lengthLine(total: Double) -> String? {
        total >= 1 ? "約 \(Format.duration(total)) の動画" : nil
    }

    private var loadingAll: Bool { model.isLoadingClips && model.clips.allSatisfy({ $0.loading }) }

    private func selectedCard(_ sc: OwnerScale) -> some View {
        let clips = model.usableClips
        let total = clips.compactMap { $0.duration }.reduce(0, +)
        let days = Format.dayRange(clips.compactMap { $0.day })
        let thumbShape = RoundedRectangle(cornerRadius: sc.m(18), style: .continuous)
        // とても大きな文字: 札は出さず、文字を幅いっぱいに、「変更」はその下に
        let layout = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 0))
        return layout {
            if !ax {
                ZStack {
                    Rectangle().fill(Color.white.opacity(0.06))
                    if samples {
                        Image("OwnerSampleThumb").resizable().interpolation(.high).scaledToFill()
                    } else if let img = clips.first(where: { $0.thumbnail != nil })?.thumbnail {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else if model.isLoadingClips {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: sc.m(145), height: sc.m(113))
                .clipShape(thumbShape)
                .overlay(thumbShape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .padding(.leading, sc.m(26))
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: sc.m(PrepareLayout.cardLineGap)) {
                if loadingAll {
                    Text(samples ? "サンプル動画を用意しています" : "動画を読み込んでいます")
                        .font(.system(size: sc.font(14), weight: .bold))
                        .foregroundStyle(OwnerArt.text)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    let line = Self.cardTitle(days: days, count: clips.count)
                    Text(Format.keepTokensTogether(line))
                        .font(.system(size: sc.font(14), weight: .bold))
                        .foregroundStyle(OwnerArt.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(line)
                        .accessibilityIdentifier("clipSummary")
                }
                if let length = Self.lengthLine(total: total), !loadingAll {
                    HStack(spacing: sc.m(9)) {
                        Image(systemName: "clock")
                            .font(.system(size: sc.font(10.9), weight: .medium))
                        Text(length)
                            .font(.system(size: sc.font(10.9)))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(OwnerArt.textSoft)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(length.replacingOccurrences(of: "約 ", with: "約"))
                }
            }
            .padding(.leading, ax ? 16 : sc.m(36))
            .frame(maxWidth: .infinity, alignment: .leading)
            repick(sc)
                .padding(.trailing, ax ? 0 : sc.m(21))
                .padding(.leading, ax ? 8 : 0)
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(145), alignment: .leading)
        .padding(.vertical, ax ? 16 : 0)
        .background(GlassFill(radius: sc.m(32)))
        .padding(.leading, sc.m(38))
        .padding(.trailing, sc.m(39))
        .accessibilityElement(children: .contain)
    }

    /// 「変更」: 写真から選び直す(サンプルの時も、自分の動画を選べる)
    private func repick(_ sc: OwnerScale) -> some View {
        PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                     preferredItemEncoding: .current) {
            HStack(spacing: sc.m(14)) {
                Image(systemName: "shuffle")
                    .font(.system(size: sc.font(11.1), weight: .semibold))
                Text("変更")
                    .font(.system(size: sc.font(13.6), weight: .bold))
            }
            .foregroundStyle(OwnerArt.text)
            .padding(.horizontal, sc.m(22))
            .frame(minHeight: sc.m(65))
            .background(GlassFill(top: Color(white: 0.17), bottom: Color(white: 0.145), edge: .white.opacity(0.09)))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressDimStyle())
        .disabled(model.isBusy)
        .accessibilityLabel("変更")
        .accessibilityIdentifier("repick")
        .accessibilityHint("写真から動画を選び直します")
    }

    // MARK: 失敗・止めたとき(仕様 6.8)

    @ViewBuilder
    private func problemCard(_ sc: OwnerScale) -> some View {
        switch model.phase {
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text("この動画からは作れませんでした")
                        .foregroundStyle(OwnerArt.text)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(OwnerArt.orange)
                }
                .font(.headline)
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(OwnerArt.textSoft)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("errorReason")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { problemButtons }
                    VStack(alignment: .leading, spacing: 10) { problemButtons }
                }
                .padding(.top, 8)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GlassFill(radius: sc.m(32), top: Color(red: 0.20, green: 0.11, blue: 0.07),
                                  bottom: Color(red: 0.15, green: 0.08, blue: 0.06), edge: OwnerArt.orange.opacity(0.35)))
            .padding(.horizontal, sc.m(38))
            .padding(.top, sc.m(24))
        case .stopped(let message):
            Label {
                Text(message)
                    .foregroundStyle(OwnerArt.text)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(OwnerArt.textSoft)
            }
            .font(.subheadline.weight(.semibold))
            .accessibilityIdentifier("stoppedMessage")
            // 「もう一度作る」のボタンは置かない: 下の主ボタン「1本にまとめる」と同じ働き(2026-12-25、QA)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GlassFill(radius: sc.m(32)))
            .padding(.horizontal, sc.m(38))
            .padding(.top, sc.m(24))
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
                .font(.headline)
                .padding(.horizontal, 20)
        }
        .buttonStyle(OwnerPrimaryButtonStyle(height: 48, glow: 8))
        .fixedSize()
        .accessibilityIdentifier("errorRepick")
        if model.canRetry {
            Button {
                model.retry()
            } label: {
                Text("もう一度作る")
                    .font(.headline)
                    .foregroundStyle(OwnerArt.text)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 48)
                    .background(GlassFill(top: Color(white: 0.17), bottom: Color(white: 0.145)))
            }
            .buttonStyle(PressDimStyle())
            .accessibilityIdentifier("retryEdit")
        }
    }

    // MARK: 仕上がりスタイル

    /// カードの説明(原画どおり 2 行に分ける)
    nonisolated static func cardLines(_ id: String) -> String {
        switch id {
        case EditStyle.sns.id: return "縦・短くテンポよく\n切り替える"
        case EditStyle.cinema.id: return "横・長めの場面を\nふんわりつなぐ"
        default: return "横・撮った順に\n良い場面をつなぐ"
        }
    }

    /// カードの写真の所(カードの左上からの原画の画素)。SNS は縦の動画らしく細い
    nonisolated static func photoRect(_ id: String) -> CGRect {
        switch id {
        case EditStyle.sns.id: return CGRect(x: 35, y: 19, width: 134, height: 129)
        case EditStyle.cinema.id: return CGRect(x: 20, y: 19, width: 206, height: 131)
        default: return CGRect(x: 20, y: 21, width: 208, height: 129)
        }
    }

    private func sampleArt(_ id: String) -> String {
        switch id {
        case EditStyle.sns.id: return "OwnerStyleSNS"
        case EditStyle.cinema.id: return "OwnerStyleYuttari"
        default: return "OwnerStyleVlog"
        }
    }

    @ViewBuilder
    private func styleCards(_ sc: OwnerScale) -> some View {
        if ax {
            // とても大きな文字: 縦に 1 列(文字を広く)
            VStack(spacing: sc.m(19)) {
                ForEach(EditStyle.all, id: \.id) { s in styleButton(s, sc, wide: true) }
            }
            .padding(.horizontal, sc.m(39))
        } else {
            HStack(alignment: .top, spacing: sc.m(19)) {
                ForEach(EditStyle.all, id: \.id) { s in styleButton(s, sc, wide: false) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, sc.m(40))
            .padding(.trailing, sc.m(35))
        }
    }

    private func styleButton(_ s: EditStyle, _ sc: OwnerScale, wide: Bool) -> some View {
        let selected = model.styleID == s.id
        return Button {
            model.styleID = s.id
        } label: {
            styleCard(s, sc, selected: selected, wide: wide)
                .contentShape(RoundedRectangle(cornerRadius: sc.m(30), style: .continuous))
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: selected)
        }
        .buttonStyle(PressDimStyle(pressed: 0.85))
        .disabled(model.isBusy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.cardName)
        .accessibilityValue(s.summary)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
        .accessibilityIdentifier("style-\(s.id)")
    }

    private func styleCard(_ s: EditStyle, _ sc: OwnerScale, selected: Bool, wide: Bool) -> some View {
        let r = Self.photoRect(s.id)
        let shape = RoundedRectangle(cornerRadius: sc.m(30), style: .continuous)
        let photoShape = RoundedRectangle(cornerRadius: sc.m(14), style: .continuous)
        let own = model.usableClips.first(where: { $0.thumbnail != nil })?.thumbnail
        let textX = wide ? sc.m(24) : sc.m(32)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Rectangle().fill(Color.white.opacity(0.05))
                if samples {
                    Image(sampleArt(s.id)).resizable().interpolation(.high).scaledToFill()
                } else if let own {
                    Image(uiImage: own).resizable().scaledToFill()
                }
            }
            .frame(width: wide ? nil : sc.m(r.width), height: sc.m(r.height))
            .frame(maxWidth: wide ? .infinity : nil)
            .clipShape(photoShape)
            // 写真の下の端はカードの面へなめらかに(原画)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.78),
                                         .init(color: .black.opacity(0.35), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(height: sc.m(131), alignment: .top)
            .padding(.leading, wide ? sc.m(20) : sc.m(r.minX))
            .padding(.trailing, wide ? sc.m(20) : 0)
            .padding(.top, sc.m(r.minY))
            Text(s.cardName)
                .font(.system(size: sc.font(14.3), weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, sc.m(PrepareLayout.cardTitleGap))
                .padding(.leading, s.id == EditStyle.vlog.id && !wide ? sc.m(80) : textX)
            Text(Self.cardLines(s.id))
                .font(.system(size: sc.font(11.4)))
                .lineSpacing(sc.font(3.2))
                .foregroundStyle(OwnerArt.textSoft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, sc.m(PrepareLayout.cardDescGap))
                .padding(.leading, textX)
                .padding(.trailing, sc.m(12))
            Spacer(minLength: sc.m(18))
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(274), maxHeight: wide ? nil : .infinity, alignment: .topLeading)
        .background {
            ZStack {
                shape.fill(LinearGradient(colors: [OwnerArt.cardTop, OwnerArt.cardBottom], startPoint: .top, endPoint: .bottom))
                if selected {
                    shape.strokeBorder(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.20),
                                                               Color(red: 0.98, green: 0.45, blue: 0.05)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: sc.m(7))
                        .shadow(color: OwnerArt.buttonGlow.opacity(0.85), radius: sc.m(18))
                } else {
                    shape.strokeBorder(OwnerArt.cardEdge, lineWidth: 1)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            checkMark(selected, sc)
                .padding(.top, sc.m(selected ? 16 : 18))
                .padding(.trailing, sc.m(selected ? 17 : 20))
        }
    }

    private func checkMark(_ selected: Bool, _ sc: OwnerScale) -> some View {
        Group {
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: sc.font(11.5), weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: sc.m(44), height: sc.m(44))
                    .background(Circle().fill(OwnerArt.orange))
            } else {
                Circle()
                    .fill(Color.black.opacity(0.35))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: sc.m(3.5)))
                    .frame(width: sc.m(37), height: sc.m(37))
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: 詳細設定

    /// 前からの要約(字幕・撮影日の今の設定)。読み上げの値に使う
    nonisolated static func detailsSummary(subtitles: Bool, title: Bool, styleID: String) -> String {
        var parts: [String] = []
        if subtitles { parts.append("字幕") }
        if title && styleID != EditStyle.sns.id { parts.append("撮影日") }
        return parts.isEmpty ? "なし" : parts.joined(separator: "・")
    }

    /// 閉じた行の右に出す、中にある設定の名前(原画「字幕・BGM・画質」)
    nonisolated static let detailsCategories = "字幕・BGM・画質"

    /// 読み上げの値: 今の設定(「字幕あり、撮影日あり、BGM おまかせ、画質 標準（1080p）」)
    nonisolated static func detailsSpoken(subtitles: Bool, title: Bool, styleID: String, bgm: Bool, quality: RenderQuality) -> String {
        var parts = ["字幕" + (subtitles ? "あり" : "なし")]
        if styleID != EditStyle.sns.id { parts.append("撮影日" + (title ? "あり" : "なし")) }
        parts.append("BGM " + (bgm ? "おまかせ" : "なし"))
        parts.append("画質 " + quality.label)
        return parts.joined(separator: "、")
    }

    private func detailsSection(_ sc: OwnerScale) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { showDetails.toggle() }
            } label: {
                HStack(spacing: 0) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: sc.font(20.4), weight: .medium))
                        .foregroundStyle(OwnerArt.text)
                        .padding(.leading, sc.m(32))
                    let layout = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Text("詳細設定")
                            .font(.system(size: sc.font(13.5), weight: .semibold))
                            .foregroundStyle(OwnerArt.text)
                        if !ax { Spacer(minLength: 8) }
                        Text(Self.detailsCategories)
                            .font(.system(size: sc.font(11.2)))
                            .foregroundStyle(OwnerArt.textSoft)
                    }
                    .padding(.leading, sc.m(29))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: sc.font(14.4), weight: .semibold))
                        .foregroundStyle(OwnerArt.text)
                        .rotationEffect(.degrees(showDetails ? 180 : 0))
                        .padding(.leading, sc.m(18))
                        .padding(.trailing, sc.m(34))
                }
                // 押す所は 44pt 以上(原画の 88 画素は 6.9 インチで 45pt。SE・mini の幅では 39pt になるため)
                .frame(minHeight: max(44, sc.m(88)))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressDimStyle(pressed: 0.6))
            .accessibilityLabel("詳細設定")
            .accessibilityValue(Self.detailsSpoken(subtitles: model.subtitlesOn, title: model.titleOn, styleID: model.styleID,
                                                   bgm: model.bgmOn, quality: model.quality))
            .accessibilityHint(showDetails ? "設定を閉じます" : "字幕・BGM・画質の設定を開きます")
            .accessibilityIdentifier("detailsDisclosure")
            if showDetails {
                detailsContent
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
            }
        }
        .background(GlassFill(radius: sc.m(44)))
        .padding(.leading, sc.m(41))
        .padding(.trailing, sc.m(35))
        .disabled(model.isBusy)
    }

    private var detailsContent: some View {
        VStack(alignment: .leading, spacing: Self.detailsRowSpacing) {
            let busy = model.isBusy
            // 上の行: 上は詳細設定の行との間(上の余白 4pt)まで、下は次の行との間の半分まで押せる
            WholeRowToggle(isOn: $model.subtitlesOn, enabled: !busy,
                           extendTop: Self.detailsTopPadding, extendBottom: Self.detailsRowSpacing / 2,
                           spokenLabel: "会話を字幕にする、音声は端末の中だけで文字にします", id: "subtitlesToggle") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("会話を字幕にする").foregroundStyle(OwnerArt.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("音声は端末の中だけで文字にします")
                        .font(.footnote)
                        .foregroundStyle(OwnerArt.textSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
            }
            let sns = model.styleID == EditStyle.sns.id
            // 下の行: 上は前の行との間の半分、下は区切りの線との間の半分まで押せる(となりの押す所とは重ならない)
            WholeRowToggle(isOn: sns ? .constant(false) : $model.titleOn, enabled: !busy && !sns,
                           extendTop: Self.detailsRowSpacing / 2, extendBottom: Self.detailsRowSpacing / 2,
                           spokenLabel: sns ? "最初に撮影日を出す、SNSでは出しません" : "最初に撮影日を出す", id: "titleToggle") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("最初に撮影日を出す").foregroundStyle(OwnerArt.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if sns {
                        Text("SNSでは出しません")
                            .font(.footnote)
                            .foregroundStyle(OwnerArt.textSoft)
                    }
                }
                .frame(minHeight: 44)
            }
            .disabled(sns)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            settingPicker("BGM", note: "できあがりの後でも変えられます", selection: $model.bgmOn,
                          options: [(true, "おまかせ"), (false, "なし")], id: "bgmPicker")
            settingPicker("画質", note: model.quality == .light ? "ファイルが小さく、早くできます" : "フルHD",
                          selection: $model.quality,
                          options: RenderQuality.allCases.map { ($0, $0.label) }, id: "qualityPicker")
        }
        .padding(.top, Self.detailsTopPadding)
    }

    /// 詳細設定の中の行の間と、上の余白(pt)。切り替えの押す所は、この間の半分まで広げる
    nonisolated static let detailsRowSpacing: CGFloat = 14
    nonisolated static let detailsTopPadding: CGFloat = 4

    private func settingPicker<T: Hashable>(_ name: String, note: String, selection: Binding<T>,
                                            options: [(T, String)], id: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // 大きな文字では、補足を名前の下に(横に並べると「できあがりの後でも変え…」と切れた)
            let stacked = typeSize >= .xxxLarge
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                 : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                Text(name).foregroundStyle(OwnerArt.text)
                if !stacked { Spacer(minLength: 8) }
                Text(note).font(.footnote).foregroundStyle(OwnerArt.textSoft)
                    .multilineTextAlignment(stacked ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker(name, selection: selection) {
                ForEach(options.indices, id: \.self) { i in Text(options[i].1).tag(options[i].0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier(id)
        }
    }

    // MARK: 下の「1本にまとめる」

    /// 下の帯の高さ(「1本にまとめる」の上から画面の下まで。原画 1583 → 1846。大きな文字では少し高く)
    private func bottomBarHeight(_ sc: OwnerScale) -> CGFloat {
        sc.m(PrepareLayout.screenHeight - 1583) + max(0, sc.type - 1) * sc.m(90)
            - (shortPhone ? sc.m(PrepareLayout.shortPhoneBottomTrim) : 0)
    }

    private func bottomBar(_ sc: OwnerScale) -> some View {
        VStack(spacing: 0) {
            Button {
                model.create()
            } label: {
                HStack(spacing: sc.m(31)) {
                    Image(systemName: "play.fill")
                        .font(.system(size: sc.font(20), weight: .bold))
                    Text("1本にまとめる")
                        .font(.system(size: sc.font(17.5), weight: .bold))
                }
                .padding(.vertical, sc.m(8))
            }
            .buttonStyle(OwnerPrimaryButtonStyle(height: sc.m(110), glow: sc.m(26)))
            .disabled(!model.canCreate)
            .accessibilityLabel("1本にまとめる")
            .accessibilityIdentifier("startEdit")
            .accessibilityHint(model.isFailed ? "この動画からは作れません。上の「動画を選び直す」から選び直してください"
                               : "選んだ動画から良い場面を選んで、1本の動画にします")
            .padding(.leading, sc.m(46))
            .padding(.trailing, sc.m(47))
            HStack(spacing: sc.m(20)) {
                Image(systemName: "lock.fill")
                    .font(.system(size: sc.font(12), weight: .medium))
                    .accessibilityHidden(true)
                Text(model.isFailed ? "動画を選び直すと作れます" : "作成中はアプリを開いたままにしてください")
                    .font(.system(size: sc.font(12.4)))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("bottomCaption")
            }
            .foregroundStyle(OwnerArt.textSoft)
            .padding(.top, sc.m(PrepareLayout.captionGap))
            .padding(.horizontal, sc.m(30))
            Spacer(minLength: 0)
        }
        .frame(height: bottomBarHeight(sc), alignment: .top)
    }
}

/// 自分の動画のとき: 板の写真の札 3 枚の上に、自分の動画のコマを同じ形で重ねる(左 = 2 本目、右 = 3 本目、前 = 1 本目。
/// 足りないときはくり返す)。前の札には再生の丸と、1 本目の長さ
private struct PrepareHeroCards: View {
    @ObservedObject var model: EditorModel
    let k: CGFloat

    static let left = CardQuad(tl: CGPoint(x: 33.8, y: 544), tr: CGPoint(x: 283.5, y: 483.1),
                               br: CGPoint(x: 334, y: 638), bl: CGPoint(x: 63, y: 704.7))
    static let right = CardQuad(tl: CGPoint(x: 562.5, y: 408.2), tr: CGPoint(x: 827.4, y: 479.5),
                                br: CGPoint(x: 779.6, y: 686.9), bl: CGPoint(x: 501.3, y: 612.1))
    static let front = CardQuad(tl: CGPoint(x: 200, y: 534.5), tr: CGPoint(x: 616.7, y: 476.3),
                                br: CGPoint(x: 659.1, y: 728.9), bl: CGPoint(x: 233.3, y: 777.3))

    var body: some View {
        let clips = model.clips.filter { !$0.failed }
        let n = clips.count
        ZStack(alignment: .topLeading) {
            if n > 0 {
                QuadCard(quad: Self.left, k: k, radius: 26, border: 6) {
                    FrameFill(image: clips[1 % n].thumbnail, loading: clips[1 % n].loading)
                }
                QuadCard(quad: Self.right, k: k, radius: 26, border: 6) {
                    FrameFill(image: clips[2 % n].thumbnail, loading: clips[2 % n].loading)
                }
                QuadCard(quad: Self.front, k: k, radius: 32, border: 7) {
                    ZStack(alignment: .bottomTrailing) {
                        FrameFill(image: clips[0].thumbnail, loading: clips[0].loading)
                        Circle().fill(Color.black.opacity(0.42))
                            .frame(width: 94, height: 94)
                            .overlay(Image(systemName: "play.fill").font(.system(size: 40, weight: .bold))
                                .foregroundStyle(.white).offset(x: 4))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if let d = clips[0].duration {
                            Text(d < 1 ? "1秒未満" : Format.duration(d))
                                .font(.system(size: 27, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 46)
                                .background(Capsule().fill(Color.black.opacity(0.5)))
                                .padding(.trailing, 26)
                                .padding(.bottom, 28)
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 詳細設定の切り替えの行(2027-01-02、オーナーの「押せるようにして」): 見た目はシステムのスイッチのまま(原画どおり)で、
/// 行の全体を押せる所にする。スイッチはそのまま押せる・動かせる。文字・スイッチの横の空き・行の上下の間(extendTop・extendBottom。
/// となりの行との間の半分まで)を押しても切り替わる。並び方は変えない(広げた分は外側で戻す)。
/// 読み上げでは行を 1 つの切り替えにする(名前・値「オン / オフ」・押すと切り替え)。要素の枠は押せる所と同じ(44pt 以上)
private struct WholeRowToggle<Label: View>: View {
    @Binding var isOn: Bool
    let enabled: Bool
    let extendTop: CGFloat
    let extendBottom: CGFloat
    let spokenLabel: String
    let id: String
    @ViewBuilder let label: () -> Label

    var body: some View {
        row
        .padding(.top, extendTop)
        .padding(.bottom, extendBottom)
        // スイッチ以外の所(文字・横の空き・上下の間)を押したとき。スイッチはその前にあるので、スイッチを押したときは 1 回だけ切り替わる
        .background {
            Rectangle().fill(Color.clear)
                .contentShape(Rectangle())
                .onTapGesture { flip() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityValue(isOn ? "オン" : "オフ")
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction { flip() }
        .accessibilityIdentifier(id)
        // 広げた分を戻す(行の並び方・見た目は前と同じ)
        .padding(.top, -extendTop)
        .padding(.bottom, -extendBottom)
    }

    /// 行の中身: 左に文字、右にスイッチ(システムの Toggle と同じ並び。文字は前寄せで上下の真ん中、スイッチは右の端で上下の真ん中)。
    /// 文字は押す所にしない(押すと、後ろの行の押す所に届く)。行の高さは文字に合わせる(fixedSize。とても大きな文字で、システムの
    /// Toggle は文字に要る高さを行に取らず、字幕の行の補足「音声は端末の中だけで文字にします」が下の行に重なっていた。2027-01-02 に見つけた)
    private var row: some View {
        HStack(spacing: 8) {
            label()
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)
            RowSwitch(isOn: $isOn, enabled: enabled, tint: UIColor(OwnerArt.orange))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func flip() {
        guard enabled else { return }
        isOn.toggle()
    }
}

/// 詳細設定の行のスイッチ: システムの Toggle が中で使うのと同じ UISwitch(柿色)。SwiftUI の Toggle は、親で読み上げを 1 つにまとめても
/// (accessibilityElement(children: .ignore)・accessibilityHidden)自分のスイッチの要素を別に出し続けた(ad5e1ac・bbbc25d の CI で、
/// 行の要素とは別に、識別子の無い 38.5pt のスイッチの要素が残った)。行を 1 つの切り替えにするため、スイッチ自身は読み上げに出さない。
/// UISwitch の isAccessibilityElement = false だけでは、UI テストの木に名前の無いスイッチ(63×28pt)が残った(cc141bc)ので、箱に入れて
/// 箱の中を読み上げの木から隠す
private struct RowSwitch: UIViewRepresentable {
    @Binding var isOn: Bool
    let enabled: Bool
    let tint: UIColor

    /// スイッチを入れる箱。箱の中(スイッチ)を読み上げの木に出さない(accessibilityElementsHidden)。スイッチ自身も要素にしない
    final class Host: UIView {
        let toggle = UISwitch()
        override init(frame: CGRect) {
            super.init(frame: frame)
            toggle.isAccessibilityElement = false
            addSubview(toggle)
            isAccessibilityElement = false
            accessibilityElementsHidden = true
        }
        required init?(coder: NSCoder) { return nil }
        override var intrinsicContentSize: CGSize { toggle.intrinsicContentSize }
        override func layoutSubviews() {
            super.layoutSubviews()
            toggle.frame = CGRect(origin: .zero, size: toggle.intrinsicContentSize)
        }
    }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        let s = host.toggle
        s.isOn = isOn
        s.onTintColor = tint
        s.isEnabled = enabled
        s.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        context.coordinator.isOn = $isOn
        let s = host.toggle
        if s.isOn != isOn { s.setOn(isOn, animated: true) }
        if s.isEnabled != enabled { s.isEnabled = enabled }
        if s.onTintColor != tint { s.onTintColor = tint }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Host, context: Context) -> CGSize? {
        uiView.toggle.intrinsicContentSize
    }

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    @MainActor
    final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }
        @objc func changed(_ sender: UISwitch) { isOn.wrappedValue = sender.isOn }
    }
}

/// 作る前の確認の縦の間(原画の画素)。CI のスクリーンショットと原画を重ねて合わせた値
enum PrepareLayout {
    /// 見出しの文字の枠の上(文字の上 252 の少し上)
    static let titleTop: CGFloat = 241
    /// 見出しの枠の下 → 2 行の説明の枠の上
    static let subGap: CGFloat = 20
    /// 説明の枠の下 →「選択した動画」の枠の上
    static let heroGap: CGFloat = 415.5
    /// 「選択した動画」→ カード(892)
    static let cardGap: CGFloat = 17
    /// カードの 2 行の間
    static let cardLineGap: CGFloat = 13
    /// カードの下(1037)→「仕上がりスタイル」の枠の上
    static let section2Gap: CGFloat = 52
    /// 「仕上がりスタイル」→ スタイルのカード(1142)
    static let stylesGap: CGFloat = 19
    /// 写真の下 → カードの名前の枠の上 / 名前の枠の下 → 説明の枠の上
    static let cardTitleGap: CGFloat = -2
    static let cardDescGap: CGFloat = 13
    /// スタイルのカードの下(1416)→ 詳細設定の行(1457)
    static let detailsGap: CGFloat = 39.5
    /// 「1本にまとめる」の下(1693)→ 鍵の行の枠の上
    static let captionGap: CGFloat = 21
    /// 画面の高さ(原画の画素で 956pt = 1851。原画の絵は 1846 で、下の 5 画素ぶん足りない。下に付ける部品はこの高さから測る)
    static let screenHeight: CGFloat = 1851
    /// 縦の短い iPhone(下にホームのバーが無い)で、下の帯の鍵の行の下の余白(原画では約 113 画素)から詰める分
    static let shortPhoneBottomTrim: CGFloat = 80
}

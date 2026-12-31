import PhotosUI
import SwiftUI
import VAECore

/// ホームの帯の文(前のデザインのコマの帯。作る前の確認の「選択した動画」のカードの 1 行目と同じ形)
enum HomeHero {
    /// 「12月24日・3本を1本に」(今日の日付)
    static func bandText(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let day = TitlePlanner.Day(c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        return "\(Format.day(day))・3本を1本に"
    }
}

/// A ホーム(オーナーの原画 Home-owner-mock.png、2026-12-29): 暗い地に柿色の光、写真の札 3 枚とフィルムの輪(背景の板の絵)、
/// 左上にアプリアイコンの印と「Clipwrap」、見出し(「1本」だけ柿色)、柿色の「動画を選ぶ」、下線の「サンプルで試す」、鍵の行。
/// 寸法は原画の画素(m)で書き、欄の幅 / 852 倍にする(OwnerArt)
struct HomeView: View {
    @ObservedObject var model: EditorModel
    @State private var showAbout = false
    /// 文字の大きさの設定の倍率(標準 = 100)
    @ScaledMetric(relativeTo: .body) private var typeUnit: CGFloat = 100
    /// 絵の所より下の部品の高さ(pt。並べ方を決めるために測る。どこに置いても高さは同じ部品だけ)
    @State private var textHeight: CGFloat = 0
    @State private var buttonsHeight: CGFloat = 0
    @State private var privacyHeight: CGFloat = 0
    /// 中身がスクロールして、状態の表示の後ろに来た
    @State private var scrolled = false

    var body: some View {
        GeometryReader { geo in
            let col = OwnerArt.columnWidth(geo.size.width)
            let k = Self.k(column: col, height: geo.size.height)
            let width = OwnerArt.mockWidth * k
            let narrow = width < geo.size.width - 1
            let sc = OwnerScale(k: k, type: typeUnit / 100)
            let lift = OwnerArt.topLift(geo.size, k: k)
            let fit = Self.fit(k: k, screenHeight: geo.size.height, text: textHeight, buttons: buttonsHeight, privacy: privacyHeight,
                               lift: lift)
            // 窓の安全な領域(geo の値は .ignoresSafeArea() のため 0)。geo の大きさが変わる(回す)たびに読み直す
            let insets = OwnerArt.windowInsets()
            ZStack(alignment: .bottom) {
                PlateBackdrop(plate: .home, k: k, column: width)
                ScrollView {
                    ZStack(alignment: .top) {
                        if fit.cut > 0 {
                            ShortHomePlate(k: k, cut: fit.cut, narrow: narrow)
                        } else {
                            PlateTop(plate: .home, k: k, narrow: narrow)
                        }
                        content(sc, cut: fit.cut, sticky: fit.sticky, bottomInset: insets.bottom)
                            .frame(width: width)
                    }
                    // 縦の短い iPhone: 状態の表示が低い分だけ、絵ごと上へ(SE で約 29pt)。ほかの端末では 0
                    .padding(.top, -lift)
                    .frame(maxWidth: .infinity)
                    .reportScrolled(in: "homeScroll") { scrolled = $0 }
                }
                .coordinateSpace(name: "homeScroll")
                .scrollBounceBehavior(.basedOnSize)
                .noTopEdgeEffect()
                ScrolledScrim(visible: scrolled, height: insets.top + 20)
                if fit.sticky {
                    // 大きな文字で縦に入りきらないとき: 「動画を選ぶ」「サンプルで試す」を画面の下に付ける(スクロールしないで押せるように)
                    buttons(sc)
                        .padding(.top, sc.m(70))
                        .padding(.bottom, max(sc.m(40), insets.bottom + 8))
                        .frame(width: width)
                        .frame(maxWidth: .infinity)
                        .background {
                            LinearGradient(stops: [.init(color: OwnerArt.ink.opacity(0), location: 0),
                                                   .init(color: OwnerArt.ink.opacity(0.97), location: 0.16),
                                                   .init(color: OwnerArt.ink, location: 0.45),
                                                   .init(color: OwnerArt.ink, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .background(OwnerArt.ink.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showAbout) { AboutView().screenshotAppearance() }
    }

    /// 欄の幅に合わせた倍率。縦が足りない広い画面(iPad の横)では、原画の高さが入るまで小さく(ただし iPhone SE の幅 375pt の倍率より小さくしない)
    nonisolated static func k(column: CGFloat, height: CGFloat) -> CGFloat {
        let byWidth = column / OwnerArt.mockWidth
        guard column > 440 else { return byWidth }
        return max(375 / OwnerArt.mockWidth, min(byWidth, height / OwnerArt.homeHeight))
    }

    /// 縦の短い画面(iPhone SE の 375×667 など)での並べ方。cut: 絵の所(写真の札とフィルムの輪)を縦に縮める量(pt)、
    /// sticky: 絵を縮めても入らないとき(大きな文字)、主なボタンを画面の下に付ける。
    /// 6.9 インチ・mini・16e・Plus など縦横比が原画と同じ iPhone の標準の文字の大きさでは、いつも cut = 0・sticky = false(原画どおり)
    nonisolated static func fit(k: CGFloat, screenHeight: CGFloat, text: CGFloat, buttons: CGFloat, privacy: CGFloat,
                                lift: CGFloat = 0) -> (cut: CGFloat, sticky: Bool) {
        // まだ測っていない(最初の 1 回)
        guard text > 0, buttons > 0 else { return (0, false) }
        let hero = (HomeLayout.heroBottom - HomeLayout.heroTop) * k
        let needed = HomeLayout.heroBottom * k + text + HomeLayout.buttonGap * k + buttons
            + HomeLayout.lockGap * k + privacy + HomeLayout.bottomMin * k
        let over = needed - lift - screenHeight
        guard over > 0.5 else { return (0, false) }
        let maxCut = hero * HomeLayout.maxHeroCut
        return (min(over, maxCut).rounded(.up), over > maxCut)
    }

    // MARK: 中身(原画の画素の位置)

    private func content(_ sc: OwnerScale, cut: CGFloat, sticky: Bool, bottomInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            topRow(sc)
                .padding(.top, sc.m(145))
            heroTap(sc, cut: cut)
            VStack(spacing: 0) {
                headline(sc)
                    .padding(.top, sc.m(HomeLayout.headlineGap))
                subline(sc)
                    .padding(.top, sc.m(HomeLayout.subGap))
            }
            .readHeight { textHeight = $0 }
            if !sticky {
                buttons(sc)
                    .padding(.top, sc.m(HomeLayout.buttonGap))
            }
            privacy(sc)
                .readHeight { privacyHeight = $0 }
                .padding(.top, sc.m(HomeLayout.lockGap))
            Spacer(minLength: sc.m(60))
            if sticky {
                // 下に付けたボタンの後ろに隠れないように(ボタンの高さ + 上下の余白)
                Color.clear.frame(height: buttonsHeight + sc.m(70) + max(sc.m(40), bottomInset + 8))
            }
        }
    }

    /// 「動画を選ぶ」と「サンプルで試す」(標準では見出しの下、大きな文字で入りきらないときは画面の下に付ける)
    private func buttons(_ sc: OwnerScale) -> some View {
        VStack(spacing: 0) {
            pickButton(sc)
            samplesButton(sc)
                .padding(.top, sc.m(HomeLayout.sampleGap))
        }
        .readHeight { buttonsHeight = $0 }
    }

    /// 左上の印(アプリアイコンの原画)+「Clipwrap」、右に「このアプリについて」の丸
    private func topRow(_ sc: OwnerScale) -> some View {
        ZStack(alignment: .topLeading) {
            BrandMark(size: sc.m(89))
                .padding(.leading, sc.m(56.5))
            Text(AppInfo.displayName)
                .font(.system(size: sc.font(22), weight: .bold))
                .foregroundStyle(OwnerArt.text)
                .fixedSize()
                .frame(height: sc.m(89))
                .offset(y: sc.m(HomeLayout.titleDY))
                .padding(.leading, sc.m(HomeLayout.titleX))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("appTitle")
            Button {
                showAbout = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: sc.font(24), weight: .semibold))
                    .foregroundStyle(OwnerArt.text)
                    .frame(width: sc.m(86), height: sc.m(86))
                    .background(Circle().fill(Color(red: 0x14 / 255, green: 0x15 / 255, blue: 0x1A / 255)))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(PressDimStyle())
            .accessibilityLabel("このアプリについて")
            .accessibilityIdentifier("aboutButton")
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.leading, sc.m(726))
            .offset(y: sc.m(137 - 145))
        }
        .frame(maxWidth: .infinity, minHeight: sc.m(89), alignment: .topLeading)
    }

    /// 写真の札とフィルムの輪(背景の板の絵)の所。押すと「サンプルで試す」と同じ(同じ働きのボタンがあるので読み上げには出さない)
    private func heroTap(_ sc: OwnerScale, cut: CGFloat) -> some View {
        Button { model.startWithSamples() } label: {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: sc.m(HomeLayout.heroBottom - HomeLayout.heroTop) - cut)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressDimStyle(pressed: 1))
        .accessibilityHidden(true)
        .accessibilityIdentifier("homeHero")
    }

    /// 見出しの文。大きな文字で 2 行に入らないときは、文節の所(撮った / 動画を、/ 選ぶ / だけで / 1本に)でだけ折り返す
    /// (前は「1本 / に」「撮った動 / 画を、」と切れた)。標準の大きさでは原画どおり(文節の印を入れない)
    nonisolated static func headlineText(large: Bool) -> String {
        guard large else { return "撮った動画を、\n選ぶだけで1本に" }
        let j = { (t: String) in Format.keepTokensTogether(t) }
        return j("撮った") + j("動画を、") + "\n" + j("選ぶ") + j("だけで") + j("1本に")
    }

    private func headline(_ sc: OwnerScale) -> some View {
        let large = sc.type > 1.05
        return Text(highlighted(Self.headlineText(large: large), large ? Format.keepTokensTogether("1本") : "1本"))
            .font(.system(size: sc.font(40), weight: .heavy))
            .tracking(sc.font(2.7))
            .lineSpacing(sc.font(0.6))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, sc.m(HomeLayout.textX))
            .padding(.trailing, sc.m(40))
            .accessibilityLabel("撮った動画を、選ぶだけで1本に")
            .accessibilityAddTraits(.isHeader)
    }

    private func subline(_ sc: OwnerScale) -> some View {
        let sub = "AIが良い場面を選んで、音楽と字幕をつけます"
        return Text(Format.keepTokensTogether(sub, separator: "、"))
            .font(.system(size: sc.font(18)))
            .tracking(sc.font(0.4))
            .foregroundStyle(OwnerArt.textSoft)
            .lineLimit(sc.type <= 1 ? 1 : nil)
            .minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, sc.m(HomeLayout.subX))
            .padding(.trailing, sc.m(30))
            .accessibilityLabel(sub)
    }

    private func pickButton(_ sc: OwnerScale) -> some View {
        // 写真の読み取りの許可は求めない(PhotosPicker は許可不要)。.current: 動画を変換せずに受け取る(画質・HDR・撮影日時を保つ)
        PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                     preferredItemEncoding: .current) {
            ZStack {
                HStack(spacing: sc.m(48)) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: sc.font(24), weight: .semibold))
                    Text("動画を選ぶ")
                        .font(.system(size: sc.font(20.8), weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .offset(x: sc.m(-13))
                // とても大きな文字では右の矢印を出さない(文字と重なった)。標準〜xxxLarge は原画どおり
                .padding(.horizontal, sc.type > 1.4 ? sc.m(40) : 0)
                if sc.type <= 1.4 {
                    HStack {
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: sc.font(17), weight: .semibold))
                            .padding(.trailing, sc.m(50))
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(.vertical, sc.m(10))
        }
        .buttonStyle(OwnerPrimaryButtonStyle(height: sc.m(129), glow: sc.m(30)))
        .padding(.horizontal, sc.m(62))
        .accessibilityLabel("動画を選ぶ")
        .accessibilityIdentifier("pickVideos")
        .accessibilityHint("写真から動画を選びます。一度に30本まで選べます")
    }

    private func samplesButton(_ sc: OwnerScale) -> some View {
        Button {
            model.startWithSamples()
        } label: {
            Text("サンプルで試す")
                .font(.system(size: sc.font(19.4), weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.93))
                .fixedSize()
                .overlay(alignment: .bottom) {
                    // 下線(原画: 3 画素、#494949)
                    Rectangle()
                        .fill(Color(white: 0x4A / 255))
                        .frame(height: max(1, sc.m(3)))
                        .padding(.horizontal, sc.m(-2))
                        .offset(y: sc.m(HomeLayout.underlineDY))
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressDimStyle(pressed: 0.6))
        .accessibilityIdentifier("trySamples")
        .accessibilityHint("アプリが描いた見本の動画3本で試します")
    }

    private func privacy(_ sc: OwnerScale) -> some View {
        HStack(spacing: sc.m(27)) {
            Image(systemName: "lock.fill")
                .font(.system(size: sc.font(15.5), weight: .medium))
            Text("端末の中だけで処理・登録なし・無料")
                .font(.system(size: sc.font(14.1)))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(OwnerArt.textDim)
        .offset(x: sc.m(7))
        .padding(.horizontal, sc.m(30))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("端末の中だけで処理・登録なし・無料")
        .accessibilityIdentifier("privacyCaption")
    }
}

/// ホームの縦の間(原画の画素)。CI のスクリーンショットと原画を重ねて合わせた値
enum HomeLayout {
    /// 絵の所の上(上の行 = 印の上 145 から 89 の下)と下
    static let heroTop: CGFloat = 234
    static let heroBottom: CGFloat = 990
    /// 画面の下に付ける板(PlateBackdrop)の上の端の行(OwnerPlate.home.split)
    static let plateJoin: CGFloat = 1010
    /// 縦の短い画面で、絵の所を縮めてよい割合(縮めた絵は 0.6 倍まで)
    static let maxHeroCut: CGFloat = 0.4
    /// 鍵の行の下に残す余白(画面の下の端まで。縦の短い画面で入るかを決めるときだけ使う)
    static let bottomMin: CGFloat = 40
    /// 文字の左(見出し・下の文)
    static let textX: CGFloat = 76
    static let subX: CGFloat = 75
    /// 「Clipwrap」の左と、印の真ん中からの縦のずれ
    static let titleX: CGFloat = 178
    static let titleDY: CGFloat = 4
    /// 絵の所の下 → 見出しの文字の枠の上
    static let headlineGap: CGFloat = 1019 - heroBottom
    /// 見出しの枠の下 → 下の文の枠の上
    static let subGap: CGFloat = 27.7
    /// 下の文の枠の下 → 「動画を選ぶ」の上(1380)
    static let buttonGap: CGFloat = 105
    /// 「動画を選ぶ」の下(1509)→「サンプルで試す」の当たり(高さ 44pt = 85 画素。文字は真ん中)の上
    static let sampleGap: CGFloat = 26.5
    /// 「サンプルで試す」の文字の下から下線まで
    static let underlineDY: CGFloat = 11.5
    /// 「サンプルで試す」の当たりの下 → 鍵の行の上
    static let lockGap: CGFloat = 54
}

/// 縦の短い画面(iPhone SE など)のホームの板: 上の光(印・名前の後ろ)は同じ大きさのまま、写真の札とフィルムの輪(原画の 300〜990 の行)だけを
/// 縦の空きに合わせて縮め(縦横の比は変えない)、左右の真ん中に置く。縮めた絵の縁は地の黒へなめらかに。文字の後ろには来ない
struct ShortHomePlate: View {
    let k: CGFloat
    /// 絵の所を縦に縮める量(pt)
    let cut: CGFloat
    let narrow: Bool

    /// 絵の所の縮め方(1 = 原画のまま)
    nonisolated static func scale(k: CGFloat, cut: CGFloat) -> CGFloat {
        let hero = (HomeLayout.heroBottom - HomeLayout.heroTop) * k
        return hero > 0 ? max(1 - HomeLayout.maxHeroCut, (hero - cut) / hero) : 1
    }

    /// 縮めた絵の板の行 y(原画の画素)が来る所(pt): 絵の所の上の端から、縮めた倍率で
    nonisolated static func mapY(_ y: CGFloat, k: CGFloat, cut: CGFloat) -> CGFloat {
        HomeLayout.heroTop * k + (y - HomeLayout.heroTop) * k * scale(k: k, cut: cut)
    }

    /// 縮める絵の行(原画の画素)
    static let artTop: CGFloat = 300
    static let artBottom: CGFloat = 990

    var body: some View {
        let plate = OwnerPlate.home
        let s = Self.scale(k: k, cut: cut)
        let art = CGRect(x: 0, y: Self.artTop, width: plate.size.width, height: Self.artBottom - Self.artTop)
        let heroTop = HomeLayout.heroTop * k
        // 左右の端の光(原画の端の 45 画素の帯は光だけで、写真・フィルムが無い)を、絵の所の高さに合わせて縦に詰め、縮めた絵の縁の下まで横に伸ばす
        // (縮めた絵の左右に地の黒の四角が見えないように。1010 の行 = 画面の下に付けた板の上の端までつなぐ)
        // 下は画面の下に付けた板に 40pt 重ねて、透明へ(SE の上を詰めた分 = topLift も重なりに入る)
        let stripH = max(1, HomeLayout.plateJoin * k - cut - heroTop) + 40
        let bandX = OwnerArt.mockWidth * k * (1 - s) / 2
        let stripW = bandX + 130 * k * s
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                StretchPiece(name: plate.name, plateSize: plate.size,
                             rect: CGRect(x: 0, y: HomeLayout.heroTop, width: 45, height: HomeLayout.plateJoin - HomeLayout.heroTop),
                             width: stripW, height: stripH, fadeTop: 30, fadeBottom: 40, fadeTrailing: stripW * 0.45)
                Spacer(minLength: 0)
                StretchPiece(name: plate.name, plateSize: plate.size,
                             rect: CGRect(x: plate.size.width - 45, y: HomeLayout.heroTop, width: 45,
                                          height: HomeLayout.plateJoin - HomeLayout.heroTop),
                             width: stripW, height: stripH, fadeTop: 30, fadeBottom: 40, fadeLeading: stripW * 0.45)
            }
            .frame(width: OwnerArt.mockWidth * k)
            .padding(.top, heroTop)
            // 上の光(印・名前の後ろ。原画のまま)
            PlatePiece(name: plate.name, plateSize: plate.size, rect: CGRect(x: 0, y: 0, width: plate.size.width, height: Self.artTop + 40),
                       k: k, fadeBottom: 110, fadeLeading: narrow ? 160 : 0, fadeTrailing: narrow ? 160 : 0)
            // 写真の札とフィルムの輪(縮める)
            PlatePiece(name: plate.name, plateSize: plate.size, rect: art, k: k * s,
                       fadeTop: 60, fadeBottom: 50, fadeLeading: 110, fadeTrailing: 110)
                .frame(maxWidth: .infinity)
                .padding(.top, Self.mapY(Self.artTop, k: k, cut: cut))
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

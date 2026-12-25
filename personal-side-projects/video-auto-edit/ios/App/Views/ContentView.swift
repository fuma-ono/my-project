import PhotosUI
import SwiftUI
import VAECore

/// 画面の流れ: A ホーム → B 作る前の確認 →(C 処理中: 全画面で重ねる)→ D できあがり
struct RootView: View {
    @StateObject private var model = EditorModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $model.path) {
            HomeView(model: model)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .prepare:
                        PrepareView(model: model)
                    case .result(let id):
                        ResultScreen(model: model, id: id)
                    }
                }
        }
        // C 処理中(最初の作成・書き出し直しで共通)。できあがりの画面は下に残る
        .fullScreenCover(isPresented: Binding(get: { model.isBusy }, set: { _ in })) {
            WorkingView(model: model)
        }
        .onChange(of: model.pickerItems) { _, items in
            // 写真から選んだ(ホーム・選び直す・サンプルの後の「動画を選ぶ」)。空の選択は何もしない
            if !items.isEmpty { model.usePicked(items) }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // 裏に回ると長い処理は続けられない(書き出しが中断される)。きれいに止めて、戻ったらやり直せるようにする
            if newPhase == .background { model.enteredBackground() }
        }
        .sensoryFeedback(.success, trigger: model.completions)
    }
}

/// 飾りの動き(ホームのコマの浮き)を動かしてよいか。画面の確認用の UI テストでは止める
/// (くり返す動きがあると、UI テストが画面が落ち着くのを待ち続けて遅くなるため)。「視差効果を減らす」でも止める(各画面で見る)
enum Motion {
    static var decorative: Bool {
        #if DEBUG
        return !ScreenshotHooks.enabled
        #else
        return true
        #endif
    }
}

/// A ホーム(仕様 8.1): ロゴ・サンプルのコマの重なり・見出し・「動画を選ぶ」
struct HomeView: View {
    @ObservedObject var model: EditorModel
    @State private var showAbout = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    /// iPad の見出し(48pt。文字の大きさの設定に合わせて変わる)
    @ScaledMetric(relativeTo: .largeTitle) private var padTitle: CGFloat = 48

    private var ax: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { geo in
            let regular = sizeClass == .regular
            let landscape = regular && geo.size.width > geo.size.height
            ScrollView {
                Group {
                    if landscape {
                        padLandscape(geo.size)
                    } else if regular {
                        padPortrait(geo.size)
                    } else {
                        phone(geo.size)
                    }
                }
                .frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Palette.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showAbout) { AboutView() }
    }

    // MARK: 並べ方

    private func phone(_ size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            topRow(logo: true)
            Spacer(minLength: 12)
            if !ax {
                // 縦が足りない画面(小さな iPhone)では 0.75 倍
                HomeHero(scale: size.height < 720 ? 0.75 : 1, onTap: { model.startWithSamples() })
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 20)
            }
            headline(font: .largeTitle.weight(.bold), alignment: .leading)
            Spacer(minLength: 28)
            actions
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    private func padPortrait(_ size: CGSize) -> some View {
        VStack(spacing: 0) {
            topRow(logo: true)
            Spacer(minLength: 24)
            VStack(spacing: 44) {
                if !ax { HomeHero(scale: min(1.8, max(0.75, (size.height - 460) / 290)), onTap: { model.startWithSamples() }) }
                headline(font: .system(size: padTitle, weight: .bold), alignment: .center)
                actions.frame(maxWidth: 420)
            }
            .frame(maxWidth: 640)
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 32)
        .padding(.top, 12)
        .padding(.bottom, 24)
    }

    private func padLandscape(_ size: CGSize) -> some View {
        VStack(spacing: 0) {
            topRow(logo: false)
            Spacer(minLength: 16)
            HStack(alignment: .center, spacing: 0) {
                Group {
                    if !ax { HomeHero(scale: min(1.6, max(0.6, (size.height - 100) / 290)), onTap: { model.startWithSamples() }) }
                }
                .frame(width: (size.width - 64) * 0.55)
                VStack(alignment: .leading, spacing: 28) {
                    logo
                    headline(font: .system(size: padTitle, weight: .bold), alignment: .leading)
                    actions.frame(maxWidth: 400)
                }
                .frame(width: (size.width - 64) * 0.45, alignment: .leading)
            }
            Spacer(minLength: 16)
        }
        .padding(.horizontal, 32)
        .padding(.top, 12)
        .padding(.bottom, 24)
    }

    // MARK: 部品

    /// 左上のロゴ(アイコンの小さな形 +「Clipwrap」)と、右の「このアプリについて」
    private func topRow(logo showLogo: Bool) -> some View {
        HStack(spacing: 8) {
            if showLogo { logo }
            Spacer(minLength: 8)
            Button {
                showAbout = true
            } label: {
                Label("このアプリについて", systemImage: "info.circle")
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Palette.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(PressDimStyle())
            .accessibilityIdentifier("aboutButton")
        }
    }

    private var logo: some View {
        HStack(spacing: 8) {
            BrandMark(size: 28)
            Text(AppInfo.displayName)
                .font(.title3.weight(.bold))
                .tracking(-0.3)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("appTitle")
        }
    }

    private func headline(font: Font, alignment: TextAlignment) -> some View {
        let frameAlign: Alignment = alignment == .center ? .center : .leading
        let sub = "AIが良い場面を選んで、音楽と字幕をつけます"
        return VStack(alignment: alignment == .center ? .center : .leading, spacing: 12) {
            Text("撮った動画を、\n選ぶだけで1本に")
                .font(font)
                .lineSpacing(4)
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(alignment)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("撮った動画を、選ぶだけで1本に")
            // 折り返すのは「、」の所だけ(「つけます」の「す」だけが次の行に行かないように)
            Text(Format.keepTokensTogether(sub, separator: "、"))
                .font(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(alignment)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(sub)
        }
        .frame(maxWidth: .infinity, alignment: frameAlign)
    }

    private var actions: some View {
        VStack(spacing: 0) {
            // 写真の読み取りの許可は求めない(PhotosPicker は許可不要)。
            // .current: 動画を変換せずに受け取る(画質・HDR・撮影日時を保つ)
            PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                         preferredItemEncoding: .current) {
                Label("動画を選ぶ", systemImage: "photo.on.rectangle.angled")
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("pickVideos")
            .accessibilityHint("写真から動画を選びます。一度に30本まで選べます")
            Button("サンプルで試す") {
                model.startWithSamples()
            }
            .buttonStyle(TextButtonStyle())
            .padding(.top, 8)
            .accessibilityIdentifier("trySamples")
            .accessibilityHint("アプリが描いた見本の動画3本で試します")
            Label("端末の中だけで処理・登録なし・無料", systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 12)
                .accessibilityIdentifier("privacyCaption")
        }
        .frame(maxWidth: .infinity)
    }
}

/// ホームのコマの重なり(仕様 8.1): サンプル動画の 3 つのコマ(夕暮れ・公園・夜の街)を重ね、前のコマに帯「12月24日・3本を1本に」。
/// 帯は「束ねて 1 本に」の印で、アプリアイコンと同じ形。コマはゆっくり浮く(視差効果を減らす設定では動かさない)。
/// 再生の丸があるので、押すと「サンプルで試す」と同じにする(押しても何も起きないと壊れて見えるため。2026-12-25、QA)。
/// 同じ働きのボタン「サンプルで試す」があるので、読み上げには出さない
struct HomeHero: View {
    var scale: CGFloat = 1
    /// 押したとき(ホームでは「サンプルで試す」と同じ)。nil なら押せない飾り
    var onTap: (@MainActor () -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floating = false

    private var animates: Bool { Motion.decorative && !reduceMotion }

    var body: some View {
        let s = scale
        ZStack {
            backCard(SampleFrames.night, index: 0)
                .rotationEffect(.degrees(-7))
                .offset(x: -78 * s, y: -35 * s)
            backCard(SampleFrames.park, index: 1)
                .rotationEffect(.degrees(6))
                .offset(x: 72 * s, y: -60 * s)
            front
                .offset(y: 62 * s)
                .modifier(FloatMotion(on: floating, amount: 4 * s, delay: 1.2, animates: animates))
        }
        .frame(width: 350 * s, height: 290 * s)
        .contentShape(Rectangle())
        .onAppear { if animates { floating = true } }
        .modifier(HeroTap(onTap: onTap))
        .accessibilityHidden(true)
    }

    private func backCard(_ image: UIImage, index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
        return Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: 176 * scale, height: 120 * scale)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white, lineWidth: 3 * scale))
            .modifier(FloatMotion(on: floating, amount: 4 * scale, delay: 0.6 * Double(index), animates: animates))
    }

    private var front: some View {
        let s = scale
        let shape = RoundedRectangle(cornerRadius: 20 * s, style: .continuous)
        return Image(uiImage: SampleFrames.sunset)
            .resizable()
            .scaledToFill()
            .frame(width: 240 * s, height: 150 * s)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white, lineWidth: 4 * s))
            .overlay {
                // 再生の丸
                Image(systemName: "play.fill")
                    .font(.system(size: 18 * s, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44 * s, height: 44 * s)
                    .background(Circle().fill(.black.opacity(0.35)))
                    .offset(x: 2 * s, y: -10 * s)
            }
            .overlay(alignment: .bottom) {
                // 帯(前のコマより左右 12pt はみ出す)
                Text(Format.keepTokensTogether(Self.bandText()))
                    .font(.system(size: 13 * s, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 10 * s)
                    .frame(width: 264 * s, height: 30 * s)
                    .background(RoundedRectangle(cornerRadius: 6 * s, style: .continuous).fill(Palette.band))
                    .padding(.bottom, 18 * s)
            }
            .compositingGroup()
            .shadow(color: Palette.heroShadow.opacity(0.22), radius: 14 * s, y: 10 * s)
    }

    /// 「12月24日・3本を1本に」(今日の日付)
    nonisolated static func bandText(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let day = TitlePlanner.Day(c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        return "\(Format.day(day))・3本を1本に"
    }
}

/// コマの重なりを押せるようにする(押した時は少し薄くなる = ほかのカードと同じ PressDimStyle)
private struct HeroTap: ViewModifier {
    let onTap: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        if let onTap {
            Button(action: onTap) { content }
                .buttonStyle(PressDimStyle(pressed: 0.9))
                .accessibilityIdentifier("homeHero")
        } else {
            content
        }
    }
}

/// ゆっくり浮く動き(±amount、4 秒で往復)
private struct FloatMotion: ViewModifier {
    let on: Bool
    let amount: CGFloat
    let delay: Double
    let animates: Bool

    func body(content: Content) -> some View {
        content
            .offset(y: animates ? (on ? -amount : amount) : 0)
            .animation(animates ? .easeInOut(duration: 4).repeatForever(autoreverses: true).delay(delay) : nil, value: on)
    }
}

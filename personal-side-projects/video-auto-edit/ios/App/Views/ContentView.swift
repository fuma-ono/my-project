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

/// A ホーム
struct HomeView: View {
    @ObservedObject var model: EditorModel
    @State private var showAbout = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPad など広い画面では、名前・絵・ボタンを大きくする(画面の中で小さく見えないように)
    private var regular: Bool { sizeClass == .regular }
    @ScaledMetric(relativeTo: .largeTitle) private var bigTitle: CGFloat = 56

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .frame(minHeight: geo.size.height)                 // 画面の高さより短いときは、上下の真ん中に
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAbout = true
                } label: {
                    Label("このアプリについて", systemImage: "info.circle")
                }
                .accessibilityIdentifier("aboutButton")
            }
        }
        .sheet(isPresented: $showAbout) { AboutView() }
    }

    private var content: some View {
            VStack(spacing: regular ? 40 : 28) {
                VStack(spacing: regular ? 14 : 10) {
                    Text(AppInfo.displayName)
                        .font(regular ? .system(size: bigTitle, weight: .bold, design: .rounded)
                              : .system(.largeTitle, design: .rounded).weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("appTitle")
                    Text("撮った動画を、選ぶだけで1本に")
                        .font(regular ? .title2.weight(.semibold) : .title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 12)
                HomeVisual(scale: regular ? 1.6 : 1)
                VStack(spacing: 12) {
                    // 写真の読み取りの許可は求めない(PhotosPicker は許可不要)。
                    // .current: 動画を変換せずに受け取る(画質・HDR・撮影日時を保つ)
                    PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos,
                                 preferredItemEncoding: .current) {
                        Label("動画を選ぶ", systemImage: "photo.on.rectangle.angled")
                            .font(.headline)
                            .foregroundStyle(Color.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, regular ? 10 : 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("pickVideos")
                    .accessibilityHint("写真から動画を選びます。一度に30本まで選べます")
                    Button {
                        model.startWithSamples()
                    } label: {
                        Text("サンプルで試す")
                            .font(regular ? .headline : .body)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, regular ? 8 : 2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityIdentifier("trySamples")
                    .accessibilityHint("アプリが描いた見本の動画3本で試します")
                }
                Text("🔒 端末の中だけで処理・登録なし・無料")
                    .font(regular ? .subheadline : .footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("privacyCaption")
            }
            .padding(24)
            .frame(maxWidth: regular ? 600 : 640)
            .frame(maxWidth: .infinity)
    }
}

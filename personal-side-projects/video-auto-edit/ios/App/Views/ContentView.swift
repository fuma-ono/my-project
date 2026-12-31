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
                .screenshotAppearance()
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
        // オーナーの原画(2026-12-29)のホーム・作る前の確認・処理中は暗い画面。できあがりも前から暗い舞台なので、
        // アプリ全体をダークにする(シート = このアプリについて・音楽・場面・字幕を直す は、デザイン v4 のダークの色になる。状態の表示も白)
        .preferredColorScheme(.dark)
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


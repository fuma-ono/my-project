import SwiftUI

/// SCR-000 Splash's loading indicator — the Reference shows a thin rounded
/// progress track with a blue→cyan fill, not a spinner (`LoadingView`'s
/// `ProgressView()`, used everywhere else in the app, is a distinct,
/// intentionally different treatment for Splash specifically).
///
/// HQ correction: this previously animated an indeterminate sliding
/// segment that bounced back and forth for as long as Splash stayed on
/// screen, reasoned from `SplashViewModel` having no real fractional-
/// progress value to report. That read as "always there", not "a loading
/// feature" — HQ's intent is a one-shot fill that starts empty, climbs to
/// full once, and Splash is gone (`AppState` swaps it out on
/// `SplashViewModel.onFinished`, ui-screens.md SCR-000) at or soon after
/// it completes, not a loop that runs indefinitely. There is still no
/// real progress fraction to drive it from, so the fill's own duration is
/// a fixed, tuned estimate of a typical init sequence rather than a
/// measured value — but it now plays once forward, never reverses, and
/// never repeats.
///
/// 2026-12-22(HQ指示「Splashのloadingでホームの情報取得状況を表示」): 固定時間の
/// 見せかけアニメーションをやめ、`LaunchProgress`の実際の進捗(完了ステップ数/全
/// ステップ数)で埋める。進捗は単調増加なので、バーも戻らない。「視差効果を減らす」
/// 設定のときはアニメーションなしで即時に反映する。
struct SplashLoadingBar: View {
    var fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let trackHeight: CGFloat = 4

    var body: some View {
        let clamped = CGFloat(min(max(fraction, 0), 1))
        GeometryReader { geometry in
            Capsule()
                .fill(DesignTokens.Colors.textSecondary.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(DesignTokens.Colors.accentGradient)
                        .frame(width: geometry.size.width * clamped)
                        .shadow(color: DesignTokens.Colors.accentCyan.opacity(0.7), radius: clamped > 0 ? 4 : 0)
                }
        }
        .frame(width: 220, height: trackHeight)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: clamped)
    }
}

/// バー+状況テキスト(1行)。アクセシビリティは1要素にまとめ、ラベルと進捗(パーセント)を読み上げる。
struct SplashProgressIndicator: View {
    @ObservedObject var progress: LaunchProgress

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            SplashLoadingBar(fraction: progress.fraction)
            Text(progress.statusText)
                .font(DesignTokens.Typography.footnote)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("起動中。\(progress.statusText)")
        .accessibilityValue("\(progress.percent)パーセント")
        .accessibilityIdentifier("splash.progress")
    }
}

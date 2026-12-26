import SwiftUI
import VAECore

/// C 処理中(全画面、仕様 8.3)。暗い舞台(端末の設定がライトでも暗く)。最初の作成と、できあがりの書き出し直し(字幕・音楽・場面・SNS 用)で共通
struct WorkingView: View {
    @ObservedObject var model: EditorModel
    @State private var confirmCancel = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var regular: Bool { sizeClass == .regular }

    var body: some View {
        VStack(spacing: 0) {
            // 真ん中より少し上(上下の比 4:6)
            Spacer(minLength: 16)
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize {
                WorkingStack(model: model, scale: regular ? 1.5 : 1)
            }
            Text(model.workTitle)
                .font(.title2.weight(.bold))
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, typeSize.isAccessibilitySize ? 0 : 32)
            ProgressView(value: model.progress)
                .progressViewStyle(StageProgressStyle())
                .frame(width: regular ? 320 : 240)
                .accessibilityLabel("進み具合")
                .accessibilityValue("\(Int(model.progress * 100))パーセント、\(model.status)")
                .accessibilityIdentifier("progress")
                .padding(.top, 16)
            Text(model.status)
                .font(.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("workStatus")
                .padding(.top, 12)
            Spacer(minLength: 24)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                Label("アプリを閉じると止まります", systemImage: "iphone")
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                Button("中止", role: .cancel) { confirmCancel = true }
                    .buttonStyle(SecondaryButtonStyle(fullWidth: false, height: 44))
                    .padding(.horizontal, 8)
                    .accessibilityIdentifier("cancelEdit")
                    .accessibilityHint("作るのを途中でやめます")
            }
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.stage.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        // 状態の表示(時計など)も白く。fullScreenCover の中だけに効く(後ろの画面は変わらない)
        .preferredColorScheme(.dark)
        .confirmationDialog("作るのを中止しますか？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("中止する", role: .destructive) { model.cancel() }
            Button("続ける", role: .cancel) {}
        }
    }

    /// 状態の文の「（1/3）」から、今見ている動画の番号(1 から)。無ければ nil
    nonisolated static func currentIndex(status: String) -> Int? {
        guard let open = status.lastIndex(of: "（"), let slash = status[open...].firstIndex(of: "/") else { return nil }
        return Int(status[status.index(after: open)..<slash])
    }
}

/// 処理中のコマの重なり: 今処理している動画を前に、その前後の 2 本を後ろに傾けて薄く。番号が進むと前のコマが入れ替わる。
/// 書き出し直しのときは、できあがりの絵 1 枚。絵が無い時は `film.stack`。読み上げには出さない
private struct WorkingStack: View {
    @ObservedObject var model: EditorModel
    var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let s = scale
        let clips = model.usableClips.filter { $0.thumbnail != nil }
        Group {
            if let preview = model.workingPreview {
                card(preview, front: true)
            } else if !clips.isEmpty {
                let n = clips.count
                let cur = min(max((WorkingView.currentIndex(status: model.status) ?? 1) - 1, 0), n - 1)
                ZStack {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { i, c in
                        let role = Self.role(i, current: cur, count: n)
                        if let img = c.thumbnail, role != .hidden {
                            card(img, front: role == .front)
                                .rotationEffect(.degrees(role == .left ? -8 : role == .right ? 7 : 0))
                                .offset(x: role == .left ? -92 * s : role == .right ? 92 * s : 0,
                                        y: role == .front ? 0 : -6 * s)
                                .opacity(role == .front ? 1 : 0.45)
                                .zIndex(role == .front ? 1 : 0)
                        }
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: cur)
            } else {
                Image(systemName: "film.stack")
                    .font(.system(size: 48 * s))
                    .foregroundStyle(Palette.accent)
            }
        }
        .frame(width: 360 * s, height: 150 * s)
        .accessibilityHidden(true)
    }

    enum Role { case front, left, right, hidden }

    /// i 番目の動画の置き場所(前・左後ろ・右後ろ・出さない)。前後はくり返しでつなぐ(3 本以上のとき)
    static func role(_ i: Int, current: Int, count: Int) -> Role {
        if i == current { return .front }
        guard count > 1 else { return .hidden }
        if i == (current + 1) % count { return .right }
        if count > 2 && i == (current - 1 + count) % count { return .left }
        return .hidden
    }

    private func card(_ image: UIImage, front: Bool) -> some View {
        let s = scale
        let w: CGFloat = (front ? 180 : 140) * s
        let h: CGFloat = (front ? 112 : 90) * s
        let shape = RoundedRectangle(cornerRadius: (front ? 16 : 14) * s, style: .continuous)
        return Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: w, height: h)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white, lineWidth: front ? 3 * s : 0))
    }
}

/// 処理中の進み具合の帯: 高さ 4pt・角 2、地は白 0.16、進んだ所は柿色
struct StageProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        let f = min(max(configuration.fractionCompleted ?? 0, 0), 1)
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(Palette.accent)
                    .frame(width: max(4, g.size.width * f))
            }
        }
        .frame(height: 4)
        .animation(.linear(duration: 0.3), value: f)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

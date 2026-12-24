import SwiftUI
import UIKit
import VAECore

// 画面の部品。色はシステムの色(ライト・ダークで自動で変わる)とアクセントの色(AccentColor: ライト #C2185B / ダーク #FF6FA0)だけを使う。
// 文言の決まり: 数字・英字と日本語の間に半角スペースを入れない。かっこは全角（）

extension Color {
    /// アクセントの色の上の文字(ライトは白、ダークはほぼ黒。どちらもコントラスト 4.5 以上)
    static let onAccent = Color("OnAccent")
}

/// 角の丸い、薄い灰色の面(カード)
struct CardBackground: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardBackground(padding: padding)) }
}

/// 知らせの一覧(灰色のカード)
struct NotesCard: View {
    let notes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(notes, id: \.self) { n in
                Label {
                    Text(n).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .card(padding: 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notesCard")
    }
}

/// 選んだ動画の小さな絵(長さを右下に)
struct ClipThumbnail: View {
    let clip: StagedClip
    var width: CGFloat = 112
    /// 大きな絵(iPad)。長さの札と角の丸みを少し大きくする
    var large = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: large ? 14 : 10, style: .continuous)
                .fill(Color(.tertiarySystemFill))
            if let img = clip.thumbnail {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: width * 0.62)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: large ? 14 : 10, style: .continuous))
            } else if clip.loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if clip.failed {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let d = clip.duration {
                Text(d < 1 ? "1秒未満" : Format.duration(d))
                    .font((large ? Font.footnote : Font.caption2).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, large ? 7 : 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .padding(large ? 8 : 5)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)   // 絵の上の小さな札は大きくしない(絵が隠れる。読み上げでは長さを読む)
            }
        }
        .frame(width: width, height: width * 0.62)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(clip.failed ? "\(clip.name)、読み込めませんでした"
                            : "\(clip.name)\(clip.duration.map { "、" + Format.seconds($0) } ?? "")")
    }
}

/// 向きの絵(横 16:9 / 縦 9:16)
struct AspectPictogram: View {
    let portrait: Bool
    var selected = false
    /// 大きさの倍率(iPad の横に並べたカードでは大きく)
    var scale: CGFloat = 1

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5 * scale, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.secondary, lineWidth: scale > 1 ? 3 : 2)
                .frame(width: (portrait ? 24 : 40) * scale, height: (portrait ? 40 : 24) * scale)
            Image(systemName: "play.fill")
                .font(.system(size: 9 * scale))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        }
        .frame(width: 44 * scale, height: 44 * scale)
        .accessibilityHidden(true)
    }
}

/// ホームの絵: 何本かの動画 → 1 本(アプリが描く。写真・素材は使わない)
struct HomeVisual: View {
    /// 大きさの倍率(iPad では大きく。並べ方を変えずに拡大し、その分の場所を取る)
    var scale: CGFloat = 1

    static let sunset = [Color(red: 0.98, green: 0.62, blue: 0.33), Color(red: 0.55, green: 0.27, blue: 0.55)]
    static let park = [Color(red: 0.45, green: 0.75, blue: 0.95), Color(red: 0.30, green: 0.62, blue: 0.32)]
    static let night = [Color(red: 0.12, green: 0.14, blue: 0.32), Color(red: 0.40, green: 0.25, blue: 0.55)]

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                clip(Self.night).rotationEffect(.degrees(-8)).offset(x: -8, y: -16)
                clip(Self.park).rotationEffect(.degrees(6)).offset(x: 10, y: -2)
                clip(Self.sunset).rotationEffect(.degrees(-3)).offset(x: -2, y: 14)
            }
            .frame(width: 96, height: 96)
            Image(systemName: "arrow.right")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.secondary)
            ZStack {
                HStack(spacing: 0) {
                    LinearGradient(colors: Self.sunset, startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: Self.park, startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: Self.night, startPoint: .top, endPoint: .bottom)
                }
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 38))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.35))
            }
            .frame(width: 150, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        }
        .padding(.vertical, 8)
        .frame(width: 330, height: 112)
        .scaleEffect(scale)
        .frame(width: 330 * scale, height: 112 * scale)
        .accessibilityHidden(true)
    }

    private func clip(_ colors: [Color]) -> some View {
        LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            .frame(width: 64, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.85), lineWidth: 2))
            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }
}

/// 編集スタイルの画面での名前(中の名前は vlog / sns / cinema)
extension EditStyle {
    var displayName: String {
        switch id {
        case "sns": return "SNS"
        case "cinema": return "ゆったり"
        default: return "Vlog"
        }
    }

    var isPortrait: Bool { orientation == .portrait }
}

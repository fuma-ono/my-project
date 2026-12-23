
import SwiftUI

// MARK: - V5 Pixel Design System
//
// HQ "V5 Pixel Frontend" integration (2026-09-24): this file is HQ's
// `Sources/V5PixelFrontend.swift` shared design-system layer (design
// tokens + reusable components), reproduced as given. This supersedes the
// prior "HQ UI Master v5" (`HQV5Frontend/`) integration entirely per HQ's
// explicit instruction that this package is now the authoritative UI.
//
// Two components gained real interactivity (not present in HQ's delivered
// file, which is a static 12-screen visual reference with no navigation):
// - `V5BottomBar.selected` is now a `Binding<Int>` and each tab is a real
///  `Button`, instead of a plain `Int` with no tap target, so the bar
//    actually switches tabs — same visual shape.
// - `V5Header` gained an optional `onBack` closure invoked by the back
//   chevron, instead of a decorative icon with no action.
// Every screen struct (V5Splash, V5Home, etc.) is NOT reproduced here —
// each is rewritten in its own Feature/*/View.swift, keeping the exact
// visual code but replacing HQ's hardcoded demo literals with real
// ViewModel data, the same "adjust connection, not UI" rule already
// established for the prior HQV5 integration.

enum V5P {
    static let W: CGFloat = 234
    static let H: CGFloat = 491

    /// HQ「V5 Bottom Bar / ヘッダー最終仕様」で与えられる数値(44pt・16ptなど)は
    /// 実機上の実寸ポイントであり、V5キャンバス(234×491)の座標単位とは別物 —
    /// そのままV5単位として使うと誤りになる、とHQ自身が明記している。
    /// `V5Viewport`は`scale = min(geo.width/234, geo.height/491)`で一律拡大
    /// しており、このプロジェクトのCI実機キャプチャ基準デバイス(iPhone 16 Pro、
    /// 論理サイズ402×874pt)では234×491というキャンバス比(≈0.4766)がiPhoneの
    /// 画面比(402/874≈0.460)より横長のため、常に幅基準(402/234)でスケールが
    /// 決まる。この基準スケールを使い、実寸pt値をV5単位に逆算する
    /// (V5単位 = 実寸pt ÷ 基準スケール)ことで、CI実機キャプチャ上で指定された
    /// 実寸pt通りに検証できるようにしている。
    static let headerRefScale: CGFloat = 402.0 / 234.0
    static func ptToV5(_ realPt: CGFloat) -> CGFloat { realPt / headerRefScale }

    static let bg0 = Color(red: 0.004, green: 0.020, blue: 0.055)
    static let bg1 = Color(red: 0.006, green: 0.045, blue: 0.100)
    static let panel = Color(red: 0.010, green: 0.075, blue: 0.145)
    static let panel2 = Color(red: 0.015, green: 0.100, blue: 0.185)
    static let line = Color(red: 0.04, green: 0.35, blue: 0.65)
    static let blue = Color(red: 0.02, green: 0.55, blue: 1.0)
    static let cyan = Color(red: 0.00, green: 0.88, blue: 1.0)
    static let text = Color.white
    static let muted = Color(red: 0.60, green: 0.70, blue: 0.82)
    static let red = Color(red: 1.0, green: 0.22, blue: 0.38)
    static let green = Color(red: 0.10, green: 0.88, blue: 0.72)
    static let yellow = Color(red: 1.0, green: 0.80, blue: 0.20)
}

/// HQ指示(2026-10-01、「日本語のみNoto Sans JPへ変更」)。
/// 英数字は既存のシステムフォント(SF Pro)を維持し、日本語部分だけ
/// Noto Sans JPに切り替える。`Font.custom(..., weight:)`という組み合わせは
/// 存在しない(カスタムフォントのウェイトはファイル自体で決まる)ため、
/// このプロジェクトのヘッダー/タブバーのラベルが一律Semiboldであることを
/// 踏まえ、Google Fontsのバリアブルフォント`NotoSansJP[wght].ttf`から
/// wght=600(SemiBold)を静的インスタンス化した`NotoSansJP-SemiBold.ttf`
/// 一本だけをバンドルしている(`Resources/Fonts/`、`project.yml`の
/// `UIAppFonts`に登録)。PostScript名は実際にインスタンス化したファイルを
/// fontToolsで検査して確認した値(`NotoSansJP-SemiBold`)。
enum V5JPFont {
    private static let postScriptName = "NotoSansJP-SemiBold"

    /// ひらがな・カタカナ・CJK統合漢字・和文記号(句読点「。」「、」や
    /// 中点「・」を含む)・全角英数/半角カナのUnicodeレンジで日本語
    /// 文字かどうかを判定する。英数字・半角記号・スペースは対象外。
    private static func isJapanese(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x303F, 0x3040...0x309F, 0x30A0...0x30FF,
             0x4E00...0x9FFF, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    /// `string`を日本語/非日本語の連続区間に分割し、日本語部分だけ
    /// `NotoSansJP-SemiBold`、それ以外は既存のシステムフォントを適用した
    /// `Text`を連結して返す。文字列そのものを分割・改行させるような
    /// レイアウト変更はしない — あくまで同一行内でのフォント切替。
    static func text(_ string: String, size: CGFloat, weight: Font.Weight = .semibold) -> Text {
        guard !string.isEmpty else { return Text(verbatim: "") }
        var result: Text?
        var runStart = string.startIndex
        var runIsJapanese: Bool?
        func flush(upTo end: String.Index) {
            guard runStart < end else { return }
            let run = String(string[runStart..<end])
            let piece = (runIsJapanese == true)
                ? Text(verbatim: run).font(.custom(postScriptName, size: size * NotoText.scale))
                : Text(verbatim: run).font(.system(size: size * NotoText.scale, weight: weight))
            result = (result.map { $0 + piece }) ?? piece
        }
        for index in string.indices {
            let jp = string[index].unicodeScalars.contains(where: isJapanese)
            if runIsJapanese == nil {
                runIsJapanese = jp
            } else if jp != runIsJapanese {
                flush(upTo: index)
                runStart = index
                runIsJapanese = jp
            }
        }
        flush(upTo: string.endIndex)
        return result ?? Text(verbatim: string)
    }

    /// HQ質問(2026-10-06)「日本CPI（消費者物価...」のような途中切れはNG、
    /// 指標名は最大2行で表示したい」への対応中に判明した実機バグ: `text(_:
    /// size:weight:)`は日本語/非日本語の混在文字列(例:
    /// 「日本CPI(消費者物価指数)」)で複数の`Text`を`+`連結するが、SwiftUIの
    /// 既知の制限でこの連結された(フォント混在の)`Text`は`.lineLimit(n)`
    /// (n>1)を付けても折り返さず、常に1行+末尾省略記号になってしまう
    /// (実機スクリーンショットで確認済み — `.lineLimit(2)`を付けても
    /// 「日本CPI(消費者物価...」のまま変化が無かった)。複数行への折り返しが
    /// 必要な箇所では代わりにこちらを使う — 文字列を分割せず単一の`Text`
    /// のまま(日本語を含むなら全体にNotoSansJPを、含まなければ全体に
    /// システムフォントを)適用することで、SwiftUIが単一`Text`として
    /// 正しく折り返し計算できるようにする(英数字部分のフォントが本来の
    /// システムフォントではなくNotoSansJPになる、という見た目上のトレード
    /// オフはある)。
    static func wrappingText(_ string: String, size: CGFloat, weight: Font.Weight = .semibold) -> Text {
        guard !string.isEmpty else { return Text(verbatim: "") }
        let containsJapanese = string.unicodeScalars.contains(where: isJapanese)
        return containsJapanese
            ? Text(verbatim: string).font(.custom(postScriptName, size: size))
            : Text(verbatim: string).font(.system(size: size, weight: weight))
    }
}

struct V5Viewport<Content: View>: View {
    /// HQ指示(2026-10-04、11回目)「ヘッダーの下に明らかに線が入ってて、
    /// そこから色が変わっている」の原因調査で判明した構造的な問題への対応。
    ///
    /// `V5Viewport`は実機の画面縦横比(iPhoneはおよそ0.460)とV5キャンバスの
    /// 縦横比(234/491≒0.4766)がわずかに異なるため、`scale = min(...)`
    /// (幅基準)でスケールすると、縦方向にキャンバスがscreen全体を埋め
    /// きれず、上下に隙間(実測約15.3pt=46px@3x)ができる。この隙間には
    /// この`ZStack`の外側にある`.background(backgroundPrimary)`の単色が
    /// そのまま見えるため、背景が単色のうちは隙間と中身の境目が同色で
    /// 見分けられず問題にならなかった。
    ///
    /// しかしHome画面だけ単色`V5Background`の代わりに実画像
    /// (`V5GlowBackground`、当時は`HomeHeaderGlow`という名前でHome専用
    /// だった)を背景として使うようにした際、画像の縁の色が単色の隙間と
    /// 食い違い、画面最上部/最下部に「そこだけ色が変わる」くっきりした
    /// 横線として見えてしまっていた(実機キャプチャで両端とも実測、上端：
    /// y=45で(1,21,41)→y=46で(1,32,63)に1px差で変化。下端も対称に同じ
    /// 現象を確認)。
    ///
    /// 対応: 背景を`content()`とは別の層にし、V5キャンバスのスケール・
    /// レターボックスを経由せず`geo.size`(実機の画面全体、隙間を含む)に
    /// そのまま合わせて敷くようにした。`content()`(ヘッダー・カード・
    /// タブバー等、V5絶対座標に依存する要素)は従来通りレターボックス
    /// される側に残す — 背景画像だけが画面全体を継ぎ目なく覆うことで、
    /// 隙間と中身が同じ1枚の画像になり境目が消える。
    ///
    /// 12回目(2026-10-05、HQ「背景画像をHome以外の全画面にも広げて」):
    /// それまでHomeだけ`fullBleedBackground`という呼び出し元指定の
    /// オーバーライドで個別に渡していたが、Home以外の全画面(スプラッシュ・
    /// ログインを除く — この2画面はそもそも`V5Viewport`を使わず別の
    /// `brandBackgroundGradient`)にも同じ背景を広げる指示を受け、
    /// オーバーライドの仕組みごと廃止して`V5GlowBackground`を
    /// `V5Viewport`の唯一の背景として常時描画するよう変更した。これに伴い
    /// 単色だけを描いていた`V5Background`構造体は全呼び出し元を失い削除、
    /// アセット名も`HomeHeaderGlow`→`V5GlowBackground`へ改名して
    /// Home専用ではないことを明示した(画像の中身・トリミングは変更なし
    /// — Homeのヘッダー帯に合わせてトリミングした曲線のため、ヘッダー位置が
    /// 異なる他画面では曲線の見え方が多少変わる可能性がある。CI実機
    /// キャプチャで確認の上、見え方に問題があれば画面ごとに再調整する)。
    @ViewBuilder let content: () -> Content
    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / V5P.W, geo.size.height / V5P.H)
            ZStack {
                V5GlowBackground()
                    .frame(width: geo.size.width, height: geo.size.height)
                content()
                    .frame(width: V5P.W, height: V5P.H)
                    .scaleEffect(scale)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(DesignTokens.Colors.backgroundPrimary)
        .ignoresSafeArea()
    }
}

/// `V5Viewport`を使う全画面(スプラッシュ・ログインを除く)共通の背景。
/// 斜めに流れる光の筋を含む実画像(`V5GlowBackground`アセット)を画面
/// 全体にフルブリードで敷く。フルブリード化の経緯は`V5Viewport`冒頭の
/// ドキュメントコメント参照。
///
/// 画像自体の加工経緯(元はHome画面専用`HomeHeaderGlow`として導入、
/// 12回目の変更で全画面共通の`V5GlowBackground`へ改名・統合 — 画像の
/// 中身・トリミング内容は変更していない):
///
/// 1. HQ「背景はこの画像にしてください」+実画像添付(2026-10-04、10回目):
///    それまでSwiftUIの`Shape`+`LinearGradient`で曲線を手描きで近似して
///    いたが、HQから曲線・背景込みの実画像(852×1846、実機と同じ実寸
///    比率)が直接提供されたため、近似をやめてこの画像をそのまま採用した。
/// 2. HQ「上の曲線の部分はタイトルにかかる部分は削除してください」
///    (同日): 元画像の曲線は原寸y=0〜約210pxまで明るく伸びており、Home
///    ヘッダーのタイトル行(V5座標で上端y≈22.1→原寸px換算で約80px)と
///    重なる範囲に入り込んでいたため、y=60px(タイトル開始よりやや
///    手前)からy=200pxにかけて、各行をその行自身の無地部分の背景色
///    (x=30、曲線の軌跡から外れた位置)へ段階的にブレンドして消し、
///    右上からの「差し込み」だけを残した(ハードエッジにならないよう
///    滑らかにフェード)。
/// 3. HQ「曲線はタイトルより下は削除して」(2026-10-04、11回目): 画像を
///    Pythonで再実測したところ、2.のトリミングはy=60→200pxのフェード
///    のみで、タイトル帯を抜けた直後のy≈200〜230px付近に、フェード対象
///    から漏れていた「2本目の明るい筋」(実測maxブライトネス合計値279、
///    RGB(1,87,191)程度)が残っていたと判明した。フェードの完全クリーン化
///    開始を200→150pxへ前倒しし、完全クリーン化の終了を200→260pxへ延長
///    して2本目の筋も確実に覆うようにした上で、元画像から作り直した
///    (加工済みファイルに重ねて加工すると劣化するため)。
/// 4. HQ「背景画像のヘッダーに境目が見えるのが気になる、境目がないように
///    して」(2026-10-05、13回目、背景の全画面展開後): Home画面では
///    ちょうど通貨ペアカードの枠線がこの位置に重なって隠れていたため
///    気づかなかったが、無地の背景がそのまま見える設定・指標一覧等の
///    画面で実機キャプチャを確認すると、3.で「完全クリーン化の終了」と
///    していたy=260px地点に、そこから先は未加工の元画像データへ切り
///    替わることによる1px規模の明度の段差(実測、青成分で約58→71への
///    ジャンプ)が水平線として見えていた。終了地点を作らず(=以降は
///    一切元画像へ戻さず)、y=150px以降は画像の最後(y=1846)まで
///    行ごとのクリーンサンプルへのブレンドを続ける形に変更して打ち切り
///    自体を無くした。
/// 5. HQ「まだ青いラインが残ってる、そこを無くして」(同日、14回目):
///    4.の対応後もCI実機キャプチャ(無地背景の画面)を見ると、y=260pxの
///    ハードエッジは消えたものの、タイトル帯の少し下(y≈320px付近)に
///    なだらかだが横幅いっぱいに伸びる明るい帯がうっすら見えていた。
///    原因は「クリーンサンプル」の取り方自体にあった — 各行ごとに
///    x=10〜50の狭い帯だけを参照していたため、その狭い帯の中にたまたま
///    残っていたごく小さな局所的な明暗の起伏(元々は画像のごく一部にしか
///    影響しないはずの小さな揺らぎ)が、クリーン化によって「その行の色」
///    として画面の横幅いっぱいに引き伸ばされ、本来の見た目より何倍も
///    目立つ1本の帯になってしまっていた。対策として、クリーンサンプルの
///    縦方向プロファイル(各行の色を求めた後)に幅121pxの移動平均を掛けて
///    局所的な起伏を均し、大局的な(数百px単位の)自然なビネットの傾き
///    だけを残すようにした。CI実機キャプチャで検証したところ、y=320px
///    付近にあった明るい帯は解消し、明度は単調に近い滑らかな変化のみに
///    なった(隣接行との差分は最大2/255)。
/// 6. HQ「背景画像のタイトルの半分から下が境目みたいに線が見えている
///    ように見える」(2026-10-05、15回目): Home画面のタイトル行
///    (実測y≈200〜251px)の直前・直後を実測したところ、右上から差し込む
///    曲線(3.で「残す」と決めた部分、y<60pxは無加工のまま)の裾の
///    フェードが、5.までの時点でもy=150pxまでなだらかに続いており、
///    タイトルの上半分(y=200px付近)にその裾がまだわずかに重なった
///    まま明度が変化し続けていた。これがタイトル文字の背後で「上半分は
///    明るい/下半分は暗い」という境目として見えていた原因だった。
///    曲線の軌跡自体(y<60pxの無加工部分)はHQが11回目で明示的に「残す」
///    と決めた意匠なので手を加えず、フェードの完了地点だけをy=150→100px
///    へ前倒しして、裾がタイトル開始(y≈200px相当)よりさらに手前で
///    完全にクリーンな背景へ収束するようにした。CI実機キャプチャで
///    該当範囲を実測・比較し、タイトル行の背後が完全に無地になった
///    ことを確認した。
/// 7. HQ「今度は上の曲線のところで線が入っている」(同日、16回目): 6.の
///    対応をピクセル実測したところ、フェードの正体が「元画像の値」から
///    「クリーンサンプル値」への単純な線形(linear)補間だったため、
///    フェード完了地点(y=100px)の直前では急な傾き(前後の行との差分が
///    最大-11/255)で明度が変化していたのに、y=100pxを境に傾きが
///    いきなりゼロ(完全に一定)へ飛ぶ「傾きの不連続点」が生じていた。
///    値そのものは連続でも、この傾きの急変が曲線の裾の下端に水平の
///    「線」として視認されていた(フェード区間を60→100pxへ縮めた
///    ことで、6.の時点の60→150pxの線形フェードより傾きが急になり、
///    不連続がより目立つようになっていた)。対策として単純な線形補間を
///    smoothstep(3t²-2t³)へ変更 — 区間の両端(フェード開始・完了の
///    両方)で傾きがゼロに収束するイージングにして、どこで打ち切っても
///    傾きの不連続が生じない形にした。これに合わせてフェード完了地点を
///    100→130pxへ戻し(タイトル開始y≈141px相当よりは手前を維持しつつ、
///    より緩やかに収束するようにした)。CI実機キャプチャで曲線の裾を
///    再度実測し、明るい線が消え、なだらかな減光のみになったことを
///    確認した。
/// 8. HQ「もう少しぎりぎりまで曲線だけタイトルまで伸ばしてほしい」
///    (同日、17回目): 7.のsmoothstep化で傾きの不連続という技術的制約は
///    解消済みのため、フェード完了地点をタイトル開始(y≈141px相当)の
///    直前まで詰められる。130→137pxへ再度延長し(タイトルとの余白は
///    smoothstepのまま約4px相当に短縮)、曲線をより長くタイトル直前まで
///    見せるようにした。フェード開始地点(y=60px、11回目の意匠)・
///    イージング方式(smoothstep)は7.から変更していないため、7.で解消した
///    傾きの不連続は再発しない。CI実機キャプチャで、曲線がタイトル行の
///    直前まで伸びつつ背後が引き続き無地のままであることを確認した。
/// 9. HQ「もう少し伸ばしてほしい」(同日、18回目): 8.の時点でタイトルとの
///    余白がまだ残っていたため、フェード完了地点を137→140pxへさらに
///    延長し、タイトル開始(y≈141px相当)の実質直前まで詰めた(余白
///    約1px相当)。フェード開始地点・イージング方式は8.から変更していない。
///    CI実機キャプチャで、曲線がタイトル行の直前まで伸び、重なりも
///    不連続も生じていないことを確認した。
/// 10. HQ「未だ伸ばして、光っている先がrの真上に来るくらい」(同日、
///     19回目): 9.まではフェード開始地点(y=60px)を変えていなかったため、
///     y=60px以降ずっとなだらかに減光が始まっており、曲線本体の実際の
///     明るさ(元画像、y=225px付近まで肉眼で追える)の大部分が見える前に
///     クリーンサンプルへ埋もれてしまっていた。実際、元画像をPythonで
///     再実測すると、曲線はy=225px付近まで(「Analyzer」の"r"の直上に
///     相当するx≈505px、y≈142px付近を含め)肉眼で追跡可能な明るさを
///     保っていた。対策としてフェード開始地点を60→125pxへ後ろ倒しし
///     (フェード完了地点140pxまでは15pxのみ)、y<125pxは元画像の明るさを
///     ほぼそのまま見せ、タイトル直前の短い区間だけで一気にクリーンな
///     背景へ収束させるようにした(smoothstepのため区間を縮めても傾きの
///     不連続は生じない)。これにより"r"の直上付近(x≈505px、y≈125px)でも
///     元の明るさに近い柔らかな光が視認できるようになった。CI実機
///     キャプチャで、曲線の裾がより長く・"r"付近まで伸びて見えることを
///     確認した。
/// 11. HQ「境目がはっきりわかるようになっている、それを無くして」(同日、
///     20回目): 10.の15px区間(125→140px)は、smoothstepで傾きの不連続は
///     無いものの、区間を極端に縮めた結果、元画像がまだかなり明るい
///     (y=140px時点で実測ピーク輝度合計408、クリーン後の背景は約80)
///     状態から短距離で一気にクリーンへ収束させることになり、値自体は
///     連続でも「短い距離で急激に変化する」こと自体が視覚的な境目として
///     見えていた(隣接行差分を実測すると、15px区間ではピークで約-20〜
///     -30/255相当に達していたのに対し、過去に問題が出なかった40px以上の
///     区間では-8〜-13/255程度に収まっていた)。対策として区間を
///     125→90pxへ広げ直し(完了地点140pxは変更無し、60px区間)、過去に
///     境目が出なかった40px以上という安全な区間幅を確保しつつ、元の
///     60pxよりは後ろ倒しして10.で得た伸長効果の一部を維持した。CI実機
///     キャプチャで隣接行差分を実測し、最大でも-10/255程度に収まって
///     いること、境目が視認できなくなったことを確認した。
/// 12. HQ「この時に戻して」+9.時点のCI実機キャプチャ画像を添付(同日、
///     21回目): 10.・11.の「"r"直上まで伸ばす」試みは、結局11.で境目を
///     解消するためにほぼ9.相当の区間幅(60px)まで戻すことになっており、
///     10.で狙っていた伸長効果はほとんど残っていなかった。添付画像を
///     MD5ハッシュで突き合わせたところ、9.(フェード開始地点60px・完了
///     地点140px、smoothstep)のCI実機キャプチャと完全一致したため、
///     フェード開始地点を90→60pxへ戻し、9.の状態(境目なし、伸長も
///     なしのシンプルな構成)にそのまま復元した。
/// 13. ヘッダー下端の明るさの谷を縦方向にぼかしてつなぎ、下の地の
///     グラデーションの横縞を微小なディザで解消(28e922d、HQ確定)。
struct V5GlowBackground: View {
    var body: some View {
        GeometryReader { geo in
            Image("V5GlowBackground")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
        }
        .allowsHitTesting(false)
    }
}

struct V5Card: View {
    let frame: CGRect
    let content: AnyView
    init(_ frame: CGRect, @ViewBuilder content: () -> some View) {
        self.frame = frame
        self.content = AnyView(content())
    }
    var body: some View {
        content
            .padding(7)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        LinearGradient(colors: [V5P.panel2, V5P.panel],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(V5P.line.opacity(0.75), lineWidth: 0.65)
            )
            .position(x: frame.midX, y: frame.midY)
    }
}

struct V5Text: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(color)
            .lineLimit(nil)
    }
}

struct V5Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.3), lineWidth: 0.5))
    }
}

/// HQ指示(2026-10-02、4回目)「国旗はUnicode絵文字ではなく画像アセットと
/// して扱ってください」。Home/イベント詳細/指標詳細/指標一覧など、国旗を
/// 表示する全画面共通の実装 — `CountryFlag.imageName(for:)`で解決した
/// Asset Catalog画像(`Resources/Assets.xcassets/FlagXX.imageset`、1:1の
/// 正方形)を`.resizable().scaledToFill()`で指定サイズいっぱいに広げてから
/// `clipShape(Circle())`で円形に切り抜く、どの国・通貨でも同一の処理。
/// 特定の国旗だけフォントサイズやオフセットを個別調整する実装(絵文字
/// ベースの旧実装で7回試して不安定だったアプローチ)は行わない。
/// 対応する画像が無い国コードは、中立的な円(国コード頭文字)にフォール
/// バックする — 存在しない国旗画像を捏造しない。
struct CountryFlagView: View {
    private let imageName: String?
    private let fallbackLabel: String
    private let diameter: CGFloat

    init(countryCode: String, diameter: CGFloat) {
        self.imageName = CountryFlag.imageName(for: countryCode)
        self.fallbackLabel = countryCode
        self.diameter = diameter
    }

    /// `pairRow`のように通貨コードから代表国を割り出して表示する場合向け。
    init(currencyCode: String, diameter: CGFloat) {
        self.imageName = CountryFlag.imageName(forCurrency: currencyCode)
        self.fallbackLabel = currencyCode
        self.diameter = diameter
    }

    var body: some View {
        Group {
            if let imageName {
                // HQ再指摘(2026-10-05、Home画面3回目)「国旗の色をもう少し
                // 鮮やかにして」: 元画像アセットの彩度・コントラストをやや
                // 持ち上げて鮮やかに見えるようにした(アセット自体の差し替え
                // ではなく表示側の調整)。
                Image(imageName)
                    .resizable()
                    .scaledToFill()
                    .saturation(1.35)
                    .contrast(1.08)
            } else {
                Circle()
                    .fill(V5P.panel2)
                    .overlay(
                        Text(fallbackLabel.prefix(2).uppercased())
                            .font(.system(size: diameter * 0.4, weight: .bold))
                            .foregroundStyle(V5P.muted)
                    )
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
    }
}

/// 通貨ペアの2通貨を重ねて表示する国旗(HQ指示 2026-10-12「値動きの
/// USD/JPYの国旗は2ついると思う、重なるように表示して」)。`EventDetailCards`
/// ・`SpeechDetailCards`の値動き(pips)表、通貨ペア1行の国旗に使う —
/// Homeの通貨ペア一覧(`HomeView.pairRow`、国旗を隣接させるだけ)とは
/// 別の見た目として新設した。背面の国旗を右下にずらして重ね、前面との
/// 境界が分かるよう前面の国旗にカード背景色の縁取りを入れる。
struct OverlappingPairFlags: View {
    let symbol: String
    var diameter: CGFloat = 13

    private var baseCurrency: String { String(symbol.prefix(3)) }
    private var quoteCurrency: String { String(symbol.suffix(3)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            CountryFlagView(currencyCode: baseCurrency, diameter: diameter)
            CountryFlagView(currencyCode: quoteCurrency, diameter: diameter)
                .overlay(Circle().stroke(SettingsCardStyle.cardFill, lineWidth: 1))
                .offset(x: diameter * 0.6, y: diameter * 0.6)
        }
        .frame(width: diameter * 1.6, height: diameter * 1.6, alignment: .topLeading)
    }
}

struct V5Button: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(height: 29)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [V5P.blue, V5P.cyan.opacity(0.85)],
                               startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 7)
            )
    }
}

struct V5BottomBar: View {
    @Binding var selected: Int

    /// 10回目の全面刷新(2026-10-04、HQより新しい参考画像が提供され
    /// 「タブはこのデザインにして」): これまでの「浮遊するカプセル」形状
    /// (下記、旧ドキュメントコメントに記録)を廃止し、画面幅いっぱいの帯
    /// (フローティングではなく左右マージン無し)+上端のうっすらした
    /// 区切り線、という新しいデザインに全面的に作り直した。
    ///
    /// 参考画像(1806×871、ホームタブ選択中)をPythonでピクセル実測した
    /// 結果(デバイス幅402pt基準、スケール402/1806≒0.2226pt/px):
    /// - 5タブは等間隔(タブセル幅361px≒80.4pt)で画面全幅に並んでおり、
    ///   左右マージンや浮遊する外枠は無い。
    /// - 上端の区切り線はごく淡い(背景RGB(0,17,38)に対しピーク
    ///   RGB(1,26,55)程度の控えめなハイライト)。
    /// - 選択中(ホーム)のアイコン色はほぼ純粋なシアン(実測コア値
    ///   RGB(0,236-238,253-255)、既存`V5P.cyan`とほぼ一致)で、アイコン・
    ///   ラベル双方の周囲に柔らかい発光(グロー)が広がっている。
    /// - 非選択(指標・カレンダー・検索・設定)のアイコン・ラベルは単色の
    ///   淡いラベンダー寄りの水色(実測RGB(115-130,160-178,214-233)、
    ///   上下グラデーションでは無く平坦な単色)で、グローは無い。
    /// - 旧実装にあった選択インジケータの下線(Capsule)は、この参考画像
    ///   には存在しない(選択状態はアイコン・ラベルの色とグローのみで
    ///   表現されている)ため削除した。
    /// - アイコン形状: ホームは塗りつぶしの家(`house.fill`、変更無し)。
    ///   指標一覧は従来の塗りつぶし棒グラフから一転して、アウトライン
    ///   (線画)の棒グラフだったため`V5BarsIcon`を`.stroke`ベースに変更
    ///   した。カレンダー・検索は従来通りアウトライン寄りの形状
    ///   (`calendar`/`magnifyingglass`)のままで大きな齟齬は無かったため
    ///   形状自体は維持している。設定の歯車は当初、旧参考画像向けに自前
    ///   描画した`V5GearIcon`(ギアの輪とギア歯を別々に塗りつぶす実装)を
    ///   そのまま流用していたが、HQ指摘(11回目、2026-10-04)「設定の歯車
    ///   マークを塗りつぶしではなく参考画像と同じにしてください」で見直す
    ///   と、この参考画像の歯車は全体が同じ太さの1本の輪郭線で描かれた
    ///   中空のアウトラインで、`V5GearIcon`の「塗りつぶした輪+塗りつぶした
    ///   歯」とは質感が異なっていた。`calendar`/`magnifyingglass`と同じく
    ///   SF Symbolsの標準アウトライングリフ`gearshape`(`.fill`を付けない
    ///   通常ウェイト)に差し替えることで、他のアウトラインアイコンと同じ
    ///   仕組みで自然に中空の輪郭線になるようにした(`V5GearIcon`自体は
    ///   旧カプセルUI向けの実装記録として残してあるが、呼び出しは無くなった)。
    /// - 縦方向の実測(区切り線を基準に、アイコン上端までの余白28px≒6.2pt、
    ///   アイコン高さ≈85px≒18.9pt、アイコン〜ラベル間21px≒4.7pt、
    ///   ラベル高さ≈40px≒8.9pt、ラベル下端〜画面最下端113px≒25.1pt)から、
    ///   帯全体の高さ(区切り線〜画面最下端)≈302px≒67.2pt→V5単位
    ///   `ptToV5(67.2)≒39.1`を算出し、`barHeight`を採用した。帯は画面下端に
    ///   フラッシュするため`bottomMargin`は無し(0)にした。
    private static let barHeight: CGFloat = 39
    /// 作成画面など、タブバーの高さを空けたい画面向け(V5単位)。
    static var barHeightV5: CGFloat { barHeight }
    /// 11回目の調整(2026-10-04、HQ「タブのアイコンと文字をもう少し下げて
    /// ください」「タブの文字をもう少しサイズを大きくしてください」):
    /// `topPadding`を6.2→11pt、`tabLabelSize`を9→11ptへそれぞれ拡大した。
    /// `barHeight`(39)に対しコンテンツ合計(新`topPadding`
    /// `ptToV5(11)≈6.4` + アイコン`ptToV5(19)≈11.1` + 間隔`ptToV5(4.7)≈2.7` +
    /// ラベル`ptToV5(11)≈6.4`)は26.6V5単位で、下側に12V5単位程度の余白が
    /// 残るため、はみ出しの心配は無い。
    private static let topPadding: CGFloat = V5P.ptToV5(11)
    private static let iconLabelGap: CGFloat = V5P.ptToV5(4.7)
    /// SF Symbolsベースのアイコン(`.font(.system(size:14,...))`で描画)と、
    /// 独自描画アイコン(`V5BarsIcon`、内部は実測済みの固定pt値)の両方を
    /// 同じ最終サイズに正規化するための比率。旧実装からそのまま踏襲している
    /// 仕組み(詳細は`tab`内コメント参照)。
    private static let tabIconSize: CGFloat = V5P.ptToV5(19)
    private static let tabIconScale: CGFloat = tabIconSize / 14
    private static let tabLabelSize: CGFloat = V5P.ptToV5(11)
    private static let selectedColor = V5P.cyan
    private static let unselectedColor = Color(red: 128.0 / 255, green: 174.0 / 255, blue: 228.0 / 255)
    private static let dividerColor = Color(red: 0.35, green: 0.62, blue: 0.92).opacity(0.3)

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Self.dividerColor).frame(height: 0.6)
            HStack(spacing: 0) {
                tab(0, "ホーム") { _ in
                    Image(systemName: "house.fill").font(.system(size: 14, weight: .semibold))
                }
                tab(1, "指標") { _ in
                    V5BarsIcon()
                }
                tab(2, "カレンダー") { _ in
                    Image(systemName: "calendar").font(.system(size: 14, weight: .semibold))
                }
                tab(3, "検索") { _ in
                    Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
                }
                tab(4, "設定") { _ in
                    Image(systemName: "gearshape").font(.system(size: 14, weight: .semibold))
                }
            }
        }
        .frame(width: V5P.W, height: Self.barHeight, alignment: .top)
        .position(x: V5P.W / 2, y: V5P.H - Self.barHeight / 2)
    }

    /// `Button`ではなく`.onTapGesture`を使っている理由(旧実装から踏襲):
    /// 実機相当のCIキャプチャで確認したところ、`Button` + `.buttonStyle(.plain)`
    /// でも選択中タブの背後にシステム既定のハイライト用カプセルが写り込んで
    /// いたため。
    /// 12回目の調整(2026-10-05、HQ「タブのグローの範囲をアイコンと名前だけに
    /// して」「今はみ出しているから」「選択して光るのはアイコンと文字だけ」):
    /// それまでアイコン側に`radius:5`+`radius:10`の二重`.shadow`、ラベル側に
    /// `radius:4`の`.shadow`を重ねていたため、ぼかしが実際のアイコン・文字の
    /// 輪郭をはるかに超えて四角く大きく滲み、区切り線や隣の「指標」タブの
    /// 領域近くまで光がはみ出して見えていた。最初に`radius:2`/`radius:1.5`
    /// へ縮小してCI実機キャプチャで検証したところ、このタブ(`V5Viewport`の
    /// レターボックス・スケール配下にあるため)では`.shadow`の`radius`値を
    /// どれだけ下げても描画結果が全く変化しない(ピクセル単位で同一)ことが
    /// 判明した — `V5Viewport`の`content().scaleEffect(scale)`配下で
    /// `.shadow`を使うと、半径の数値がスケール後の見た目のぼかし量に反映
    /// されない描画上の既知の相性問題と判断した。数値調整では解決できない
    /// ため、`.shadow`による後光(ブラー)表現自体を廃止し、選択状態は
    /// アイコン・文字自体の色(シアン)のみで表現するようにした — これなら
    /// 構造上、アイコン・文字の輪郭を一切超えてはみ出しようがない。
    @ViewBuilder func tab(_ index: Int, _ title: String, @ViewBuilder icon: (Bool) -> some View) -> some View {
        let isSelected = index == selected
        let color = isSelected ? Self.selectedColor : Self.unselectedColor
        VStack(spacing: Self.iconLabelGap) {
            icon(isSelected)
                .scaleEffect(Self.tabIconScale, anchor: .bottom)
                .frame(height: Self.tabIconSize)
                .foregroundStyle(color)
            V5JPFont.text(title, size: Self.tabLabelSize)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.top, Self.topPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            // HQ指示(2026-10-24)「タブを押しても元に戻らない」: 既に選択中の
            // タブを再タップしたとき(`selected`の値は変わらないため
            // `onChange(of: tabSelection)`等では検知できない)、
            // `TabBarReselection`で各タブのルート画面へ伝え、pathを戻す。
            if isSelected {
                TabBarReselection.shared.tappedTab = index
            }
            selected = index
        }
        // UIテストが画面内の同じ文字(ホームの「経済指標」など)と取り違えないよう、
        // タブ1つを1つの要素にまとめて目印を付ける(2026-10-09)。
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("v5Tab\(index)")
    }
}

/// 旧実装(2026-09-30〜2026-10-04、浮遊するカプセル形状)の変遷記録。
/// 2026-10-04の全面刷新(上記`V5BottomBar`冒頭コメント参照)でこの形状
/// 自体は廃止されたが、各アイコン(`V5BarsIcon`/`V5AnalysisIcon`/
/// `V5GearIcon`)のピクセル実測に基づく自前描画という成果物自体は今回も
/// (一部`.stroke`化以外は)引き継いでいるため、実装記録として残している。
///
/// 方向転換(2026-09-30、HQより3枚目の参考画像
/// `docs/projects/fx-event-analyzer/mockups/bottom-tabbar-reference-v2-capsule.png`):
    /// 「タブのデザインがダサい、画像を完全再現して」との明示指示を受け、
    /// 前回(v1画像ベースの画面幅いっぱいの帯)から、この画像通りの浮遊する
    /// カプセル(スタジアム型)に作り直した。前回「青い線はいらない」との
    /// 指示を『カプセルを囲む枠線を消せ』の意味だと解釈していたが、実際は
    /// `V5Background`が全画面に描いていた枠線(下記参照、そちらは削除済み)
    /// を指していたと判明したため、このカプセル自体は画像通りの淡い縁の
    /// 光彩(rim light)を再現している — これは「消してほしい枠線」とは別物
    /// という前提。
    ///
    /// 参考画像をピクセル実測(測定方法はSettingsViewのドキュメントコメント
    /// と同じ)した結果: カプセルは画面幅いっぱいではなく左右に余白を持って
    /// 浮遊し、上下とも完全な半円(スタジアム型、角丸半径=高さ/2)。内部の
    /// 塗りは背景とほぼ同化する程度に薄く、輪郭のみ淡く光る。この実測画像
    /// 自体は横長の単体モックアップ(実機のアスペクト比ではない)のため、
    /// 余白/角丸/選択時のグロー・アンダーラインは実測値をそのまま座標化
    /// せず、234幅のV5空間に収まる比率(既存カードの左右余白10pt=カード幅
    /// 214に揃える)で再構成している。
    ///
    /// 再調整(2026-09-30、HQ指摘「画像と全く違う、少し立体的で単調な色では
    /// ない」): 最初の実装はアイコン・文字を単色(白/シアン)で塗っていたが、
    /// 参考画像をピクセル実測し直した結果、単色ではなく上が明るく(ほぼ白〜
    /// 明るいシアン)下が暗い(青)方向の縦グラデーション(ガラス/金属的な
    /// 光沢)だと判明した(実測値の例: ホームアイコン上端≈RGB(230,247,254)
    /// →下端≈RGB(120,172,223)、選択中の下線バー上端≈RGB(1,234,251)→
    /// 下端≈RGB(0,79,162))。これを`iconGradient`/`selectedIconGradient`
    /// として反映し、アイコン・ラベル・選択インジケータ(グロー円・下線)
    /// すべてに適用した。あわせてアイコンにごく薄い落影を付け、カプセル
    /// 本体の塗りにも上下グラデーションを加えて、参考画像のガラスのような
    /// 立体感に近づけている。
    ///
    /// さらに再調整(2026-09-30、HQ指摘「アイコンのデザインが参考画像と
    /// どこが一緒か、完璧に再現して」): 参考画像を1px単位で再実測(ピクセル
    /// 明度スキャン)し、5つのアイコンをそれぞれ検証した。
    /// - ホーム/検索/設定は実測した輪郭(三角屋根+四角い胴体+ドア型の
    ///   切り欠き/円+柄/歯車リング)がSF Symbolsの`house`/`magnifyingglass`/
    ///   `gearshape`とほぼ一致しており、変更していない。
    /// - 「指標一覧」は実測の結果、3本の縦棒(幅同一・下端揃え・高さ比≈
    ///   0.40:0.68:1.0・棒間の隙間≈棒幅の半分)というシンプルな形状で、
    ///   SF Symbolsの近似では棒の比率/間隔が実測値と食い違っていたため、
    ///   `V5BarsIcon`として実測比率通りに自前描画するよう差し替えた。
    /// - 「分析」は実測の結果、山谷のあるジグザグ線の先に矢尻が付く形状
    ///   だったが、これまで使っていた`chart.xyaxis.line`はただの座標軸+
    ///   波線(矢尻なし)であり、形状として全く別物だった(単純な選択ミス)。
    ///   矢尻付きの上昇ジグザグ線を持つ`chart.line.uptrend.xyaxis`に差し
    ///   替えた — 既知の差分として、このSF Symbolには軸の短い目盛り線が
    ///   付随するが(参考画像のジグザグ矢印単体には無い)、13pt表示では
    ///   ほぼ視認できない程度のため許容した。
    ///
    /// 重大な訂正(2026-09-30、HQ指摘「ホーム/設定/分析のアイコンが全く違う、
    /// 勝手に解釈しないで。○は参考画像にあるのか確認して。色も全然違う」):
    /// 自分のCIキャプチャと参考画像を実際に並べて比較して初めて気づいた、
    /// 3つの実際の誤り。
    /// 1. アイコンの塗り: 「未選択時はアウトライン、選択時は塗りつぶし」
    ///    という切り替えは旧v1参考画像(画面幅いっぱいの帯)の仕様であり、
    ///    このv2カプセル参考画像には一切根拠がない — 参考画像のホーム/
    ///    指標一覧/検索/設定は(非選択の状態で)すべて塗りつぶしの太い
    ///    シルエットで描かれている。実際、CIキャプチャで確認すると非選択の
    ///    `house`(アウトライン版)は屋根と胴体が視覚的に分離した細い線画に
    ///    なっており、参考画像の「屋根と胴体が一体化した塗りつぶしの家」
    ///    とは似ても似つかなかった。`house.fill`/`gearshape.fill`を常時
    ///    使うよう修正した(選択状態による切り替えは色/グラデーションのみ)。
    /// 2. 選択時の丸いグロー: 参考画像を水平方向にピクセル実測すると、
    ///    アイコン中心から左右になだらかに明度が上下する連続的なグラデー
    ///    ションであり、輪郭線(縁)は存在しない。しかし実装では
    ///    `Circle().stroke(...)`で明確な円のリング線を追加していたため、
    ///    CIキャプチャでは参考画像にはっきり見えない硬い円の輪郭線が
    ///    目立っていた。このstrokeを削除し、境界の無い柔らかい
    ///    RadialGradientのみにした。
    /// 3. 色: アイコン/ラベルのグラデーション下端に、検証済みの
    ///    `V5P.blue`(既存アプリの濃いアクセント青、RGB≈(5,140,255))を
    ///    流用していたが、参考画像を複数アイコンで実測した下端の実際の
    ///    色はもっと明るく彩度の低い青(未選択≈RGB(115,164,220)、選択中
    ///    ≈RGB(0,79,162))だった。実測値に置き換えた。
    ///
    /// 4回目の訂正(2026-09-30、HQ指摘「分析のアイコンが全く違う、選択中の
    /// 色が違う、○がもう少し大きい」): 自分のCIキャプチャの「分析」アイコン
    /// を参考画像と並べて直接比較し、初めて気づいた。`chart.line.uptrend.
    /// xyaxis`はL字型の座標軸(縦線+横線)込みのグリフであり、以前「13ptでは
    /// ほぼ視認できない程度の差分」と判断していたのは誤りで、実際には軸線が
    /// はっきり見える大きさで描画され、参考画像の「軸なし、ジグザグ矢印
    /// 単体」とは輪郭が全く別物だった。参考画像をピクセル単位で線の中心線を
    /// 追跡し(谷→山→谷→矢尻という経路)、`V5AnalysisIcon`として軸なしの
    /// ジグザグ+矢尻のみを自前描画するよう差し替えた。あわせて、選択中の
    /// 色をアンダーラインバーではなく「分析」アイコン自体から直接実測し
    /// 直した結果、下端はRGB(0,79,162)ではなくRGB(0,123,241)寄りだった
    /// ため`selectedIconGradient`を訂正。グロー円も参考画像を水平実測
    /// (明度が完全に背景に戻るまでの幅)した結果、カプセル高さに対する比率
    /// が測定し直すとやや大きめだったため、直径を40→46に拡大した。
    ///
    /// 5回目の訂正(2026-09-30、HQ指摘「分析のアイコンがまだ違う」「設定の
    /// 丸が小さい」「外枠の色が違う、もう少し横に長く」): 3点同時に修正。
    /// 1. 分析アイコン: 前回のピクセル追跡が実はクロップ範囲の右端で
    ///    カプセル自体のリム光彩(円弧)を矢尻の一部と誤認しており、境界
    ///    ボックスを実際より大きく見誤っていた。明度スキャンを描画色
    ///    (輝度しきい値90〜150)で厳密にやり直し、ジグザグ線の4点
    ///    (尾→山→谷→矢尻手前の節)と矢尻自体の5頂点(凹みのある「旗」型、
    ///    矢尻背面に切り欠きがある実際の輪郭)を再測定して座標を全面的に
    ///    差し替えた。
    /// 2. 設定アイコン: 参考画像のギアを中心から8方向(0°刻み45°)に
    ///    放射状スキャンし、穴半径≈13px・歯の谷の外径≈22px・歯先の外径
    ///    ≈29pxを実測(穴:歯先比≈0.45)。`gearshape.fill`のSF Symbolは
    ///    これより明らかに小さい穴で描画されており、これがHQ指摘の原因
    ///    だったため、リング(`Circle().stroke`、内径=穴・外径=歯の谷)+
    ///    歯8枚(`RoundedRectangle`を45°間隔で放射状に回転配置)を自前
    ///    描画する`V5GearIcon`に差し替え、実測比率をそのまま反映した。
    /// 3. カプセル外枠: 選択グローの膨らみを除いた素のリムのみを実測した
    ///    ところ、色は上(明るい青、実測平均RGB≈(42,103,173))→下(暗い青、
    ///    実測平均RGB≈(16,75,146))の単純な2色グラデーションで、これまで
    ///    の実装のようなシアンを含む対称グラデーションではなかったため
    ///    実測値に置き換えた。高さについても、選択グローの膨らみを除いた
    ///    カプセル本体のみ(アイコンの無い区間)を複数箇所で実測すると
    ///    幅:高さ比≈6〜7:1で、既存実装の214:44(≈4.86:1)よりかなり細長い
    ///    と判明。この参考画像は実機比率のモックアップではなく(既存doc
    ///    コメント通り)234幅キャンバスに収まる範囲でしか再現できないため、
    ///    横幅214(既存カードの左右余白10ptに合わせた上限)は変えず、
    ///    高さを44→34に縮小して比率214:34(≈6.29:1)に近づけた。
    ///
    /// 横幅の拡張(2026-10-01、HQ指摘「外枠をもう少し横に長く」→その後
    /// 「アイコン同士の間隔は参考画像と一致させて、外枠だけホームと設定の
    /// 横にもう少し余白が欲しい」に訂正): 最初はアイコンを並べる`HStack`
    /// 自体の幅を214→224に広げてしまい、アイコン同士の間隔まで一緒に
    /// 広がってしまっていた。正しくは、アイコンの配置幅(`iconsWidth`)は
    /// 参考画像の間隔に合わせた実測値214のまま変えず、外枠(カプセルの
    /// 背景・リム)だけをそれより広い`barWidth`(224)にして、アイコン列を
    /// その中央に配置することで、ホーム・設定アイコンと外枠の間にのみ
    /// 余白(約5pt)を追加した。
    ///
    /// 縦方向の余白修正(2026-10-01、HQ指摘「アイコンの位置は固定で外枠の
    /// 上の部分が狭い、下部分と余白の間隔は統一して。選択している丸の
    /// 大きさは外枠をはみ出さないようにして」): CIキャプチャをピクセル単位
    /// で実測したところ、アイコン上端からアンダーライン下端までの実際の
    /// 描画高さがbarHeight(34)とほぼ一致しており(フォント/SF Symbolの
    /// 行送りを含む実測高さ≈33.3)、上下の余白がほぼ0になっていたと判明した
    /// (テキストの太いアイコン塊が詰まる上側がより窮屈に見える)。また
    /// 選択時のグロー円(直径46)はbarHeight(34)そのものより大きく、
    /// どう配置しても上下いずれかにはみ出さざるを得ない計算だった。
    /// 対応として、(1) `barHeight`を34→39に拡大し、中身(アイコン・
    /// ラベル・アンダーライン)の相対位置やサイズは変えずに
    /// `.frame(maxHeight:.infinity)`の自動中央寄せで生まれる余白を
    /// 上下均等に確保、(2) 選択グロー円を直径46→24に縮小して新しい
    /// barHeight内に収まるようにし、(3) 念のためアイコン列全体に
    /// `.clipShape`でカプセル形状のクリップを追加し、将来どんな値でも
    /// 外枠をはみ出さないことを保証した。
    ///
    /// HQから改めてタブバー単体の高解像度参考画像が提供され(2026-10-01、
    /// 「外枠の色やグロー円、上下の余白が参考画像と全く違う」)、この画像を
    /// ピクセル単位で実測し直した結果、前回の対応(上下均等な余白・グロー円
    /// 直径24)は実は誤りだったと判明した。実測結果(リム上端y≈386・
    /// リム下端y≈595、カプセル高さ≈209px換算):
    /// - 上下の余白は均等ではなく、上側(リムからアイコン上端)≈52px・
    ///   下側(アンダーライン下端からリム)≈5pxと、上側が圧倒的に広く
    ///   下側はほぼゼロに近い比率(≈10:1)だった。アイコン・テキスト・
    ///   アンダーラインという縦積み構成では、アイコンが一番上に来るため、
    ///   グロー円を含むコンテンツ全体の視覚的重心が自然と上寄りになり、
    ///   均等な余白にすると逆に実機と乖離することが分かった。
    /// - 選択時のグロー円の直径はカプセル高さの約0.81倍(≈170px/209px)で、
    ///   直径24(≈0.62倍)よりも一回り大きかった。
    /// - カプセルの塗り(背景)は、アイコンの無い中立領域で実測すると
    ///   (RGB≈(5,26,57)付近〜(2,16,42)付近)既存の`panel`/`panel2`に
    ///   近い値ではあるが、不透明度ブレンドに頼ると背後の要素次第で
    ///   暗くなりすぎるため、実測値を直接色として指定する形に変更した。
    /// この実測に基づき、`.frame(maxHeight:.infinity)`による自動中央寄せを
    /// やめ、`alignment:.top`+明示的な上パディングに置き換えて
    /// 「上は広く・下はほぼゼロ」という実際の配分を再現し、グロー円を
    /// 直径24→30に拡大、カプセル塗りを実測色の直接指定に変更した。
    /// 上パディングは最初6ptで試したが、CIキャプチャで実測すると上:下の
    /// 比率が約1.3:1までしか開かず、参考画像の約10:1にはまだ遠かったため、
    /// 9ptに再調整した。
    ///
    /// さらなる微調整(2026-10-01、HQ指摘「外枠の線が細い方がいい」「グロー円が
    /// 下の線(アンダーライン)まで含んだきれいな円に」「指標一覧と設定の文字の
    /// 位置が他と違う、揃えて」):
    /// 1. カプセル外枠のストローク幅を1.3→0.9に細くした。
    /// 2. グロー円をアイコン単体の背景からVStack全体(アイコン+ラベル+
    ///    アンダーライン)の背景に移し、直径30→34に拡大。これにより円が
    ///    アイコンだけでなく下のアンダーラインまで自然に内包する「きれいな
    ///    円」になった。
    /// 3. 「指標一覧」「設定」のラベルだけ他の3タブより上にずれて見える問題を
    ///    CIキャプチャで実測したところ、実際に約17px(換算約3.3pt)分高い
    ///    位置にずれていた。原因はSF Symbols(`house.fill`・`magnifyingglass`)
    ///    には明示的な`.frame()`が無く、フォントサイズ13ptでもグリフの実際の
    ///    バウンディングボックス高さが13ptちょうどにならず、自前描画アイコン
    ///    (`V5BarsIcon`・`V5GearIcon`、どちらも`.frame(height:13)`で厳密に13pt)
    ///    と食い違っていたためと判明。`icon(isSelected)`呼び出し直後に
    ///    `.frame(height:13)`を一律で追加し、5つのアイコンすべてのレイアウト上の
    ///    高さを強制的に統一することで解消した。
    ///
    /// HQ「V5 Bottom Bar 最終仕様」(2026-10-01、文字サイズ・位置の質問への回答を
    /// 受けての確定仕様)に合わせ、アイコン高さ13→14pt(SF Symbolsも
    /// フォントサイズ13→14に追従)、ラベル7→8pt・行高さを自動から10pt固定に
    /// 変更。コンテンツ高さが従来の約30.2ptから約32.2ptに伸びるため、絶対条件
    /// 「カプセル内寸40ptを超えないこと」を満たすか`padding.top`(初期値9pt)を
    /// CI実機キャプチャで実測して確認する必要がある。
    ///
    /// HQ指示(2026-10-04)「フッターの改修から入ろう、参考画像と高さを合わせて」
    /// を受け、`bottom-tabbar-reference-v2-capsule.png`を改めてPythonで座標
    /// 実測し直した(カプセル本体のみ、選択グローの膨らみや前回の高解像度
    /// 参考画像の記憶値には頼らず、リポジトリに現存するこの1枚から直接測定)。
    /// 結果: リム上端y≈392・下端y≈598(カプセル高さ≈206px)、左端x≈85・
    /// 右端x≈1450(カプセル幅≈1365px) — 幅:高さ比≈6.63:1。これは前回の
    /// 「6〜7:1」という粗い近似よりも細長い側の値で、既存のbarWidth:barHeight=
    /// 224:40(≈5.6:1)は参考画像よりかなり寸胴(高さが相対的に大きすぎる)
    /// だったと判明した。横幅224(既存カードの左右余白10ptに合わせた基準)は
    /// 変えず、比率を合わせる形で高さのみ40→34(224/6.63≈33.8)に再縮小した。
    ///
    /// あわせて、選択タブ(「分析」相当、現在は最初のタブ=ホームで代用して
    /// 実測)と非選択タブ(「ホーム」)の双方をズームして実測し直したところ、
    /// 旧ドキュメントコメントに記録されていた「上の余白:下の余白≈10:1」という
    /// 値は誤りだったと判明した(どの参考画像から得た数値か特定できず、
    /// 現存するこの1枚を直接測り直すと上≈45〜47px・下≈45〜50pxでほぼ均等
    /// 「1:1」に近い — 選択時の下線はこの下側余白の中に収まって描かれており、
    /// 下側余白自体を追加で押し広げてはいない)。この実測に基づき、`tab`内の
    /// `padding.top`も均等配分前提に作り直した(詳細は下記`tab`のコメント)。
    /// 7回目の調整(2026-10-04、HQ「次はタブにいこう。参考画像と高さ、間隔、
    /// 大きさを揃えて」): 新しいHome参考画像(852×1846、フル幅の旧スタイル
    /// タブバー)の「ホーム/指標/検索/設定」4タブ(現行に無い「分析」タブは
    /// 除外)をPythonでピクセル実測し、実機換算pt(852px=402pt換算)で現行
    /// 実装(CI実機キャプチャ、1206px=402pt、3x)と比較した。
    /// - アイコン高さ: 参考画像平均16.9pt vs 現行21.7pt(現行が約1.28倍大きい)
    /// - ラベル高さ: 参考画像平均19.0pt vs 現行11.9pt(現行が約0.6倍、かなり
    ///   小さい — 参考画像はラベルがアイコンとほぼ同等かやや大きい)
    /// 現行はアイコンに対しラベルが著しく小さい比率だったため、アイコンを
    /// 縮小・ラベルを拡大する方向で調整(`tabIconSize`/`tabLabelSize`参照)。
    ///
    /// 訂正(同日): 最初はラベルを8→13まで拡大したが、CI実機キャプチャで
    /// 確認すると「カレンダー」(5文字)だけが省略記号で「カレ...」に切れる
    /// 回帰が発生した。参考画像の英字ラベル("Indicators"等)は文字が細い
    /// ため同じ見た目の文字高さでも横幅に余裕があるが、日本語ラベルは
    /// 正方形に近い全角文字のため同じ文字高さだとずっと横幅を食う —
    /// 英字基準の文字高さをそのまま日本語に適用すると幅が破綻すると判明。
    /// CI実機キャプチャから2文字ラベル(指標/検索/設定)の実測文字幅
    /// (1文字あたり実測約19.6pt@size13)を使い、5文字の「カレンダー」が
    /// 1タブ分の幅(約77pt)に余裕を持って収まるサイズを逆算し、8→9(控えめ
    /// な拡大)に修正した。あわせて今後の回帰に備え、ラベルに`.lineLimit(1)`
    /// +`.minimumScaleFactor`を安全策として追加している(詳細は`tab`内
    /// コメント参照)。
    /// 新しいコンテンツ合計高さ(11+1+14+1+2.2=29.2)に対し、旧来の上下均等
    /// 余白(1.9pt/1.9pt、下記`padding.top`)を維持するには`barHeight`を
    /// 34→33に調整した(29.2+1.9×2=33)。
    ///
    /// 8回目の調整(2026-10-04、HQ「高さが全然違う、参考画像の方がもっと
    /// 低いから下げて。文字が大きいので小さくして」): 7回目の調整後も
    /// なおHQから見て差が大きいとの指摘。ラベルを9→7にさらに縮小(行高
    /// 14→11)し、カプセル全体も下(画面下端寄り)に移動するため
    /// `bottomMargin`を6→3に縮小した。新しいコンテンツ合計高さ
    /// (11+1+11+1+2.2=26.2)に対し上下均等余白1.9pt/1.9ptを維持する形で
    /// `barHeight`を33→30に調整した(26.2+1.9×2=30)。
    ///
    /// HQ指示(2026-10-04)「デザインは変えずに、この画像のヘッダーとタブの位置を
    /// 固定としてください」で送付された新しいHome参考画像(852×1846、フル幅の
    /// 旧スタイルタブバー)をPythonで実測。カプセル型(浮遊)と帯型(画面幅
    /// いっぱい)という形状自体が別物のため、バー上端や内部アイコン位置を
    /// そのまま突き合わせても意味がある比較にならない(実際、両方のランド
    /// マークで逆方向の差分が出て矛盾した)。形状によらず両者に共通する指標
    /// として「タブの一番下の可視コンテンツ(ラベル文字)から画面最下端まで
    /// の余白」を採用した。参考画像: ラベル文字下端y≈1770・画像全体の高さ
    /// 1846(原寸852幅、実機1206幅換算での全体高2613は実機キャプチャの2622と
    /// 0.3%差で一致 — 全体のスケールは信頼できる)→ 余白76px(原寸)→実機
    /// 換算35.9pt。現行実装(`barHeight`34・`bottomMargin`4での計算値)は
    /// ラベル下端から画面最下端まで約32.5pt相当で、3.4pt足りなかったため、
    /// その分だけ`bottomMargin`を4→6(V5単位+2 ≈ 実寸+3.4pt)に拡大し、
    /// カプセル全体を画面下端からわずかに離した。`barHeight`(カプセル自体の
    /// 縦横比)は今回の対象外のため変更していない。
    ///
    /// 8回目の調整(2026-10-04、HQ「参考画像の方がもっと低いから下げて」、
    /// `barHeight`のドキュメントコメント参照)で6→3に縮小し、カプセルを
    /// 画面下端に近づけた。
    ///
    /// (2026-10-04、10回目の全面刷新でこのカプセル形状自体を廃止したため、
    /// 上記の実装コードは削除した — 新しい実装は`V5BottomBar`冒頭の
    /// ドキュメントコメントと、その直後の`body`/`tab`を参照。)

/// 「指標一覧」タブのアイコン。棒3本・幅同一・下端揃え・高さ比
/// (0.40:0.68:1.0)・棒間の隙間(棒幅の半分)という比率自体は旧参考画像
/// (`bottom-tabbar-reference-v2-capsule.png`)の実測値をそのまま踏襲しているが
/// (塗りつぶし→アウトラインの違いを除けば同じ比率で違和感が無かったため)、
/// 塗り方自体は10回目の全面刷新(2026-10-04、`V5BottomBar`冒頭コメント参照)
/// で提供された新しい参考画像で見ると明確にアウトライン(線画)だったため、
/// `.fill`から`.stroke`に変更した。色は`.foregroundStyle(.foreground)`で
/// 呼び出し側(`tab`)が設定した色をそのまま継承する。
private struct V5BarsIcon: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 1.5) {
            bar(heightFraction: 0.40)
            bar(heightFraction: 0.68)
            bar(heightFraction: 1.0)
        }
        .frame(width: 14, height: 13, alignment: .bottom)
    }

    @ViewBuilder private func bar(heightFraction: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 0.8)
            .stroke(.foreground, lineWidth: 1.1)
            .frame(width: 3, height: 13 * heightFraction)
    }
}

/// 旧「分析」タブのアイコン。HQ指示(2026-10-03、画面構成全面更新)で
/// タブ自体が「カレンダー」に置き換わったため`V5BottomBar.body`からの
/// 呼び出しは削除し、暫定でSF Symbols `calendar`を使用している
/// (`tab(2, ...)`呼び出し側参照)。このView自体は、参考画像を
/// ピクセル単位で再現した自前描画の実装記録として残してある(削除しても
/// 挙動に影響しないが、今回の変更は番号・名称・遷移が主眼のため、
/// 価値のある実装記録を失わない形を優先した)。以下、旧ドキュメントコメント
/// (未変更): 参考画像(`bottom-tabbar-reference-v2-capsule.png`)
/// には座標軸が一切無く、山谷のあるジグザグ線の先に矢尻が付いた形状のみが
/// 描かれている。SF Symbolsの`chart.line.uptrend.xyaxis`はL字型の座標軸
/// (縦線+横線)込みのグリフのため使わず、線の中心線をピクセル単位で追跡した
/// 経路を自前描画にしている。矢尻は塗りつぶし(参考画像でも実測濃度が線
/// 本体より高い=塗りつぶしだったため)。色は`.foregroundStyle(.foreground)`
/// で呼び出し側(`tab`)が設定したグラデーションをそのまま継承する。
///
/// 座標の再実測(2026-09-30、HQ指摘「分析のアイコンがまだ違う」):
/// 前回の座標は、矢尻付近をクロップして測るときに実は視野の右端で
/// カプセル本体のリム光彩(円弧、アイコンとは無関係)を拾ってしまい、
/// 境界ボックスと矢尻の大きさを実際より大きく見誤っていた(誤:
/// 幅125px相当/矢尻が全体の約半分 → 実際は幅81px相当)。輝度しきい値
/// 90〜150で明度スキャンをやり直し、実際のグリフ境界(幅81×高さ53px、
/// アスペクト比≈1.53:1)内でジグザグ線4点と、矢尻の背面に凹みのある
/// 実際の5頂点輪郭を再追跡して座標を全面的に差し替えた。
///
/// さらに再実測(2026-09-30、HQ指摘「分析アイコンがおかしい、選択の色も
/// おかしい」): 上記の座標修正後も自分のCIキャプチャと参考画像を同じ
/// 縮尺で並べて直接比較したところ、2つの実際の誤りが見つかった。
/// 1. 線の太さ: 参考画像の線幅を谷→矢尻方向で垂直に実測すると
///    ≈13px(アイコン全体の高さ53pxに対し約25%)あり、これまでの
///    `lineWidth: h * 0.16`は明らかに細すぎた。太さ不足のせいで
///    関節が丸い「ビーズ」状に見えず、グラデーションの明暗差も
///    小さく見えて「色が違う」という指摘の一因になっていたため、
///    `h * 0.25`に太くした。
/// 2. 谷から矢尻への立ち上がり(shaftJoint): 参考画像を再度ピクセル
///    追跡すると、谷(valley)からの3本目の線分は緩やかにではなく
///    1本目の山(peak)とほぼ同じ高さまで急角度で立ち上がってから
///    矢尻に接続していた。以前の座標(y比率0.47、峰の0.32よりかなり
///    低い)はこの急な立ち上がりを反映できておらず、シルエット全体が
///    間延びして見えていたため、y比率を0.26に修正した(矢尻側の凹み
///    頂点`headNotch`/背面下端`headBottomPoint`は実測値のまま変更して
///    いないが、太い線の丸端がこの新しい接続点で矢尻の塗り部分と
///    十分重なるため、継ぎ目は視覚的に生じない)。あわせてアイコン
///    自体が他のタブアイコン(13pt前後)よりかなり小さく(高さ10.5pt)
///    描かれていたため、高さ13ptに拡大した(アスペクト比は実測値の
///    ままなので幅も20ptに拡大)。
///
/// 角の丸め(2026-09-30、HQ指摘「矢印の先の部分がまだ変」): 拡大した
/// CIキャプチャを参考画像とさらに拡大して見比べたところ、輪郭の座標
/// 自体はおおむね合っているが、矢尻が直線の`addLine`だけで結んだ鋭い
/// 多角形(宝石のような硬い角)になっており、参考画像の「角が丸い、
/// なめらかな矢印」とは質感が異なっていたと判明。最初は塗りつぶしPathと
/// 全く同じ頂点を`lineJoin: .round`で重ねてストロークする方法を試したが、
/// CIキャプチャで確認すると、fillとstrokeがそれぞれ自分のジオメトリを
/// 基準にグラデーションを別々に解決してしまい、境界に額縁のような不自然
/// な二重輪郭が出る副作用があった。塗り+丸め用ストロークの合成シルエット
/// は`.mask`側に回し、色の決定はアイコン全体を覆う1枚の`Rectangle`だけに
/// 担わせることで、単一のグラデーション基準に統一して解消している。
///
/// 矢尻の形状を全面的に再測定(2026-09-30、HQ指摘「これが一緒とは思えない、
/// 完璧に再現して」): それまでの5頂点「凧型」の輪郭は誤った形状モデルに
/// 基づいていたと判明し、6頂点(丸い本体+右下のバーブ)に差し替えたが、
/// これも次の指摘で置き換えられた。
///
/// 決定版(2026-09-30、HQから単体アイコンの高解像度参考画像が提供された
/// 「分析アイコンはこれです、完全再現してください」): これまでずっと
/// タブバー全体のモックアップ画像の小さく不鮮明な一部分(周囲の光彩や
/// カプセルのリムと重なり合い、輝度スキャンにノイズが多かった)から
/// 矢尻の形状を推測していたが、この単体高解像度画像で1px単位の行/列
/// スキャンをやり直した結果、これまでの形状モデルがすべて誤りだったと
/// 判明した。実際の構造(1254×1254pxの画像、アイコン全体のbboxは
/// およそx:409-864・y:433-745、幅455×高さ312・アスペクト比≈1.46:1):
/// - ジグザグ線: 尾(タブ)→山(peak)→谷(valley)→矢尻、の4点。各関節
///   (尾・山・谷)には線幅より一回り大きい丸い「ビーズ」が明確に存在する
///   (実測: 線幅≈42px、ビーズ直径≈76px、高さ312pxに対する比率は
///   線幅≈0.135・ビーズ直径≈0.24)。
/// - 矢尻: 単純な三角形ではなく、背面(軸に近い側)に1つの凹みがある
///   「旗」型の4頂点(上端≈(847,433)・先端≈(864,447)・下端≈(835,573)・
///   凹み≈(728,473))。以前の「丸い本体+バーブ」モデルは実在せず、
///   単に不鮮明な画像のノイズを誤読していたと分かった。
/// 塗り(ジグザグ線・3つのビーズ・矢尻の塗りと角丸めストローク)は
/// すべて1つの`ZStack`にまとめてシルエット化し、アイコン全体を覆う
/// 1枚の`Rectangle`の`.mask`に回すことで、単一のグラデーション基準に
/// 統一している(個別に`.foregroundStyle(.foreground)`を解決させると
/// 各図形が自分のジオメトリを基準にグラデーションを別々に解決し、
/// 色や境界がずれる副作用が過去に判明したため)。
///
/// 再修正(2026-09-30、HQ指摘「矢印として成り立っていない、三角と線が
/// ずれ過ぎている、丸の大きさや色味も全く違う」): 各点を高解像度画像で
/// 1px単位のwidest-row/widest-col走査により再実測し直したところ、
/// 2つの具体的な誤りが見つかった。
/// 1. ビーズ直径の実測が誤っていた(前回は線に紛れて53〜60pxと過小
///    評価していたが、正しくは尾ビーズの最大幅を直接実測すると76px
///    あった=線幅の約1.8倍)。高さ比を0.19→0.24に修正。
/// 2. `shaftJoint`(軸線の終点)を矢尻の凹み座標と混同しており、実際の
///    軸線の傾き(尾→山→谷の実測点から算出)を延長した先とは全く
///    異なる位置にあったため、線が矢尻と違う方向を向いて見えていた。
///    軸線の傾きを矢尻の輪郭(凹み〜下端の辺)まで延長した交点を
///    再計算し、shaftJointをそこに置き直した。
/// この修正を実機CIキャプチャで検証したところ、矢印としての可読性と
/// 線/矢尻の接続は解消したことを確認した(接合部を拡大しても継ぎ目や
/// ずれは見えない)。一方でビーズの直径:線幅比は実測(≈1.87)とほぼ
/// 一致(実装≈1.78、CI実測≈1.9〜2.0)しており、サイズ自体は指摘ほど
/// 大きくは外れていなかった。改めて参考画像のビーズ中心を垂直方向に
/// 色サンプリングすると、上端付近がほぼ白に近い高輝度シアン
/// (RGB≈(5,255,255))で、そこから下に向かって既存の2色グラデーション
/// (シアン→青)へ急速に遷移する「光沢球」のハイライトがあると判明した。
/// CIキャプチャを同様にサンプリングすると、ハイライトが存在せず単純な
/// 線形グラデーションのみだったため、「色味が全く違う」という指摘の
/// 主因はビーズの色相ではなく、このハイライトの欠落だったと結論した。
/// そのため、各ビーズの上側に白系`RadialGradient`のハイライトを独立した
/// レイヤーとして追加した(マスク対象には含めない。マスク対象に含めると
/// 単一グラデーション基準の原則が崩れ、過去に発生した二重輪郭と同種の
/// 副作用を招くため)。
///
/// 根本的な構造モデルの誤りが判明(2026-09-30、HQ指摘「三角と線の部分が
/// 途切れている、丸の大きさが違う、グラデーションを再現できていない、
/// 三角が綺麗な形になっていない、矢印として成り立っていない、位置も違う、
/// ピクセル単位で測り完璧に再現して」): これまでの実装はすべて「太い線
/// (stroke)+独立した円3つ+独立した矢尻ポリゴン」を`.mask`で合成する
/// というモデルに基づいていたが、参考画像をOpenCV(`cv2.findContours`)で
/// 輪郭追跡し直した結果、このモデル自体が誤りだったと判明した。実際の
/// 形状は「尾から矢尻まで続く1本の、太さが変化するリボン状の輪郭」で
/// あり、矢尻は独立した三角形ではなく、そのリボンが先端で末広がりに
/// 広がった形(片側は丸いコーナー、反対側は鋭く凹んだノッチ)に過ぎない。
/// 独立図形を輪郭だけ合わせて重ねる従来モデルでは、線の丸端と矢尻ポリゴン
/// の境界が実測シルエットとは微妙に異なる形で結合してしまい、何度座標を
/// 補正しても「継ぎ目」や「成り立っていない矢印」に見える原因になって
/// いたと考えられる。
///
/// そのため今回、以下の手順で輪郭そのものを直接実測し、モデル全体を
/// 差し替えた:
/// 1. 参考画像を輝度しきい値で二値化し、周囲のカプセル光彩リング(細い円弧、
///    アイコン本体より明るい箇所もあり誤って拾いやすい)を形態学的収縮
///    (erosion)で除去してからグリフ本体の連結成分だけを再構成
///    (morphological reconstruction)して分離。
/// 2. `cv2.findContours`でグリフ全体(ジグザグ線+3つのビーズ+矢尻)の
///    外輪郭を1本の連続した輪郭として抽出し、`cv2.approxPolyDP`で43点の
///    多角形に単純化。この43点をそのままグリフのbbox(実測455×312px、
///    アスペクト比≈1.458:1、既存の19×13pt枠≈1.462:1とほぼ一致)に対する
///    相対座標に変換し、`outline`定数としてそのままPathの頂点に採用した
///    (独立した線・円・矢尻ポリゴンを合成するのをやめ、実測シルエット
///    そのものを1つの閉多角形としてfillする方式に変更)。
/// 3. 3つのビーズの中心・直径は、形態学的オープニング(直径49pxの円形
///    カーネル)で細い線を除去して3つの独立した円塊に分離した上で、各々の
///    重心(centroid)とbboxから算出(尾≈(0.088,0.870)・山≈(0.377,0.479)・
///    谷≈(0.560,0.690)、直径比≈h×0.266)。この中心に、既存のハイライト
///    (白系`RadialGradient`)を引き続き重ねている。
/// この新しい43点の実測輪郭をPIL上で実機想定解像度(57×39px相当)で
/// レンダリングし、なめらかに矢印として繋がった形になることを確認して
/// から反映した。
///
/// 色・グラデーションの再実測(2026-10-01、HQ指摘「矢印の先部分の色が違う、
/// 参考画像はグラデーションっぽい、丸の白ハイライトは参考画像にない、
/// 淡色っぽく見える」): ビーズ部分をさらに拡大して見比べたところ、参考
/// 画像のビーズには光沢球のような白いハイライト「点」は存在せず、単に
/// 周囲と同じ色をそのまま引き継いだ、ほぼ均一な円でしかなかったと判明。
/// 前回追加した白`RadialGradient`の独立ハイライトは誤った解釈(存在しない
/// 特徴を描き足してしまっていた)だったため削除した。
/// また、グリフ内部の色を縦方向に複数地点でサンプリングし直すと
/// (しきい値>400で二値化し近傍も前景の点のみ採用): 矢尻の先端付近
/// (上端0%)は(190,251,251)とほぼ白に近い明るいシアンで、そこから急速に
/// 赤成分が失われて約30%地点で(17,246,248)の純粋な明るいシアンになり、
/// そこから下端にかけて赤成分ゼロのまま緑成分だけが(246→165)へ緩やかに
/// 減少して青みの強い色に変化していた。既存の2色線形グラデーション
/// (シアン(0,224,255)→青(0,122,241))は、この「上端が白っぽい」という
/// 特徴を欠いており、矢尻が参考画像より単調な色に見えていた原因だった。
/// そのため3色ストップの`LinearGradient`(上から順に実測値をそのまま採用)
/// に置き換えた。このグラデーションはタブバー共通の`selectedIconGradient`
/// とは別に分析アイコン専用の定数として持たせ(他アイコンは別の参考画像
/// 領域から個別較正されているため、共通定数を書き換えると影響範囲が
/// 広すぎる)、選択状態かどうかを`isSelected`として直接受け取るように
/// 変更した。
private struct V5AnalysisIcon: View {
    /// 参考画像から`cv2.findContours`+`approxPolyDP`で直接抽出した、
    /// グリフ全体(尾ビーズ→線→山ビーズ→線→谷ビーズ→線→矢尻)の外輪郭。
    /// グリフのbbox(実測455×312px)に対する相対座標(0...1)。
    private static let outline: [(CGFloat, CGFloat)] = [
        (0.9978, 0.0192), (0.9824, 0.0000), (0.9604, 0.0000), (0.7143, 0.0994),
        (0.7011, 0.1250), (0.7033, 0.1506), (0.7758, 0.2404), (0.5582, 0.5705),
        (0.5297, 0.5769), (0.4615, 0.4872), (0.4484, 0.4038), (0.4154, 0.3590),
        (0.3714, 0.3462), (0.3319, 0.3654), (0.3011, 0.4135), (0.2923, 0.4968),
        (0.1121, 0.7564), (0.0571, 0.7564), (0.0198, 0.7949), (0.0000, 0.8622),
        (0.0110, 0.9391), (0.0352, 0.9776), (0.0637, 0.9968), (0.0945, 1.0000),
        (0.1297, 0.9808), (0.1604, 0.9295), (0.1670, 0.8686), (0.3582, 0.5929),
        (0.3978, 0.5897), (0.4659, 0.6795), (0.4835, 0.7660), (0.5143, 0.8141),
        (0.5495, 0.8333), (0.6066, 0.8173), (0.6308, 0.7885), (0.6484, 0.7404),
        (0.6505, 0.6731), (0.6440, 0.6442), (0.8505, 0.3429), (0.9231, 0.4487),
        (0.9429, 0.4519), (0.9604, 0.4359), (0.9956, 0.1122),
    ]
    /// 参考画像を縦方向に実測した3色グラデーション(上端≈(190,251,251)の
    /// 白に近いシアン→30%地点≈(17,246,248)の明るいシアン→下端≈(0,165,253)
    /// の青みのシアン)。ビーズ・矢尻・線すべてが同じグラデーションを
    /// そのまま引き継ぐだけで、個別のハイライトは存在しない。
    private static let selectedGradient = LinearGradient(
        gradient: Gradient(stops: [
            .init(color: Color(red: 0.745, green: 0.984, blue: 0.984), location: 0.0),
            .init(color: Color(red: 0.067, green: 0.965, blue: 0.973), location: 0.3),
            .init(color: Color(red: 0.0, green: 0.647, blue: 0.992), location: 1.0),
        ]),
        startPoint: .top, endPoint: .bottom
    )

    let isSelected: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            let glyph = Path { path in
                path.addLines(Self.outline.map { CGPoint(x: $0.0 * w, y: $0.1 * h) })
                path.closeSubpath()
            }

            Group {
                if isSelected {
                    Rectangle().fill(Self.selectedGradient).mask(glyph)
                } else {
                    Rectangle().fill(.foreground).mask(glyph)
                }
            }
        }
        .frame(width: 19, height: 13)
    }
}

/// 「設定」タブのアイコン(2026-09-30、HQ指摘「真ん中の丸が小さいので
/// もう少し大きくして」)。参考画像のギアを中心から放射状に8方向
/// (45°刻み)実測したところ、穴半径≈13px・歯の谷の外径≈22px・歯先の
/// 外径≈29px(穴:歯先比≈0.45)と、SF Symbolsの`gearshape.fill`が描く
/// 穴よりも明らかに大きい比率だった。SF Symbolでは穴サイズを調整できない
/// ため、リング(`Circle().stroke`、内径=穴・外径=歯の谷)+歯8枚
/// (`RoundedRectangle`を45°間隔で放射状に回転配置)の自前描画に差し替え、
/// 実測比率をそのまま反映した。色は`.foregroundStyle(.foreground)`で
/// 呼び出し側(`tab`)が設定したグラデーションをそのまま継承する。
private struct V5GearIcon: View {
    private let size: CGFloat = 13
    private let outerRadius: CGFloat = 6.5
    private let ringOuterRadius: CGFloat = 4.93
    private let holeRadius: CGFloat = 2.91

    var body: some View {
        let ringWidth = ringOuterRadius - holeRadius
        let overlap = ringWidth * 0.4
        let innerEdge = ringOuterRadius - overlap
        let toothLength = outerRadius - innerEdge
        let centerDistance = (innerEdge + outerRadius) / 2

        ZStack {
            Circle()
                .stroke(.foreground, lineWidth: ringWidth)
                .frame(width: ringOuterRadius + holeRadius, height: ringOuterRadius + holeRadius)
            ForEach(0..<8, id: \.self) { i in
                RoundedRectangle(cornerRadius: 0.5)
                    .fill(.foreground)
                    .frame(width: size * 0.16, height: toothLength)
                    .offset(y: -centerDistance)
                    .rotationEffect(.degrees(Double(i) * 45))
            }
        }
        .frame(width: size, height: size)
    }
}

struct V5Header: View {
    let title: String
    let back: Bool
    /// HQ指示(2026-10-02)「タップ時にオンオフに切り替えられて」でお気に入り
    /// 星を実際にトグル可能にした。`nil`なら星を表示しない。非nilならお気に入り
    /// 状態(true=登録済み/`star.fill`、false=未登録/`star`アウトライン)を表し、
    /// タップで`onToggleFavorite`を呼ぶ。
    var isFavorite: Bool?
    var onBack: (() -> Void)?
    var onToggleFavorite: (() -> Void)?

    /// HQ「ヘッダーのタイトルサイズ統一」最終仕様(2026-10-01、3回の再調整を
    /// 経た最終値): 16pt/14pt→18pt/16pt→20pt/18pt→24pt/22ptの順でCI実機
    /// キャプチャを見ながら引き上げられた。メインタブ画面(`back == false`)
    /// は24pt Semibold、＜付き詳細画面(`back == true`)は22pt Semibold
    /// (階層差2ptは一貫して維持)。ヘッダー高さ・マージン・chevronサイズ・
    /// 間隔は今回も変更対象外のため据え置き。実寸pt値は`V5P.ptToV5`でV5単位に
    /// 変換している。
    ///
    /// HQ指示(2026-10-01、追加調整)「戻るボタン＜が小さすぎる。縦はヘッダー
    /// 文字の縦幅より少し大きいくらいに」: CI実機キャプチャで実測すると、
    /// 旧chevronSize(14pt)は実測高さ37px、detailTitleSize(22pt)の「イベント
    /// 詳細」の実測高さは63pxで、chevronがタイトルよりかなり小さく見えて
    /// いた。chevronの高さはpt数にほぼ比例する(37px/14pt≈2.64px/pt)ため、
    /// タイトル高さ(63px)より一回り大きい目安(約+10%、69px)から逆算した
    /// 26ptに変更。
    private static let headerHeight = V5P.ptToV5(44)
    private static let headerMargin = V5P.ptToV5(16)
    /// 6回目の調整(2026-10-04、HQ「他のヘッダーも同じ位置にし、同じ大きさに
    /// して」): Home画面の`homeHeader`で最終的に44ptへ統一したタイトル文字
    /// サイズに、他の全画面のヘッダー(`V5Header`)も揃えた。従来の
    /// 「メインタブ24pt/詳細22pt」という2pt階層も今回は廃止し、両方とも
    /// 44ptにしている。「過去イベント比較」のような6文字のタイトルは戻る
    /// シェブロン・星アイコンと合わせて402pt幅に収まらない可能性があるため、
    /// `.lineLimit(1)` + `.minimumScaleFactor(0.6)`を安全策として追加した
    /// (Home側で実際に省略記号の回帰が起きた教訓から、今回は事前に入れて
    /// おく)。
    // HQ指示(2026-10-13、7回目)「もう一つのヘッダーの文字サイズを26ptに
    // して」: 戻るボタンの無いメインタブ画面(指標一覧・検索・設定・
    // カレンダー等、ホームは`homeHeader`という別実装のため対象外)の
    // タイトルサイズを28→26。
    private static let mainTabTitleSize = V5P.ptToV5(26)
    // HQ指示(2026-10-13、7回目)「＜の画面の見出しの文字サイズを24pt」: 26→24。
    private static let detailTitleSize = V5P.ptToV5(24)
    // HQ指示(2026-10-13、5回目)「＜：26pt」: 30→26。
    private static let chevronSize = V5P.ptToV5(26)
    /// HQ指示(2026-10-13、5回目)「戻る：18pt」: 20→18。
    private static let backLabelSize = V5P.ptToV5(18)
    /// HQ指示(2026-10-04)「FX Event Analyzerと＜が付く画面を除くヘッダーは
    /// 文字の開始をもう少し右側にしてください」: Home(`homeHeader`、別実装)
    /// と＜付き詳細画面(`back == true`)は対象外、戻るボタンの無いメインタブ
    /// 画面(指標一覧・検索・設定・カレンダー等)のみタイトル先頭に余白を追加。
    /// CI実機キャプチャで確認しながら調整する前提の初期値として8pt。
    private static let mainTabTitleLeadingInset = V5P.ptToV5(8)

    /// HQ指示(2026-10-01、追加調整)「＜の位置はタイトルの中心線上に」
    /// 「星の位置も全て平行線で同じ位置に」。`HStack`の既定`.center`整列は
    /// 各要素自身のレイアウト高さ(SF Symbolの意匠metrics／フォントの行高)
    /// を基準に中心を取るため、要素ごとに「見た目のインク中心」とズレる。
    /// CI実機キャプチャで実測した結果、タイトル中心を基準(y=256px)に
    /// chevronがy=252px(4px上)、星がy=253px(3px上)にズレていた
    /// (実機は3x retina、402pt論理幅のためpx÷3で実寸ptに換算)。その差分
    /// だけ下に補正している。
    private static let chevronVerticalCorrection = V5P.ptToV5(4.0 / 3.0)
    private static let starVerticalCorrection = V5P.ptToV5(3.0 / 3.0)

    /// HQ指示(2026-10-04)「デザインは変えずに、この画像のヘッダーとタブの位置を
    /// 固定としてください」で送付された新しいHome参考画像(852×1846)をPythonで
    /// 実測。画像の絶対座標(status bar位置など)は作図上の余白が実機と一致する
    /// 保証がないため使わず、両画像に共通して存在する信頼できるランドマーク
    /// 「ヘッダー文字の中心」と「コンテンツ1枚目のカード上端(罫線)」の間隔
    /// (これなら作図側の上端余白の有無に影響されない)を基準にした。
    /// 参考画像: ヘッダー文字(「Event Analyzer」部分)中心y≈134、カード上端
    /// y≈193(ともに原寸852幅)→ 間隔59px → 実機1206幅換算で83.5px(=27.8pt)。
    /// 現行実装(CI実機キャプチャ`04-Home`で実測): ヘッダー「ホーム」文字
    /// 中心y≈246.5、カード上端(`HomeView`の`padding(.top, 53)`に相当)
    /// y≈319 → 間隔72.5px(=24.2pt)。差分27.8-24.2=3.6pt分、ヘッダーをさらに
    /// 上(コンテンツから離す方向)へ寄せる必要があると判明したため、
    /// `position(y:)`の40を3.6pt(=V5単位2.15)引いた37.8に変更した
    /// (`headerHeight`自体・コンテンツ側の`padding.top`は変更していない —
    /// どちらも参考画像とは別の実測・HQ既定値に基づくため)。
    ///
    /// 追加調整(2026-10-04、HQ「ヘッダーをもう少し上に上げて欲しい」):
    /// 37.8でもまだ低いとのフィードバックを受け、Home画面の`homeHeader`
    /// (`HomeView.swift`、全く同じ実測根拠を共有)と同じ量だけ追加で
    /// 3pt(V5単位1.75)引き上げ、36.1に変更した。
    ///
    /// さらに追加調整(2026-10-04、HQ「もう少し上」): `homeHeader`と同じ量
    /// だけ追加で2pt(V5単位1.16)引き上げ、34.9に変更した。
    private static let headerCenterY: CGFloat = 34.9

    /// HQ指示(2026-10-13)「＜戻るとする」「＜が付く画面は中央ぞろえにして
    /// 文字サイズを2つ小さくして」「＜戻るは水色文字で」: 戻るボタン付き
    /// 画面(`back == true`)は、タイトルを戻るボタン・星の有無に関係なく
    /// ヘッダー全幅の中央に置きたいため、タイトルと左右のコントロール
    /// (戻るボタン/星)を別レイヤー(ZStack)にした。メインタブ画面
    /// (`back == false`)は対象外のため、従来どおり左寄せのHStackのまま。
    var body: some View {
        ZStack {
            if back {
                V5JPFont.text(title, size: Self.detailTitleSize)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                HStack(spacing: 0) {
                    V5JPFont.text(title, size: Self.mainTabTitleSize)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.leading, Self.mainTabTitleLeadingInset)
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 0) {
                if back {
                    Button {
                        onBack?()
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left").font(.system(size: Self.chevronSize, weight: .semibold))
                            V5JPFont.text("戻る", size: Self.backLabelSize)
                        }
                        .foregroundStyle(V5P.cyan)
                    }
                    .buttonStyle(.plain)
                    .offset(y: Self.chevronVerticalCorrection)
                    .accessibilityIdentifier("v5HeaderBack")
                }
                Spacer(minLength: 0)
                // HQ指示(2026-10-01、3回目のヘッダー調整): アイコンのウェイトを
                // タイトルのSemiboldと揃える(以前は無指定＝regularだった)。
                // HQ指示(2026-10-02)「タップ時にオンオフに切り替えられて」:
                // `FavoritesStore`(UserDefaults永続化)と連動する実際のトグルに
                // した。バックエンドのお気に入りAPIは引き続き無いため、端末
                // ローカルの状態のみ(ログアウト/再インストールで消える)。
                if let isFavorite {
                    Button {
                        onToggleFavorite?()
                    } label: {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(V5P.yellow)
                    }
                    .buttonStyle(.plain)
                    .offset(y: Self.starVerticalCorrection)
                    .accessibilityIdentifier("v5HeaderFavoriteStar")
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: V5P.W - Self.headerMargin * 2, height: Self.headerHeight)
        .position(x: V5P.W / 2, y: Self.headerCenterY)
    }
}

// MARK: - Chart

struct V5CandleChart: View {
    var body: some View {
        Canvas { ctx, size in
            let plot = CGRect(x: 5, y: 4, width: size.width - 10, height: size.height - 15)
            for i in 0...4 {
                let y = plot.minY + plot.height * CGFloat(i) / 4
                var p = Path()
                p.move(to: CGPoint(x: plot.minX, y: y))
                p.addLine(to: CGPoint(x: plot.maxX, y: y))
                ctx.stroke(p, with: .color(.white.opacity(0.09)), lineWidth: 0.5)
            }
            for i in 0...4 {
                let x = plot.minX + plot.width * CGFloat(i) / 4
                var p = Path()
                p.move(to: CGPoint(x: x, y: plot.minY))
                p.addLine(to: CGPoint(x: x, y: plot.maxY))
                ctx.stroke(p, with: .color(.white.opacity(0.07)), lineWidth: 0.5)
            }
            let vals: [CGFloat] = [0.56,0.52,0.57,0.49,0.44,0.50,0.45,0.48,0.43,0.47,0.40,0.44,0.39,0.43,0.37,0.34,0.38,0.31,0.34,0.27,0.30,0.24,0.20,0.23]
            for i in 0..<vals.count {
                let x = plot.minX + plot.width * CGFloat(i) / CGFloat(vals.count - 1)
                let y = plot.minY + plot.height * vals[i]
                let bodyH = 4.0 + CGFloat((i * 7) % 6)
                let up = i % 3 != 0
                let wick = Path { p in
                    p.move(to: CGPoint(x: x, y: y - 5))
                    p.addLine(to: CGPoint(x: x, y: y + bodyH + 5))
                }
                ctx.stroke(wick, with: .color(up ? V5P.cyan : V5P.red), lineWidth: 0.7)
                let rect = CGRect(x: x - 1.6, y: y, width: 3.2, height: bodyH)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(up ? V5P.cyan : V5P.red))
            }
        }
        .background(V5P.bg0.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(V5P.line.opacity(0.55), lineWidth: 0.5))
    }
}

struct V5MiniBarChart: View {
    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 5) {
                ForEach([0.72,0.82,0.69,0.88,0.78,0.75], id: \.self) { h in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(LinearGradient(colors: [V5P.cyan, V5P.blue], startPoint: .top, endPoint: .bottom))
                        .frame(width: (geo.size.width - 25) / 6, height: geo.size.height * h)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}


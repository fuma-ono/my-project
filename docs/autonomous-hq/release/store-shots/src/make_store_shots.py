#!/usr/bin/env python3
"""App Store のスクリーンショット(日本語)を作る。

使い方:
    python3 make_store_shots.py <CI の画面のフォルダ(screens/)> <出力フォルダ>

- 画面はすべて CI の本物の画面(v2 は iOS f527e36、claude/video-autoedit-ios-screens 44ac367)(CI のシミュレーターで撮ったもの)をそのまま縮小して使う。
  画面の中身を描き足したり、作り物の UI を描いたりしない。
- 1 枚 = 短い見出し(+ 補足の 1 行、必要なら注記)+ 画面。色はオーナーの画面の原画(2026-12-29)と同じ:
  地の黒 #07080C・白い文字・強調の柿色 #FA7A0E。左上と右下に、原画の板(作る前の確認の板)の角の光
  (owner-glow/ = 板の (0,0)-(300,360) と (512,1286)-(852,1846) を切り出したもの。写真の札・フィルムの無い滑らかな光だけ)を広げて置く。
  画面のまわりは柿色の薄い光(原画の主ボタンの光と同じ考え)。2026-12-30 まではデザイン v4 の生成りの地だった。
- 文字は Noto Sans CJK JP(この環境での、ヒラギノ角ゴの代わり)。Mac で作り直すときはヒラギノ角ゴにしてよい。
- 出力: iPhone 6.9 インチ 1320×2868、iPad 13 インチ 2064×2752。PNG、透過なし(RGB)、sRGB のプロファイルを埋め込む。
"""
import io
import sys
from pathlib import Path

from PIL import Image, ImageCms, ImageDraw, ImageFilter, ImageFont

BG = (0x07, 0x08, 0x0C)          # 原画の地の黒
TEXT = (0xFF, 0xFF, 0xFF)        # 白
TEXT2 = (0xD2, 0xD2, 0xD3)       # 補足の白(アプリの白 82% を地の黒に重ねた色。13:1)
ACCENT = (0xFA, 0x7A, 0x0E)      # 原画の強調の柿色(地の黒の上で 7.5:1)
BEZEL = (0x1D, 0x1D, 0x22)       # 画面の縁(原画のカードの面の色)
EDGE = (0x3A, 0x3A, 0x40)        # 縁の外側の細い明るい線(原画のカードの縁)
SHADOW = (0xFF, 0x6A, 0x10)      # 画面のまわりの光(原画の主ボタンの光の色)
GLOW_DIR = Path(__file__).resolve().parent / "owner-glow"
MOCK_W = 852                     # 原画の幅(角の光は 1320 幅で原画の 1320/852 倍)
TOP_GLOW_LIFT = 150              # 左上の光を上へずらす画素(見出しの文字の後ろが明るくなりすぎないように)
TOP_GLOW_STRENGTH = 0.8

FONT_BOLD = ("/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc", 0)      # Noto Sans CJK JP Bold
FONT_REG = ("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", 0)    # Noto Sans CJK JP Regular

DEVICES = {
    "iphone69": dict(size=(1320, 2868), side=110, top=120, shot_top=700, head=104, sub=46, note=34, bottom=120, radius=0.125, bleed_w=0.82),
    "ipad13": dict(size=(2064, 2752), side=150, top=120, shot_top=760, head=118, sub=54, note=38, bottom=130, radius=0.035, bleed_w=0.80),
}

NOTE_SUB = "※日本語の会話で、端末内の音声認識に対応した端末のとき\n※画面の字幕は表示例です"
NOTE_EX = "※画面の字幕は表示例です"

NOTE_REEDIT = "※決まった言い方だけを読み取ります\n※読み取れなかった所は、画面にそのまま出します"

# (デバイス, 出力名, 画面, 見出し([] の中を柿色に), 補足, 注記, 置き方)
# 置き方: "bleed" = 画面を大きく、下の端を画像の外に出す(下が空いている画面)/ "fit" = 画面の全体を見せる(下に大事なボタン・文がある画面)
# v2(2027-01-01): 画面は iOS f527e36 の CI の画像(claude/video-autoedit-ios-screens 44ac367)。2027-01-02: iPhone 4・5・7、iPad 3・4 は
# iOS 856f863(画面のブランチ 2d817e5。文言を直した・L11)の画像で作り直した。オーナーの原画の画面・動画を編集する・AIに再編集を依頼を入れた。
# シェアするの画面は他社の印(Instagram・TikTok・YouTube)が写るので使わない(商標。REVIEW_CHECKLIST 5.2.1 の行)
FRAMES = [
    ("iphone69", "iphone69_01_select.png", "05_result_vlog_iphone.png",
     "撮った動画を、\n[選ぶだけ]で1本に", "AIが良い場面を選んで、音楽と字幕をつけます", None, "bleed"),
    ("iphone69", "iphone69_02_styles.png", "02_prepare_iphone.png",
     "仕上がりは\n[3つ]から選ぶだけ", "Vlog・SNS用（縦）・ゆったり", None, "fit"),
    ("iphone69", "iphone69_03_scenes.png", "07_scenes_iphone.png",
     "[良い場面]は、\nAIが選びます", "選んだ理由が見られて、いらない場面は外せます", None, "bleed"),
    ("iphone69", "iphone69_04_cut.png", "06_edit_trimmed_iphone.png",
     "いらない所は、\n[指で]カット", "始まりと終わりを動かすだけ。字幕・音楽も直せる", None, "fit"),
    ("iphone69", "iphone69_05_request.png", "15_reedit_typed_iphone.png",
     "直したい所は、\n[言葉]で伝える", "明るさ・字幕・音楽などの頼みを、端末の中で読む", NOTE_REEDIT, "bleed"),
    ("iphone69", "iphone69_06_subtitles.png", "09_subtitle_edit_iphone.png",
     "会話は[字幕]に。\nあとから直せる", "音声の認識は、端末の中だけで行います", NOTE_SUB, "bleed"),
    ("iphone69", "iphone69_07_music.png", "08_music_iphone.png",
     "音楽は[おまかせ]。\n雰囲気も選べる", "明るい・おだやか・エモーショナルから選べます", None, "fit"),
    ("iphone69", "iphone69_08_sns.png", "05_result_sns_iphone.png",
     "[SNS用（縦）]も、\n同じ動画から", "できあがりから、縦9:16の短い1本も作れます", None, "bleed"),
    ("iphone69", "iphone69_09_privacy.png", "01_home_iphone.png",
     "動画は[端末の外に]\n出しません", "登録なし・広告なし・透かしなし", None, "fit"),
    # 動画を編集するの 2 枚は、いちばん下の「編集を完了する」が半分に切れるので fit
    # iPad は縦の画面の下が空くので、すべて画面の全体を見せる(fit)。字幕が写る iPad の画面は無いので、字幕の枚は iPhone だけ
    ("ipad13", "ipad13_01_select.png", "05_result_landscape_ipad.png",
     "撮った動画を、\n[選ぶだけ]で1本に", "AIが良い場面を選んで、音楽と字幕をつけます", None, "fit"),
    ("ipad13", "ipad13_02_styles.png", "02_prepare_portrait_ipad.png",
     "仕上がりは\n[3つ]から選ぶだけ", "Vlog・SNS用（縦）・ゆったり", None, "fit"),
    ("ipad13", "ipad13_03_cut.png", "06_edit_portrait_ipad.png",
     "いらない所は、\n[指で]カット", "始まりと終わりを動かすだけ。字幕・音楽も直せる", None, "fit"),
    ("ipad13", "ipad13_04_request.png", "15_reedit_portrait_ipad.png",
     "直したい所は、\n[言葉]で伝える", "明るさ・字幕・音楽などの頼みを、端末の中で読む", NOTE_REEDIT, "fit"),
    ("ipad13", "ipad13_05_privacy.png", "01_home_portrait_ipad.png",
     "動画は[端末の外に]\n出しません", "登録なし・広告なし・透かしなし", None, "fit"),
    # 作る前の確認の iPad の横(02_prepare_landscape_ipad)は使わない(f527e36 ではスタイルのカードが「1本にまとめる」の下に隠れた。856f863 で直った(L12)が、
    # 作る前の確認は iPad 2 の縦の画面があるので足していない)
    ("ipad13", "ipad13_06_sample.png", "01_home_landscape_ipad.png",
     "まずは[サンプル]で\n試せます", "アプリが用意した見本の動画3本で、すぐに", None, "fit"),
]


def font(spec, size):
    return ImageFont.truetype(spec[0], size, index=spec[1])


def segments(line):
    """'あ[い]う' → [('あ', False), ('い', True), ('う', False)]"""
    out, cur, acc = [], "", False
    for ch in line:
        if ch in "[]":
            if cur:
                out.append((cur, acc))
            cur, acc = "", ch == "["
        else:
            cur += ch
    if cur:
        out.append((cur, acc))
    return out


def draw_line(d, x, y, line, f, color, accent, max_w):
    segs = segments(line)
    w = sum(d.textlength(s, font=f) for s, _ in segs)
    if w > max_w:
        raise SystemExit(f"文字が幅に入りません: {line!r} {w:.0f} > {max_w}")
    for s, is_acc in segs:
        d.text((x, y), s, font=f, fill=accent if is_acc else color)
        x += d.textlength(s, font=f)


def rounded_mask(size, r):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=r, fill=255)
    return m


def fade_mask(size, top=0, bottom=0, left=0, right=0):
    """端から内側へ、その幅だけ透明 → 不透明(アプリの PlatePiece と同じ考え)"""
    w, h = size
    m = Image.new("L", size, 255)
    px = m.load()
    for y in range(h):
        fy = 1.0
        if top and y < top:
            fy = y / top
        if bottom and y >= h - bottom:
            fy = min(fy, (h - 1 - y) / bottom)
        for x in range(w):
            fx = 1.0
            if left and x < left:
                fx = x / left
            if right and x >= w - right:
                fx = min(fx, (w - 1 - x) / right)
            px[x, y] = int(255 * max(0.0, min(fy, fx)))
    return m


def corner_glows(canvas):
    """原画の板の角の光を、左上と右下に置く(幅 1320 で原画の 1320/852 倍。iPad も同じ倍率)"""
    k = 1320 / MOCK_W
    W, H = canvas.size
    tl = Image.open(GLOW_DIR / "top_left.png").convert("RGB")
    br = Image.open(GLOW_DIR / "bottom_right.png").convert("RGB")
    # 左上は見出しの文字が重なるので、上へずらして薄く(見出しの所の地でも柿色の文字が 4.5:1 以上。check_text_ground で確かめる)
    for img, pos, fades, lift, strength in ((tl, "tl", dict(bottom=180, right=170), TOP_GLOW_LIFT, TOP_GLOW_STRENGTH),
                                            (br, "br", dict(top=280, left=200), 0, 1.0)):
        size = (round(img.width * k), round(img.height * k))
        big = img.resize(size, Image.LANCZOS)
        mask = fade_mask(size, **{n: round(v * k) for n, v in fades.items()})
        mask = mask.point(lambda v: round(v * strength))
        xy = (0, -lift) if pos == "tl" else (W - size[0], H - size[1])
        canvas.paste(big, xy, mask)


def luminance(c):
    def lin(x):
        x /= 255
        return x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4
    return 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2])


def contrast(a, b):
    la, lb = luminance(a), luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def check_text_ground(canvas, box):
    """文を書く所の地(角の光が重なる所)のいちばん明るい色の上でも、白・補足・柿色の文字が 4.5:1 以上"""
    region = canvas.crop(box)
    small = region.resize((max(1, region.width // 4), max(1, region.height // 4)), Image.BOX)
    brightest = max((small.getpixel((x, y)) for y in range(small.height) for x in range(small.width)), key=luminance)
    for name, c in (("白", TEXT), ("補足", TEXT2), ("柿色", ACCENT)):
        if contrast(c, brightest) < 4.5:
            raise SystemExit(f"{name}の文字が角の光の上で読みにくい: {contrast(c, brightest):.2f} (地 {brightest})")


def make(dev, src, head, sub, note, mode):
    p = DEVICES[dev]
    W, H = p["size"]
    canvas = Image.new("RGB", (W, H), BG)
    corner_glows(canvas)
    d = ImageDraw.Draw(canvas)
    max_w = W - 2 * p["side"]

    def text_block(y, draw):
        """見出し・補足・注記を y から書き、終わりの y を返す(draw=False なら高さを測るだけ)"""
        if draw:  # 見出しの上の柿色の短い線
            d.rounded_rectangle((p["side"], y, p["side"] + int(p["head"] * 0.9), y + int(p["head"] * 0.09)),
                                radius=6, fill=ACCENT)
        y += int(p["head"] * 0.45)
        fh = font(FONT_BOLD, p["head"])
        for line in head.split("\n"):
            if draw:
                draw_line(d, p["side"], y, line, fh, TEXT, ACCENT, max_w)
            y += int(p["head"] * 1.32)
        y += int(p["sub"] * 0.55)
        fs = font(FONT_REG, p["sub"])
        if draw:
            draw_line(d, p["side"], y, sub, fs, TEXT2, TEXT2, max_w)
        y += int(p["sub"] * 1.5)
        if note:
            fn = font(FONT_REG, p["note"])
            for line in note.split("\n"):
                if draw:
                    draw_line(d, p["side"], y, line, fn, TEXT2, TEXT2, max_w)
                y += int(p["note"] * 1.45)
        return y

    # 画面(本物のスクリーンショット)を縦横比のまま縮小して入れる
    shot = Image.open(src).convert("RGB")
    bezel = max(10, W // 90)
    gap = int(p["sub"] * 0.9)
    text_h = text_block(0, False)
    shot_top = p["shot_top"]  # 縦の画面の上の端は、同じ端末の組の中でそろえる(文が短い枚は、文を下に寄せる)
    avail_w = W - 2 * p["side"] + 40
    avail_h = H - shot_top - p["bottom"]
    if mode == "bleed":
        # 幅を大きく取り、下の端は画像の外へ(切れるのは画面の下の空いた所だけ)
        scale = (W * p["bleed_w"] - 2 * bezel) / shot.width
    else:
        scale = min((avail_w - 2 * bezel) / shot.width, (avail_h - 2 * bezel) / shot.height)
    sw, sh = round(shot.width * scale), round(shot.height * scale)
    shot = shot.resize((sw, sh), Image.LANCZOS)
    if mode == "fit" and sw > sh:
        # 横の画面: 文と画面のまとまりを、上下の真ん中に置く
        shot_top = (H - (text_h + gap + sh + 2 * bezel)) // 2 + text_h + gap
    elif mode == "fit":
        shot_top += max(0, (avail_h - sh - 2 * bezel) // 2)
    y0 = shot_top - gap - text_h
    if y0 < p["top"]:
        raise SystemExit(f"文が多すぎて画面の上に入りません: {head!r}")
    check_text_ground(canvas, (p["side"], y0, W - p["side"], y0 + text_h))
    text_block(y0, True)
    r = round(min(sw, sh) * p["radius"]) if dev == "iphone69" else round(max(sw, sh) * p["radius"])
    ox = (W - sw) // 2
    oy = shot_top + bezel

    # 画面のまわりの柿色の薄い光(地の黒の上では影が見えないため)
    sh_layer = Image.new("L", (W, H), 0)
    ImageDraw.Draw(sh_layer).rounded_rectangle(
        (ox - bezel, oy - bezel, ox + sw + bezel, oy + sh + bezel), radius=r + bezel, fill=70)
    sh_layer = sh_layer.filter(ImageFilter.GaussianBlur(bezel * 4))
    canvas.paste(Image.new("RGB", (W, H), SHADOW), (0, 0), sh_layer)
    # 縁と画面(縁の外側に細い明るい線)
    d = ImageDraw.Draw(canvas)
    d.rounded_rectangle((ox - bezel - 2, oy - bezel - 2, ox + sw + bezel + 2, oy + sh + bezel + 2), radius=r + bezel + 2, fill=EDGE)
    d.rounded_rectangle((ox - bezel, oy - bezel, ox + sw + bezel, oy + sh + bezel), radius=r + bezel, fill=BEZEL)
    canvas.paste(shot, (ox, oy), rounded_mask((sw, sh), r))
    if mode == "bleed":
        hidden = max(0, oy + sh - H) / sh
        assert hidden < 0.12, f"画面の下が切れすぎ: {hidden:.0%}"
    assert canvas.size == (W, H) and canvas.mode == "RGB"
    return canvas


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    src_dir, out_dir = Path(sys.argv[1]), Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    srgb = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
    for dev, name, src, head, sub, note, mode in FRAMES:
        im = make(dev, src_dir / src, head, sub, note, mode)
        im.save(out_dir / name, "PNG", icc_profile=srgb, optimize=True)
        print(f"{name}\t{im.size[0]}x{im.size[1]}\t{src}\t{head.replace(chr(10), '').replace('[', '').replace(']', '')}")


if __name__ == "__main__":
    main()

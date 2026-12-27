#!/usr/bin/env python3
"""App Store のスクリーンショット(日本語)を作る。

使い方:
    python3 make_store_shots.py <screens-v4 のフォルダ> <出力フォルダ>

- 画面はすべて screens-v4 の本物の画面(CI のシミュレーターで撮ったもの)をそのまま縮小して使う。
  画面の中身を描き足したり、作り物の UI を描いたりしない。
- 1 枚 = 短い見出し(+ 補足の 1 行、必要なら注記)+ 画面。色はデザイン v4(生成り #FAF7F2・柿色 #C8402A)。
- 文字は Noto Sans CJK JP(この環境での、ヒラギノ角ゴの代わり)。Mac で作り直すときはヒラギノ角ゴにしてよい。
- 出力: iPhone 6.9 インチ 1320×2868、iPad 13 インチ 2064×2752。PNG、透過なし(RGB)、sRGB のプロファイルを埋め込む。
"""
import io
import sys
from pathlib import Path

from PIL import Image, ImageCms, ImageDraw, ImageFilter, ImageFont

BG = (0xFA, 0xF7, 0xF2)          # AppBackground(生成り)
TEXT = (0x1C, 0x19, 0x17)        # TextPrimary
TEXT2 = (0x6B, 0x65, 0x60)       # TextSecondary
ACCENT = (0xC8, 0x40, 0x2A)      # AccentColor(柿色)
BEZEL = (0x1C, 0x19, 0x17)       # 画面の縁
SHADOW = (0x3A, 0x1A, 0x10)

FONT_BOLD = ("/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc", 0)      # Noto Sans CJK JP Bold
FONT_REG = ("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", 0)    # Noto Sans CJK JP Regular

DEVICES = {
    "iphone69": dict(size=(1320, 2868), side=110, top=120, shot_top=700, head=104, sub=46, note=34, bottom=120, radius=0.125, bleed_w=0.82),
    "ipad13": dict(size=(2064, 2752), side=150, top=120, shot_top=760, head=118, sub=54, note=38, bottom=130, radius=0.035, bleed_w=0.80),
}

NOTE_SUB = "※日本語の会話で、端末内の音声認識に対応した端末のとき\n※画面の字幕は表示例です"
NOTE_EX = "※画面の字幕は表示例です"

# (デバイス, 出力名, 画面, 見出し([] の中を柿色に), 補足, 注記, 置き方)
# 置き方: "bleed" = 画面を大きく、下の端を画像の外に出す(下が空いている画面)/ "fit" = 画面の全体を見せる(下に大事なボタン・文がある画面)
FRAMES = [
    ("iphone69", "iphone69_01_select.png", "05_result_vlog_iphone.png",
     "撮った動画を、\n[選ぶだけ]で1本に", "AIが良い場面を選んで、音楽と字幕をつけます", None, "bleed"),
    ("iphone69", "iphone69_02_scenes.png", "07_scenes_iphone.png",
     "[良い場面]は、\nAIが選びます", "選んだ理由が見られて、いらない場面は外せます", NOTE_EX, "bleed"),
    ("iphone69", "iphone69_03_subtitles.png", "09_subtitle_edit_iphone.png",
     "会話は[字幕]に。\nあとから直せる", "音声の認識は、端末の中だけで行います", NOTE_SUB, "bleed"),
    ("iphone69", "iphone69_04_sns.png", "05_result_sns_iphone.png",
     "[SNS用（縦）]も、\n同じ動画から", "できあがりから、縦9:16の短い1本も作れます", NOTE_EX, "bleed"),
    ("iphone69", "iphone69_05_music.png", "08_music_iphone.png",
     "音楽は[おまかせ]", "アプリが作る音楽。会話の間は小さくします", None, "bleed"),
    ("iphone69", "iphone69_06_privacy.png", "01_home_iphone.png",
     "動画は[端末の外に]\n出しません", "登録なし・広告なし・透かしなし", None, "fit"),
    ("ipad13", "ipad13_01_select.png", "05_result_portrait_ipad.png",
     "撮った動画を、\n[選ぶだけ]で1本に", "AIが良い場面を選んで、音楽と字幕をつけます", None, "bleed"),
    ("ipad13", "ipad13_02_styles.png", "02_prepare_portrait_ipad.png",
     "仕上がりは\n[3つ]から選ぶだけ", "Vlog・SNS用（縦）・ゆったり", None, "fit"),
    ("ipad13", "ipad13_03_subtitles.png", "05_result_landscape_ipad.png",
     "会話は[字幕]に。\nあとから直せる", "音声の認識は、端末の中だけで行います", NOTE_SUB, "fit"),
    ("ipad13", "ipad13_04_privacy.png", "01_home_portrait_ipad.png",
     "動画は[端末の外に]\n出しません", "登録なし・広告なし・透かしなし", None, "fit"),
    ("ipad13", "ipad13_05_sample.png", "01_home_landscape_ipad.png",
     "まずは[サンプル]で\n試せます", "アプリが描いた見本の動画3本で、すぐに", None, "fit"),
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


def make(dev, src, head, sub, note, mode):
    p = DEVICES[dev]
    W, H = p["size"]
    canvas = Image.new("RGB", (W, H), BG)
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
    text_block(y0, True)
    r = round(min(sw, sh) * p["radius"]) if dev == "iphone69" else round(max(sw, sh) * p["radius"])
    ox = (W - sw) // 2
    oy = shot_top + bezel

    # 影
    sh_layer = Image.new("L", (W, H), 0)
    ImageDraw.Draw(sh_layer).rounded_rectangle(
        (ox - bezel, oy - bezel + bezel * 2, ox + sw + bezel, oy + sh + bezel + bezel * 2), radius=r + bezel, fill=60)
    sh_layer = sh_layer.filter(ImageFilter.GaussianBlur(bezel * 3))
    canvas.paste(Image.new("RGB", (W, H), SHADOW), (0, 0), sh_layer)
    # 縁と画面
    d = ImageDraw.Draw(canvas)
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

"""アプリのアイコンを描く(オリジナルの図形だけ。外部の素材・フォントは使わない)。

使い方: python3 tools/make_icon.py   (ios/ で実行。Pillow が必要)
出力: App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png(1024×1024、透明なし。App Store の条件)
図柄: 夕焼け色のグラデーションの上に、白いフィルムのコマ 3 枚と、編集を表す小さな星(きらめき)
"""
import math
import os

from PIL import Image, ImageDraw, ImageFilter

S = 1024
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "App", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")


def lerp(a, b, t):
    return tuple(int(round(x + (y - x) * t)) for x, y in zip(a, b))


def main():
    img = Image.new("RGB", (S, S))
    top, mid, bottom = (255, 138, 76), (233, 78, 119), (92, 61, 176)
    px = img.load()
    for y in range(S):
        for x in range(S):
            t = (0.75 * y + 0.25 * x) / S
            c = lerp(top, mid, t / 0.55) if t < 0.55 else lerp(mid, bottom, (t - 0.55) / 0.45)
            px[x, y] = c
    # やわらかい光
    glow = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow).ellipse((120, 60, 700, 560), fill=90)
    glow = glow.filter(ImageFilter.GaussianBlur(120))
    img = Image.composite(Image.new("RGB", (S, S), (255, 236, 200)), img, glow)

    d = ImageDraw.Draw(img)
    # フィルムのコマ 3 枚(少しずつ傾けて重ねる)
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    for k, ang in enumerate((-14, -4, 8)):
        frame = Image.new("RGBA", (520, 380), (0, 0, 0, 0))
        fd = ImageDraw.Draw(frame)
        fd.rounded_rectangle((0, 0, 519, 379), radius=44, fill=(255, 255, 255, 235 - 25 * (2 - k)))
        fd.rounded_rectangle((44, 70, 475, 309), radius=24, fill=(255, 255, 255, 0))
        for i in range(6):                          # 送り穴
            x = 52 + i * 74
            fd.rounded_rectangle((x, 20, x + 40, 48), radius=8, fill=(255, 255, 255, 0))
            fd.rounded_rectangle((x, 331, x + 40, 359), radius=8, fill=(255, 255, 255, 0))
        if k == 2:                                  # 一番上のコマに再生の三角
            fd.polygon([(220, 130), (220, 250), (322, 190)], fill=(255, 255, 255, 255))
        fr = frame.rotate(ang, resample=Image.BICUBIC, expand=True)
        layer.alpha_composite(fr, (S // 2 - fr.width // 2 + (k - 1) * 30, S // 2 - fr.height // 2 + 40 - k * 30))
    shadow = layer.split()[3].filter(ImageFilter.GaussianBlur(18)).point(lambda v: v * 0.35)
    img.paste((60, 20, 80), (0, 14), shadow)
    img.paste(layer, (0, 0), layer)

    def star(cx, cy, r, w=0.28):
        pts = []
        for i in range(8):
            a = math.pi / 4 * i - math.pi / 2
            rr = r if i % 2 == 0 else r * w
            pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
        d.polygon(pts, fill=(255, 255, 255))

    star(790, 230, 110)
    star(880, 380, 48)
    star(680, 150, 36)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    img.save(OUT, optimize=True)
    print(OUT, img.size, img.mode)


if __name__ == "__main__":
    main()

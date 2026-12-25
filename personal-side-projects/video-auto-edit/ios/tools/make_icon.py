"""アプリのアイコンを書き出す(オリジナルの図形だけ。外部の素材・フォントは使わない)。

使い方: python3 tools/make_icon.py   (ios/ で実行。cairosvg と Pillow が必要。CI では使わない)
入力: tools/AppIcon.svg(1024×1024)
出力: App/Assets.xcassets/AppIcon.appiconset/AppIcon-<大きさ>.png(20〜1024 の 13 枚。透明なし・sRGB)。
小さい大きさも 1024 を縮めずに SVG から直接描く(線がつぶれにくい)。
図柄(2026-12-25 v5): 柿色のグラデーションに、撮った動画のコマ 3 枚(前の 1 枚は夕暮れの絵)を、
フィルムの帯で 1 本に束ねる。再生の三角は使わない(小さな大きさで有名な動画アプリの印に見えないように)
"""
import io
import os

import cairosvg
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SVG = os.path.join(HERE, "AppIcon.svg")
OUT = os.path.join(HERE, "..", "App", "Assets.xcassets", "AppIcon.appiconset")
SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]


def main():
    svg = open(SVG, "rb").read()
    for s in SIZES:
        png = cairosvg.svg2png(bytestring=svg, output_width=s, output_height=s)
        im = Image.open(io.BytesIO(png)).convert("RGBA")
        flat = Image.new("RGB", im.size, (255, 255, 255))
        flat.paste(im, mask=im.split()[3])
        flat.save(os.path.join(OUT, f"AppIcon-{s}.png"), optimize=True)
        print("wrote", s)


if __name__ == "__main__":
    main()

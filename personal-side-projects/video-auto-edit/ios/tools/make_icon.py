"""アプリのアイコンを、オーナーの原画(tools/icon-source/AppIcon-owner-original.png)から書き出す。

使い方: python3 tools/make_icon.py   (ios/ で実行。Pillow が必要。CI では使わない)
2026-12-29: アイコンはオーナーの原画をそのまま使う(「アイコンはこれにしてください ピクセル単位で再現すること」)。
描き直し・色の変更・レタッチ・シャープ・組み替えはしない。この台本がするのは次の 2 つだけ:
  1. 原画から、角丸の板(タイル)の内側の正方形を整数の画素で切り出す(CROP。決め方は下)
  2. 切り出しを大きさごとに 1 回だけ Lanczos で縮める(1024 だけは 935 → 1024 に少し広げる)
出力(透明なし・RGB・sRGB チャンク付き。画素の値は原画の sRGB のまま):
  - App/Assets.xcassets/AppIcon.appiconset/AppIcon-<大きさ>.png(20〜1024 の 13 枚。Contents.json の 18 の枠が使う)
  - App/Assets.xcassets/BrandMark.imageset/BrandMark-<64|128|192>.png(アプリの中の印。64pt の 1x/2x/3x)

CROP の決め方(数値は docs/autonomous-hq/IOS_APP.md と /mnt/project-files/vae-eval/icon-owner/crop-box.txt):
原画は暗い地の真ん中に角丸の板がある(板の外の縁 x 134.5〜1112.5・y 127.5〜1118.5、角の半径 約 26.7%)。
iOS はアイコンに自分の角丸(連続曲率、1024 の上で半径 22.37%)をかけるので、原画をそのまま使うと「アイコンの中にアイコン」になる。
板の角の丸みが iOS より大きいので、板いっぱいに切ると iOS の角の内側に外の地が出る。そこで、
iOS の角丸を切り出しにかけたとき、角の内側がすべて板の縁の明るい線(約 6px)より内側に入る、いちばん大きな正方形を選んだ
(板の外の縁から 8px 内側。外の地も縁の線も見えない)。
"""
import hashlib
import os
import sys

from PIL import Image, PngImagePlugin

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = os.path.join(HERE, "icon-source", "AppIcon-owner-original.png")
SOURCE_SHA256 = "3a241b080e427f560969924acbe4b3fb32f492aec7ffa792cbf442133836f2c6"
# (左, 上, 右, 下) 右・下は含まない。935×935
CROP = (157, 154, 1092, 1089)
ASSETS = os.path.join(HERE, "..", "App", "Assets.xcassets")
ICON_OUT = os.path.join(ASSETS, "AppIcon.appiconset")
MARK_OUT = os.path.join(ASSETS, "BrandMark.imageset")
ICON_SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]
MARK_SIZES = [64, 128, 192]


def load_crop(path=SOURCE):
    data = open(path, "rb").read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != SOURCE_SHA256:
        sys.exit(f"原画の sha256 が違う: {digest}")
    im = Image.open(path)
    if im.mode != "RGB" or im.size != (1254, 1254):
        sys.exit(f"原画の形が違う: {im.mode} {im.size}")
    crop = im.crop(CROP)
    assert crop.size == (935, 935)
    return crop


def export(crop, size):
    """切り出しを 1 回だけ Lanczos で size×size にする(ほかの加工はしない)"""
    return crop.resize((size, size), Image.Resampling.LANCZOS)


def save(im, path):
    info = PngImagePlugin.PngInfo()
    info.add(b"sRGB", b"\x00")  # 原画と同じ sRGB(知覚的)の印。画素の値は変えない
    im.save(path, pnginfo=info, optimize=True)


def main():
    crop = load_crop()
    for s in ICON_SIZES:
        save(export(crop, s), os.path.join(ICON_OUT, f"AppIcon-{s}.png"))
        print("wrote AppIcon", s)
    os.makedirs(MARK_OUT, exist_ok=True)
    for s in MARK_SIZES:
        save(export(crop, s), os.path.join(MARK_OUT, f"BrandMark-{s}.png"))
        print("wrote BrandMark", s)


if __name__ == "__main__":
    main()

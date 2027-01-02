"""ホーム・作る前の確認・処理中の画面の絵を、オーナーの画面の原画(tools/owner-mocks/*.png)から切り出す。

2026-12-31: できあがり(Result-owner-mock-v2.png、850×1850。「05の画像は1枚目をピクセル単位で再現して」)の板も同じ作り方で足した。
同じ日: 「動画を編集する」(EditA-owner-mock.jpeg、644×1199。「これも再現して」)の上の帯と下の板(EDIT_PIECES)も足した。
使い方: python3 tools/owner_screens.py   (ios/ で実行。Pillow・numpy・scipy が必要。CI では使わない)
2026-12-29: オーナーの指示「ホーム画面はこちらをピクセル単位で再現してください」「02＿prepareの画像は添付の画像をピクセル単位で再現してください」
「04の画像は…ピクセル単位で再現してください」。原画は 852×1847(ホーム)・852×1846(ほか 2 枚)。iPhone 6.9 インチ(440pt 幅)で
1pt = 852/440 = 1.936 画素。

この台本がすること(描き直し・色の変更・レタッチはしない):
  1. 背景の板(Plate): 原画をそのまま使い、アプリが自分で描く部品(文字・ボタン・カード・状態の表示・ホームの印など)の下になる
     四角だけを、まわりの画素からなめらかにつないで埋める(ラプラス方程式の解 = 縁の色の調和な補間)。埋めた所は、
     6.9 インチではいつもアプリの部品の下に隠れる(部品をずらして置くときに、原画の文字が二重に見えないようにするため)。
     絵(写真の札・フィルム・光の帯)はそのまま。大きさは原画のまま(縮めも広げもしない)、JPEG(品質 92、色の間引きなし)
  2. サンプルの絵(作る前の確認の「選択した動画」の札・3 つのスタイルの写真): 原画の四角を整数の画素で切り出すだけ。
     スタイルの写真の右上の選んだ印(チェック・丸)の下だけは 1. と同じに埋める(印はアプリが選んだカードに合わせて描き、
     どのカードでも印がその場所にあって隠れるため)
出力: App/Assets.xcassets/Owner*.imageset/*.jpg
"""
import hashlib
import json
import os

import numpy as np
from PIL import Image
from scipy.sparse import lil_matrix
from scipy.sparse.linalg import spsolve

HERE = os.path.dirname(os.path.abspath(__file__))
MOCKS = os.path.join(HERE, "owner-mocks")
ASSETS = os.path.join(HERE, "..", "App", "Assets.xcassets")
SHA256 = {
    "Home-owner-mock.png": "9b0c59d91844f1fb7bc1219b0afbef16e2fe25625ed6ba9005ee12c35ff203aa",
    "Prepare-owner-mock.png": "7cd664594ef22796f11386b4d3d7ea0d91f46efcf371dfba8ba8bdb68399f5f2",
    "Working-owner-mock.png": "42a866f875c7ff912389405e5882e6be595c93d69a46f8668577bf7fdd3a65f3",
    "Result-owner-mock-v2.png": "4522865b714f7815c964d640c4a745f30e683867775b057aefa128c7d421c06f",
    "EditB-owner-mock.jpeg": "97c97ea182badaf0e1f7b1b2b005ff55769d4bb4298a865d49926fb14e7aa71e",
    "Reedit-owner-mock.png": "077cff66fd10993c656aa17d412fe23b44614558793bed3038a7c204d0d385b8",
    "EditA-owner-mock.jpeg": "3e70cbc2dd8abe2d1a0a486570917d91b34c233c4f1ed5699316b34b4902208b",
}
# 原画のファイル名(画面 → ファイル)。できあがりは 2026-12-31 の 1 枚目(850×1850。ほかの 3 枚は 852 幅)
FILES = {"Home": "Home-owner-mock.png", "Prepare": "Prepare-owner-mock.png", "Working": "Working-owner-mock.png",
         "Result": "Result-owner-mock-v2.png",
         # 2026-12-31「これも再現して」(シェアする、644×1193 の JPEG。6.9 インチより縦が短い)・「それも作って」(AIに再編集を依頼、851×1847)
         "Share": "EditB-owner-mock.jpeg", "Reedit": "Reedit-owner-mock.png",
         # 同じ日「これも再現して」(動画を編集する、644×1199 の JPEG。6.9 インチより縦が短い)
         "Edit": "EditA-owner-mock.jpeg"}

# アプリが描く部品の下になる四角(原画の画素。(左, 上, 右, 下)、右・下は含まない)
HOLES = {
    "Home": [
        (100, 32, 190, 82), (600, 32, 790, 82),          # 状態の表示(時計・電波・電池。OS が描く)
        (46, 134, 157, 246),                             # 左上の印(BrandMark = アプリアイコンの原画)
        (170, 165, 360, 224),                            # 「Clipwrap」
        (720, 130, 820, 230),                            # 「このアプリについて」の丸
        (64, 1020, 688, 1206),                           # 見出し 2 行
        (64, 1228, 786, 1277),                           # 見出しの下の文
        (8, 1322, 795, 1566), (795, 1378, 818, 1566),    # 「動画を選ぶ」(まわりの光も。右上の光の帯の細い線は残す)
        (294, 1552, 558, 1620),                          # 「サンプルで試す」と下線
        (178, 1668, 688, 1722),                          # 鍵と「端末の中だけで処理・登録なし・無料」
        (266, 1808, 586, 1836),                          # ホームの印(OS が描く)
    ],
    "Prepare": [
        (100, 36, 182, 84), (592, 36, 784, 84),
        (28, 110, 136, 218),                             # 戻るの丸(アプリが描く)
        (40, 240, 520, 326),                             # 「サンプルで試す」
        (40, 338, 458, 428),                             # 2 行の説明
        (28, 834, 246, 882),                             # 「選択した動画」
        (26, 882, 826, 1048),                            # 選択した動画のカード
        (28, 1084, 302, 1130),                           # 「仕上がりスタイル」
        (24, 1130, 830, 1430),                           # スタイルのカード 3 つ(選んだカードの光も)
        (28, 1448, 828, 1556),                           # 詳細設定の行
        (10, 1558, 842, 1716),                           # 「1本にまとめる」(まわりの光も)
        (170, 1712, 682, 1754),                          # 鍵と「作成中はアプリを開いたままにしてください」
        (266, 1810, 588, 1838),
    ],
    "Working": [
        (110, 36, 196, 84), (596, 36, 786, 84),
        (128, 895, 732, 994),                            # 「1本にまとめています」(文字の下の影も)
        (232, 994, 618, 1044),                           # 「動画を見ています (1/3)」
        (0, 1000, 800, 1172),                            # 進み具合の帯(光も)
        (178, 1478, 672, 1580),                          # 「アプリを閉じると止まります」
        (262, 1596, 590, 1710),                          # 「中止」
        (264, 1812, 586, 1840),
    ],
    # 2026-12-31「05の画像は1枚目をピクセル単位で再現して」。動画・文字・ボタン・行・ヒントのカードはアプリが描く
    "Result": [
        (100, 35, 215, 90), (585, 35, 790, 90),          # 状態の表示(OS が描く)
        (35, 125, 95, 195),                              # 戻る「‹」
        (325, 128, 520, 190),                            # 「できあがり」
        (740, 125, 810, 195),                            # ホームの印
        (12, 214, 838, 666),                             # 動画のカード(再生の丸・長さの札も)
        (50, 696, 800, 814),                             # チェックと「動画の作成が完了しました！」・下の文
        (0, 815, 515, 1012),                             # 「写真に保存」(まわりの柿色の光も)
        (508, 838, 832, 970),                            # 「編集する」
        (22, 1020, 300, 1064),                           # 「他の操作もできます」
        (22, 1070, 828, 1215), (22, 1224, 828, 1369), (22, 1378, 828, 1523),   # 3 つの行
        (22, 1548, 828, 1662),                           # ヒントのカード
        (262, 1814, 590, 1842),                          # ホームの印(OS が描く)
    ],
    # 2026-12-31「これも再現して」。原画は 644 幅(6.9 インチで 1pt = 1.464 画素)。動画・文字・ボタン・行はアプリが描く
    "Share": [
        (85, 22, 150, 58), (465, 22, 600, 58),           # 状態の表示(OS が描く)
        (28, 76, 66, 122),                               # 戻る「‹」
        (258, 80, 388, 116),                             # 「シェアする」
        (568, 74, 618, 122),                             # ホームの印
        (10, 126, 632, 440),                             # 動画のカード(再生の丸・長さの札も)
        (112, 448, 532, 534),                            # チェックと「動画の準備ができました！」・下の文
        (0, 538, 644, 650),                              # 「写真に保存」(まわりの柿色の光も)
        (18, 658, 206, 694),                             # 「他の方法でシェア」
        (18, 694, 628, 1070),                            # 4 つの行(Instagram・TikTok・YouTube・その他のアプリ)
        (70, 1086, 574, 1167),                           # 「ホームに戻る」
        (222, 1176, 420, 1191),                          # ホームの印(OS が描く)
    ],
    # 2026-12-31「それも作って」。原画は 851 幅(1pt = 1.934 画素)
    "Reedit": [
        (105, 28, 205, 80), (585, 28, 770, 80),          # 状態の表示(OS が描く)
        (36, 118, 88, 182),                              # 戻る「‹」
        (278, 122, 574, 178),                            # 「AIに再編集を依頼」
        (10, 198, 842, 648),                             # 動画のカード(再生の丸も)
        (18, 648, 832, 768),                             # 選択中の動画のカード
        (20, 792, 404, 844),                             # 「仕上がりスタイルを選択」と柿色の棒
        (20, 842, 832, 1146),                            # スタイルのカード 3 つ(選んだカードの光・チェックも)
        (20, 1182, 600, 1234),                           # 「修正したい内容を教えてください（任意）」
        (20, 1234, 832, 1438),                           # 文の欄
        (716, 1434, 826, 1472),                          # 「0 / 200」
        (0, 1498, 851, 1664),                            # 「再編集を依頼する」(まわりの光も)
        (116, 1652, 724, 1702),                          # 「AIが最適な編集を行い、別の動画として作成します」
        (262, 1806, 590, 1836),                          # ホームの印(OS が描く)
    ],
}

# 2026-12-31「これも再現して」: 「動画を編集する」(EditA-owner-mock.jpeg、644×1199。ほかの原画より縦が短い)。
# 動画・帯・切り取り・再生の行・BGM の行・ボタンはアプリが描く。背景の絵は上の帯(0〜150 の行: 左上のフィルム)と
# 下(1022〜1199 の行: 左下の光・右下のフィルム・ボタンのまわりの弱い光)だけで、間は原画の地の色(#090909)の無地
EDIT_PIECES = {"OwnerEditTopPlate": (0, 150), "OwnerEditBottomPlate": (1022, 1199)}
EDIT_HOLES = [
    (92, 34, 158, 66), (466, 34, 610, 66),           # 状態の表示(OS が描く)
    (34, 90, 68, 136),                               # 戻る「‹」
    (230, 94, 422, 132),                             # 「動画を編集する」
    (504, 84, 628, 142),                             # 「リセット」のガラス
]
# 「編集を完了する」のカプセル(縁の 3 画素の外まで)。右下のフィルムがボタンの右の端の後ろまであるので、四角ではなくカプセルの形で埋める
EDIT_CAPSULES = [(31, 1055, 619, 1138)]

# サンプルの絵(作る前の確認)。(左, 上, 右, 下) と、埋める丸 (中心 x, 中心 y, 半径)(原画の画素)
CROPS = {
    "OwnerSampleThumb": ((64, 908, 209, 1021), []),
    "OwnerStyleVlog": ((60, 1163, 268, 1292), [(249, 1180, 25)]),
    "OwnerStyleSNS": ((342, 1161, 476, 1290), []),
    "OwnerStyleYuttari": ((591, 1161, 797, 1292), [(781, 1178, 23)]),
}
# ほかの原画から切り出す絵(画面 → 名前 → (四角, 埋める丸))。
# シェアする: 3 つのサービスの印(公式の素材の置き場にこの環境から届かないので、オーナーの原画の印をそのまま切り出す。
# 形・色は変えない。IOS_APP.md と提出の確認表に、公式の素材に差し替える条件を書いた)。
# AIに再編集を依頼: 3 つのスタイルの写真(左のカード(原画ではシネマ風、今はゆったり)の右上のチェックの下だけ埋める)と、選択中の動画の印の四角
EXTRA_CROPS = {
    "Share": {
        "OwnerLogoInstagram": ((54, 716, 113, 775), []),
        "OwnerLogoTikTok": ((54, 807, 113, 866), []),
        "OwnerLogoYouTube": ((53, 905, 116, 954), []),
    },
    "Reedit": {
        "OwnerReeditCinema": ((45, 869, 275, 1000), [(263, 878, 30)]),
        "OwnerReeditNatural": ((316, 869, 534, 1000), []),
        "OwnerReeditEnergetic": ((575, 869, 806, 1000), []),
        "OwnerReeditFilmTile": ((56, 669, 134, 745), []),
    },
}


def load(name):
    path = os.path.join(MOCKS, name)
    data = open(path, "rb").read()
    got = hashlib.sha256(data).hexdigest()
    if got != SHA256[name]:
        raise SystemExit(f"{name} の sha256 が違う: {got}")
    return np.asarray(Image.open(path).convert("RGB")).astype(np.float64)


def harmonic_fill(img, mask):
    """mask(True = 埋める)の画素を、縁の画素からラプラス方程式で埋める(各色ごと)"""
    h, w, _ = img.shape
    ys, xs = np.nonzero(mask)
    index = -np.ones((h, w), dtype=np.int64)
    index[ys, xs] = np.arange(len(ys))
    n = len(ys)
    A = lil_matrix((n, n))
    B = np.zeros((n, 3))
    for k, (y, x) in enumerate(zip(ys, xs)):
        count = 0
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            yy, xx = y + dy, x + dx
            if not (0 <= yy < h and 0 <= xx < w):
                continue
            count += 1
            j = index[yy, xx]
            if j >= 0:
                A[k, j] = -1
            else:
                B[k] += img[yy, xx]
        A[k, k] = count
    A = A.tocsr()
    out = img.copy()
    for c in range(3):
        out[ys, xs, c] = spsolve(A, B[:, c])
    return out


def fill_regions(img, rects=(), circles=(), capsules=()):
    """四角・丸・カプセルごとに埋める(一度に解くと大きすぎるので、つながった塊ごとに)"""
    from scipy.ndimage import label
    h, w, _ = img.shape
    mask = np.zeros((h, w), dtype=bool)
    for x0, y0, x1, y1 in rects:
        mask[max(0, y0):min(h, y1), max(0, x0):min(w, x1)] = True
    yy, xx = np.mgrid[0:h, 0:w]
    for cx, cy, r in circles:
        mask |= (xx - cx) ** 2 + (yy - cy) ** 2 <= r * r
    for x0, y0, x1, y1 in capsules:
        r = (y1 - y0) / 2
        cy = (y0 + y1) / 2
        inner = (xx >= x0 + r) & (xx <= x1 - r) & (yy >= y0) & (yy < y1)
        left = (xx - (x0 + r)) ** 2 + (yy - cy) ** 2 <= r * r
        right = (xx - (x1 - r)) ** 2 + (yy - cy) ** 2 <= r * r
        mask |= inner | left | right
    labels, count = label(mask)
    out = img
    for i in range(1, count + 1):
        part = labels == i
        sl_y, sl_x = np.nonzero(part)
        y0, y1, x0, x1 = sl_y.min() - 1, sl_y.max() + 2, sl_x.min() - 1, sl_x.max() + 2
        y0, x0 = max(0, y0), max(0, x0)
        y1, x1 = min(h, y1), min(w, x1)
        sub = out[y0:y1, x0:x1].copy()
        filled = harmonic_fill(sub, part[y0:y1, x0:x1])
        out = out.copy()
        out[y0:y1, x0:x1] = filled
    return out, mask


def write_imageset(name, image):
    folder = os.path.join(ASSETS, f"{name}.imageset")
    os.makedirs(folder, exist_ok=True)
    for f in os.listdir(folder):
        os.remove(os.path.join(folder, f))
    file = f"{name}.jpg"
    Image.fromarray(np.clip(np.rint(image), 0, 255).astype(np.uint8)).save(
        os.path.join(folder, file), quality=92, subsampling=0, optimize=True)
    contents = {"images": [{"filename": file, "idiom": "universal"}],
                "info": {"author": "xcode", "version": 1}}
    with open(os.path.join(folder, "Contents.json"), "w") as fp:
        json.dump(contents, fp, indent=2)
        fp.write("\n")
    print(name, image.shape[1], "x", image.shape[0], os.path.getsize(os.path.join(folder, file)), "bytes")


def main():
    for screen in ("Home", "Prepare", "Working", "Result", "Share", "Reedit"):
        img = load(FILES[screen])
        plate, mask = fill_regions(img, HOLES[screen])
        write_imageset(f"Owner{screen}Plate", plate)
        print(f"  埋めた画素 {int(mask.sum())}({mask.mean() * 100:.1f}%)")
    edit = load(FILES["Edit"])
    plate, mask = fill_regions(edit, EDIT_HOLES, capsules=EDIT_CAPSULES)
    for name, (y0, y1) in EDIT_PIECES.items():
        write_imageset(name, plate[y0:y1])
        print(f"  埋めた画素 {int(mask[y0:y1].sum())}({mask[y0:y1].mean() * 100:.1f}%)")
    prep = load(FILES["Prepare"])
    for name, ((x0, y0, x1, y1), circles) in CROPS.items():
        img = prep[y0:y1, x0:x1].copy()
        if circles:
            # 写真の四角の中だけで埋める(外のカードの縁・柿色の枠の色を混ぜない)
            img, _ = fill_regions(img, circles=[(cx - x0, cy - y0, r) for cx, cy, r in circles])
        write_imageset(name, img)
    for screen, crops in EXTRA_CROPS.items():
        src = load(FILES[screen])
        for name, ((x0, y0, x1, y1), circles) in crops.items():
            img = src[y0:y1, x0:x1].copy()
            if circles:
                img, _ = fill_regions(img, circles=[(cx - x0, cy - y0, r) for cx, cy, r in circles])
            write_imageset(name, img)


if __name__ == "__main__":
    main()

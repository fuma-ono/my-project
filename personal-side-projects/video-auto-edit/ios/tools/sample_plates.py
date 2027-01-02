#!/usr/bin/env python3
"""サンプル動画の背景の絵(プレート)をコードで作る。写真・他人の素材は使わない。

アプリの「サンプルで試す」・ホームのコマ・見本の 3 つの景色(海の夕暮れ・公園・夜の街)の、動かない部分の絵を作る。
動く部分(手持ちのゆれ・露出のゆらぎ・波・きらめき・光のぼけ・車・粒状感)はアプリが描く(SampleVideoMaker.swift)。

使い方: python3 tools/sample_plates.py [出力先]   (既定: App/SampleScenes)
決まった乱数を使うので、何度実行しても同じ絵になる。要るもの: numpy・scipy・Pillow。
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

W, H = 1600, 1000          # 16:10。動画(16:9)は上下を少し切って使う
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "App", "SampleScenes")


# ---------------------------------------------------------------- 道具

def rng(seed):
    return np.random.default_rng(seed)


def grid(w=W, h=H):
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    return x / w, y / h          # 0..1 (x は幅、y は高さで割る)


def value_noise(w, h, cells_x, cells_y, seed):
    """なめらかな値のノイズ(平均 0・標準偏差 1)。cells はおおよその粒の数"""
    cx, cy = max(1, int(round(cells_x))), max(1, int(round(cells_y)))
    g = rng(seed).standard_normal((cy + 4, cx + 4)).astype(np.float32)
    yy = (np.arange(h, dtype=np.float32) + 0.5) / h * cy + 1.5
    xx = (np.arange(w, dtype=np.float32) + 0.5) / w * cx + 1.5
    # 縦・横を別々に 3 次で補間する(map_coordinates を 2 回の 1 次元にして速く)
    rows = ndimage.map_coordinates(g, np.meshgrid(yy, np.arange(cx + 4, dtype=np.float32), indexing="ij"), order=3)
    z = ndimage.map_coordinates(rows, np.meshgrid(np.arange(h, dtype=np.float32), xx, indexing="ij"), order=3)
    return (z - z.mean()) / (z.std() + 1e-6)


def fbm(w, h, base_x, base_y, octaves, seed, gain=0.5, lac=2.0):
    s = np.zeros((h, w), np.float32)
    amp, tot = 1.0, 0.0
    fx, fy = base_x, base_y
    for o in range(octaves):
        if o > 0 and (fx > w / 2 or fy > max(1, h / 2)):
            break
        s += amp * value_noise(w, h, fx, fy, seed + o * 101)
        tot += amp
        amp *= gain
        fx *= lac
        fy *= lac
    return s / tot


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def mix(a, b, t):
    t = np.asarray(t, np.float32)
    if t.ndim == 2:
        t = t[..., None]
    return a * (1 - t) + b * t


def col(r, g, b):
    """sRGB 0..255 の色 → 線形の光の強さ"""
    c = np.array([r, g, b], np.float32) / 255.0
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def vgrad(y, stops):
    """縦のグラデーション。stops: [(位置, 線形の色)]"""
    out = np.zeros(y.shape + (3,), np.float32)
    ps = [p for p, _ in stops]
    for i in range(3):
        out[..., i] = np.interp(y, ps, [c[i] for _, c in stops])
    return out


def blur(img, sigma):
    if sigma <= 0:
        return img
    if img.ndim == 3:
        return np.stack([ndimage.gaussian_filter(img[..., i], sigma) for i in range(img.shape[2])], -1)
    return ndimage.gaussian_filter(img, sigma)


def bloom(lin, threshold=0.8, sigmas=(6, 24, 70), strength=(0.25, 0.18, 0.12)):
    """明るい所のにじみ(レンズのフレア・空気の散乱)"""
    hi = np.clip(lin - threshold, 0, None)
    out = lin.copy()
    for s, k in zip(sigmas, strength):
        out += k * blur(hi, s)
    return out


def tonemap(lin, exposure=1.0):
    """映画のフィルムのような階調(ACES の近似)。明るい所がなめらかに白に近づく"""
    x = lin * exposure
    a, b, c, d, e = 2.51, 0.03, 2.43, 0.59, 0.14
    y = np.clip((x * (a * x + b)) / (x * (c * x + d) + e), 0, 1)
    return y


def to_srgb8(y):
    s = np.where(y <= 0.0031308, y * 12.92, 1.055 * np.power(np.clip(y, 0, 1), 1 / 2.4) - 0.055)
    return np.clip(s * 255 + 0.5, 0, 255).astype(np.uint8)


def grade(disp, lift=(0, 0, 0), gain=(1, 1, 1), sat=1.0, contrast=1.0):
    """表示用(0..1、ガンマ後)の色の調整"""
    g = disp
    lum = (0.2126 * g[..., 0] + 0.7152 * g[..., 1] + 0.0722 * g[..., 2])[..., None]
    g = lum + (g - lum) * sat
    g = (g - 0.5) * contrast + 0.5
    g = g * np.array(gain, np.float32) + np.array(lift, np.float32) * (1 - g)
    return np.clip(g, 0, 1)


def save_rgb(lin_or_disp, name, quality=88, already_display=False):
    os.makedirs(OUT, exist_ok=True)
    arr = lin_or_disp if already_display else None
    if arr is None:
        arr = to_srgb8(lin_or_disp)
    else:
        arr = np.clip(arr * 255 + 0.5, 0, 255).astype(np.uint8)
    path = os.path.join(OUT, name)
    Image.fromarray(arr, "RGB").save(path, quality=quality, subsampling=0, optimize=True, progressive=False)
    return path


def save_rgba(disp, alpha, name, size=None):
    os.makedirs(OUT, exist_ok=True)
    a = np.clip(alpha * 255 + 0.5, 0, 255).astype(np.uint8)
    rgb = np.clip(disp * 255 + 0.5, 0, 255).astype(np.uint8)
    im = Image.fromarray(np.dstack([rgb, a]), "RGBA")
    if size:
        im = im.resize(size, Image.LANCZOS)
    path = os.path.join(OUT, name)
    im.save(path, optimize=True)
    return path


def display(lin, exposure=1.0):
    y = tonemap(lin, exposure)
    return np.where(y <= 0.0031308, y * 12.92, 1.055 * np.power(np.clip(y, 0, 1), 1 / 2.4) - 0.055).astype(np.float32)


# ---------------------------------------------------------------- 海の夕暮れ

SUN = (0.66, 0.43)         # 太陽の真ん中(幅・高さに対する位置)。手持ちの寄り(約 1.06 倍)で、コマの上では横 0.67(SampleFrames.sunsetFocusX)
HORIZON = 0.52             # 水平線
FOV = 0.72                 # 画面の高さの見える角度(ラジアン、スマホの広角の 16:10 くらい)
CAM_H = 1.6                # 目の高さ(m)
SHORE = 0.745              # 波打ち際


def sunset_sky():
    """空(水平線より下も、映り込みに使うので同じ式で描く)。線形の光の強さ"""
    x, y = grid()
    aspect = W / H
    sx, sy = SUN
    dist = np.sqrt(((x - sx) * aspect) ** 2 + (y - sy) ** 2)
    yy = np.minimum(y, HORIZON)
    sky = vgrad(yy, [(0.0, col(52, 70, 112)), (0.12, col(86, 98, 132)), (0.25, col(160, 132, 130)),
                     (0.37, col(236, 156, 96)), (HORIZON, col(255, 190, 116))])
    glow = np.exp(-dist / 0.06)[..., None] * col(255, 214, 150) * 3.0 + np.exp(-dist / 0.22)[..., None] * col(255, 160, 80) * 0.9
    sky = sky + glow
    # 雲: 上の方は筋の多い高層の雲、太陽の近くは薄い帯
    n1 = fbm(W, H, 2.5, 11, 7, 11)
    n2 = fbm(W, H, 9, 40, 6, 12)
    n3 = fbm(W, H, 30, 90, 4, 13)
    band = smoothstep(0.0, 0.10, yy) * (1 - smoothstep(0.34, 0.46, yy))
    dens = np.clip((n1 * 0.85 + n2 * 0.4 + n3 * 0.15 + 0.15) * 1.5 - 0.35, 0, 1) * band
    # 水平線の近くの低い雲の帯(太陽の下を少し隠す)
    low = np.clip(fbm(W, H, 3, 6, 6, 14) * 0.8 + fbm(W, H, 25, 50, 4, 15) * 0.4 + 0.2, 0, 1) \
        * np.exp(-((yy - 0.475) / 0.012) ** 2) * 0.9
    lit = np.exp(-dist / 0.25)
    cloud = mix(col(70, 56, 78), col(255, 150, 96) * 1.8, np.clip(lit * 1.3 + (yy - 0.2) * 1.1, 0, 1))
    rim = (4 * dens * (1 - dens) * np.exp(-dist / 0.10))[..., None] * col(255, 214, 160) * 3.0
    sky = mix(sky, cloud, dens * 0.9) + rim
    low_c = mix(col(150, 84, 70), col(255, 170, 100) * 1.5, np.exp(-dist / 0.08))
    sky = mix(sky, low_c, low)
    disk = 1 - smoothstep(0.022, 0.026, dist)
    sky = mix(sky, col(255, 244, 214) * 14.0, disk * (1 - low * 0.75)[...] * (1 - dens * 0.6))
    # 遠くの岬(左、もやで青い。木の生えた稜線は細かくでこぼこ、ふもとほどもやで明るい)
    xs = np.linspace(0, 1, W, dtype=np.float32)
    ridge = 0.026 * np.clip(1 - ((xs - 0.10) / 0.28) ** 2, 0, 1) ** 0.6 + 0.010 * np.clip(1 - ((xs - 0.30) / 0.14) ** 2, 0, 1)
    rough = fbm(W, 1, 30, 1, 6, 21)[0] * 0.003 + fbm(W, 1, 300, 1, 3, 22)[0] * 0.0008
    ridge = np.where(ridge > 0.0005, ridge + rough * np.clip(ridge * 120, 0, 1), ridge)
    top = HORIZON - ridge[None, :]
    land = smoothstep(top - 0.0006, top + 0.0006, y) * (y <= HORIZON + 0.0015)
    hz = np.clip((y - top) / np.maximum(ridge[None, :], 1e-3), 0, 1)
    land_c = mix(col(70, 52, 72), col(150, 100, 96), hz ** 1.5) + glow * 0.05
    land_c = land_c * (0.93 + 0.07 * fbm(W, H, 400, 260, 2, 23))[..., None]
    refl_sky = sky.copy()
    sky = mix(sky, land_c, land)
    return sky, refl_sky


def sea_surface(sky, t, w0=0, w1=W, y0=None, y1=None, ss=2):
    """波の面に空を映す(海の部分だけ)。t: 秒(波が動く)。ss: 1 画素を ss×ss で計算して平均(細かい波のちらつきを防ぐ)"""
    y0 = y0 if y0 is not None else int(HORIZON * H) + 1
    y1 = y1 if y1 is not None else H
    ys = (np.arange(y0 * ss, y1 * ss, dtype=np.float32) + 0.5) / (H * ss)
    xs = (np.arange(w0 * ss, w1 * ss, dtype=np.float32) + 0.5) / (W * ss)
    X, Y = np.meshgrid(xs, ys)
    theta = (Y - HORIZON) * FOV                                    # 見下ろす角度
    theta = np.maximum(theta, 0.0015)
    Z = CAM_H / np.tan(theta)                                     # 水面までの距離
    phi = (X - 0.5) * FOV * W / H                                 # 横の角度
    Xw = np.tan(phi) * Z
    px_z = Z * Z / CAM_H * (FOV / H) / ss                         # 計算の 1 点の奥行き(m)
    px_x = Z * (FOV / H) / ss
    r = rng(91)
    sz = np.zeros_like(Z)
    sxs = np.zeros_like(Z)
    nw = 48
    for i in range(nw):
        lam = 0.25 * (60 / 0.25) ** (r.random() ** 1.3)           # 0.25〜60 m
        k = 2 * np.pi / lam
        ang = r.normal(0, 0.45)                                    # 多くは沖から手前へ
        kx, kz = k * np.sin(ang), k * np.cos(ang)
        slope = 0.07 * (lam / 3) ** -0.3 / np.sqrt(nw / 6)
        w = np.sqrt(9.8 * k)
        ph = r.random() * 2 * np.pi
        # 画素より細かい波は消す(ちらつき・模様を防ぐ)
        pxl = np.sqrt((kz * px_z) ** 2 + (kx * px_x) ** 2)
        att = 1 - smoothstep(0.8, 2.2, pxl)
        arg = kx * Xw + kz * Z - w * t + ph
        c = np.cos(arg) * slope * att
        sz += c * np.cos(ang)
        sxs += c * np.sin(ang)
    # 映る向き: 縦は 2 倍の傾き、横は浅い角度ほど小さく
    refl_el = theta - 2 * sz * (0.6 + 0.4 * np.minimum(1, theta * 6))
    refl_el = np.maximum(refl_el, 0.0)
    refl_az = phi + 2 * sxs * np.minimum(1, (theta + 0.12) * 2.2)
    ry = (HORIZON - refl_el / FOV) * H
    rx = (refl_az / (FOV * W / H) + 0.5) * W
    out = np.stack([ndimage.map_coordinates(sky[..., c], [ry.ravel(), rx.ravel()], order=1, mode="nearest").reshape(ry.shape)
                    for c in range(3)], -1)
    # 反射の強さ(フレネル)。浅い角度ほど空を強く映す
    cosi = np.clip(np.sin(theta + 2 * np.abs(sz) * 0.5), 0, 1)
    fres = 0.02 + 0.98 * (1 - cosi) ** 5
    body = col(14, 22, 38) * (0.6 + 0.4 * np.exp(-Z / 200))[..., None]
    sea = body * (1 - fres)[..., None] + out * (fres * 0.66)[..., None]
    # 左の岬の影(岬の真下の水面が暗い)
    land_sh = np.exp(-((X - 0.2) / 0.2) ** 4) * np.exp(-(Y - HORIZON) / 0.035)
    sea = sea * (1 - 0.55 * land_sh)[..., None]
    # 遠くはもや(空の色に寄せる)
    haze = np.exp(-Z / 900)[..., None]
    sea = sea * haze + col(236, 150, 104) * (1 - haze) * 0.8
    if ss > 1:
        hh, ww = sea.shape[0] // ss, sea.shape[1] // ss
        sea = sea[:hh * ss, :ww * ss].reshape(hh, ss, ww, ss, 3).mean(axis=(1, 3))
    return sea


def sea_sunset(t=0.0, foam=True):
    """海の夕暮れの 1 コマ(表示用の色 0..1)。t: 波の時刻(秒)、foam: 波打ち際の泡を描くか"""
    x, y = grid()
    sky, refl_sky = sunset_sky()
    img = sky.copy()
    y0 = int(HORIZON * H) + 1
    sea = sea_surface(refl_sky, t, y0=y0)
    img[y0:] = sea
    img = beach_layer(img, sky, x, y, foam)
    img = bloom(img, 1.0, (4, 20, 90), (0.25, 0.2, 0.18))
    disp = display(img, 0.85)
    disp = grade(disp, lift=(0.03, 0.02, 0.05), gain=(1.02, 0.99, 0.96), sat=0.92, contrast=1.06)
    return disp


def beach_layer(img, sky, x, y, foam=True):
    """波打ち際から手前の砂浜"""
    aspect = W / H
    u = (x - SUN[0]) * aspect
    shore = SHORE + 0.010 * fbm(W, H, 4, 2, 5, 51) - 0.02 * (x - 0.5)
    # 乾いた砂(夕日の影の側なので暗め。細かいざらつきと足跡)
    tex = fbm(W, H, 500, 520, 2, 61) * 0.55 + fbm(W, H, 120, 200, 3, 62) * 0.3 + fbm(W, H, 6, 8, 4, 63) * 0.25
    dry = col(120, 92, 78) * (0.9 + 0.16 * tex[..., None])
    dry = dry * vgrad(y, [(SHORE, np.array([0.95, 0.92, 0.95])), (1.0, np.array([0.55, 0.52, 0.6]))])
    r = rng(71)
    pits = np.zeros(x.shape, np.float32)
    for k in range(40):
        f = k / 40
        px = 0.22 + 0.33 * f + r.normal(0, 0.006) + (0.012 if k % 2 else -0.012)
        py = 0.80 + 0.21 * f ** 1.3 + r.normal(0, 0.003)
        sc = 0.006 + 0.03 * (py - 0.78) / 0.2
        d = ((x - px) * aspect / (sc * 0.55)) ** 2 + ((y - py) / (sc * 0.32)) ** 2
        pits += np.exp(-d) - 0.5 * np.exp(-d * 0.4) * 0.3
    pits = blur(pits, 1.0)
    dry = dry * (1 - 0.35 * np.clip(pits, -0.3, 1))[..., None]
    # ぬれた砂: 鏡のように空を映す(少しぼけて暗い)
    wet_end = shore + 0.085 + 0.02 * fbm(W, H, 5, 3, 4, 52)
    wet_mix = (1 - smoothstep(wet_end - 0.035, wet_end + 0.01, y)) * (y > shore)
    theta = np.maximum((y - HORIZON) * FOV, 0.002)
    rough = fbm(W, H, 50, 120, 4, 64) * 0.005
    ry = (HORIZON - (theta + rough) / FOV) * H
    rx = x * W
    refl = np.stack([ndimage.map_coordinates(blur(sky[..., c], 3), [ry.ravel(), rx.ravel()], order=1, mode="nearest").reshape(y.shape)
                     for c in range(3)], -1)
    wet = refl * 0.42 + dry * 0.35
    sand = mix(dry, wet, wet_mix)
    # 泡: 波打ち際の細い白い線と、引いていく波のレース模様
    edge = np.exp(-((y - shore) / 0.0035) ** 2) * (0.55 + 0.45 * np.clip(fbm(W, H, 80, 10, 4, 53) + 0.5, 0, 1))
    lace_n = fbm(W, H, 70, 140, 5, 54)
    lace = np.clip(1 - np.abs(lace_n) * 9, 0, 1) * np.clip(fbm(W, H, 200, 300, 2, 55) + 0.6, 0, 1) * smoothstep(shore - 0.03, shore - 0.003, y) * (y < shore)
    foam_c = col(244, 210, 190) * 0.75
    out = np.where((y >= shore)[..., None], sand, img)
    if foam:
        out = out + (edge * 0.9 + lace * 0.25)[..., None] * foam_c
    return out


# ---------------------------------------------------------------- 公園(芝生の広場と木もれ日)

P_HORIZON = 0.50
P_SUN = (0.80, 0.05)


def ground_coords(x, y, horizon, fov=FOV, cam_h=CAM_H):
    """地面の上の位置(m)。X は横、Z は奥行き"""
    theta = np.maximum((y - horizon) * fov, 0.002)
    Z = cam_h / np.tan(theta)
    X = (x - 0.5) * fov * W / H * Z
    return X, Z, theta


def noise_at(Xs, Zs, scale, seed, octaves=4, gain=0.5):
    """地面の上の位置で読むノイズ(継ぎ目の無い繰り返しの格子。scale m がおおよその粒の大きさ)"""
    r = rng(seed)
    out = np.zeros(Xs.shape, np.float32)
    amp, tot, sc = 1.0, 0.0, scale
    for o in range(octaves):
        g = r.standard_normal((64, 64)).astype(np.float32)
        u = (Xs / sc).ravel() + 17.3 * o
        v = (Zs / sc).ravel() + 5.1 * o
        out += amp * ndimage.map_coordinates(g, [np.mod(v, 64), np.mod(u, 64)], order=3, mode="grid-wrap").reshape(Xs.shape)
        tot += amp
        amp *= gain
        sc /= 2
    return out / tot


def blobs(shape, centers, radii, soft):
    """丸の集まり(木の葉のかたまり)の濃さ"""
    h, w = shape
    m = np.zeros(shape, np.float32)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    for (cx, cy), r in zip(centers, radii):
        x0, x1 = int(max(0, cx - r - soft * 3)), int(min(w, cx + r + soft * 3))
        y0, y1 = int(max(0, cy - r - soft * 3)), int(min(h, cy + r + soft * 3))
        if x0 >= x1 or y0 >= y1:
            continue
        d = np.sqrt((xx[y0:y1, x0:x1] - cx) ** 2 + (yy[y0:y1, x0:x1] - cy) ** 2)
        m[y0:y1, x0:x1] = np.maximum(m[y0:y1, x0:x1], 1 - smoothstep(r - soft, r + soft, d))
    return m


def park_tree(img, cx, base_y, height, seed, haze, light_dir=(0.55, 0.6, 0.58)):
    """広場の木 1 本(画素で cx・base_y・height)。葉の小さなかたまりを数千個、奥から順に置いて描く。
    かたまりの明るさは、樹冠全体の丸みに対する日の向き(右上)と、樹冠の内側ほど暗いこと(奥まり)で決める"""
    r = rng(seed)
    h_, w_ = img.shape[:2]
    crown_w, crown_h = height * 0.50, height * 0.36            # 樹冠の半径(横・縦)
    ccx, ccy = cx, base_y - height * 0.62
    x0, x1 = int(max(0, cx - crown_w * 1.4)), int(min(w_, cx + crown_w * 1.4))
    y0, y1 = int(max(0, ccy - crown_h * 1.5)), int(min(h_, base_y + 4))
    part = img[y0:y1, x0:x1].copy()
    sh_, sw_ = part.shape[:2]
    yy, xx = np.mgrid[0:sh_, 0:sw_].astype(np.float32)
    fogc = col(168, 190, 206)
    # 幹と、樹冠の中へ伸びる太い枝
    lean = 0.04
    def stroke(xa, ya, xb, yb, wa, wb, c):
        n = int(max(abs(xb - xa), abs(yb - ya)) * 1.5) + 2
        for i in range(n):
            f = i / (n - 1)
            px, py, ww = xa + (xb - xa) * f - x0, ya + (yb - ya) * f - y0, wa + (wb - wa) * f
            m = np.clip(ww + 0.5 - np.sqrt((xx - px) ** 2 + (yy - py) ** 2), 0, 1)
            side = np.clip((xx - px + ww) / (2 * ww + 1e-3), 0, 1)
            cc = c * (0.5 + 0.7 * side ** 1.4)[..., None]
            part[:] = mix(part, mix(cc, fogc, haze), m)
    tw = max(1.2, height * 0.03)
    top_y = base_y - height * 0.55
    stroke(cx, base_y, cx + height * lean, top_y, tw * 1.35, tw * 0.8, col(58, 48, 40))
    for k in range(5):
        ang = -np.pi / 2 + (k - 2) * 0.45 + r.normal(0, 0.12)
        ln = height * (0.22 + 0.12 * r.random())
        bx0, by0 = cx + height * lean, top_y + height * 0.05 * r.random()
        stroke(bx0, by0, bx0 + np.cos(ang) * ln, by0 + np.sin(ang) * ln * 0.8, tw * 0.6, tw * 0.15, col(52, 44, 38))
    # 葉のかたまり: 大きなかたまり(3 次元)のまわりに、小さなかたまりを散らす
    L = np.array(light_dir, np.float32); L /= np.linalg.norm(L)
    clumps = []
    for k in range(22):
        u = r.normal(0, 1, 3); u /= np.linalg.norm(u)
        rad = 0.35 + 0.6 * r.random() ** 0.7
        clumps.append((u * rad, 0.18 + 0.2 * r.random()))
    pts, loc = [], []
    n_dots = int(np.clip(height * 45, 800, 16000))
    for i in range(n_dots):
        c, cr = clumps[int(r.integers(len(clumps)))]
        off = r.normal(0, cr * 0.5, 3)
        p = c + off
        if np.linalg.norm(p) > 1.1:
            p = p / np.linalg.norm(p) * 1.1
        pts.append(p)
        # かたまりの中での位置(かたまりの日の当たる側ほど明るい)
        loc.append(float(np.clip(0.5 + (off / (cr + 1e-6)) @ np.array(light_dir) / np.linalg.norm(light_dir) * 0.5, 0, 1)))
    pts = np.array(pts, np.float32)
    order = np.argsort(pts[:, 2])                              # 奥(z が小さい)から
    pts, loc = pts[order], np.array(loc, np.float32)[order]
    dot_r = max(0.9, height * 0.0075)
    for p, lc in zip(pts, loc):
        nrm = p / (np.linalg.norm(p) + 1e-6)
        lam = float(np.clip(nrm @ L, 0, 1))
        depth = float(np.clip(np.linalg.norm(p), 0, 1))
        occl = 0.35 + 0.65 * depth ** 1.5
        v = (0.08 + 0.95 * lam ** 1.3) * occl * (0.35 + 0.9 * lc) * (0.8 + 0.4 * r.random())
        base_c = col(24, 38, 20) * 0.7
        lit_c = col(132, 150, 66) if r.random() > 0.3 else col(110, 140, 58)
        c = base_c + lit_c * v
        px, py = ccx + p[0] * crown_w - x0, ccy - p[1] * crown_h - y0
        rr = dot_r * (0.7 + 0.8 * r.random())
        bx0, bx1 = int(max(0, px - rr - 1)), int(min(sw_, px + rr + 2))
        by0, by1 = int(max(0, py - rr - 1)), int(min(sh_, py + rr + 2))
        if bx0 >= bx1 or by0 >= by1:
            continue
        d = np.sqrt((xx[by0:by1, bx0:bx1] - px) ** 2 + ((yy[by0:by1, bx0:bx1] - py) * 1.2) ** 2)
        m = np.clip(rr + 0.5 - d, 0, 1)
        part[by0:by1, bx0:bx1] = mix(part[by0:by1, bx0:bx1], mix(c, fogc, haze), m)
    out = img.copy()
    out[y0:y1, x0:x1] = blur(part, 0.6)
    return out, None


def park(foreground=True):
    x, y = grid()
    aspect = W / H
    sx, sy = P_SUN
    dist = np.sqrt(((x - sx) * aspect) ** 2 + (y - sy) ** 2)
    # 空(初夏の午後の、少しかすんだ青)
    sky = vgrad(y, [(0.0, col(92, 146, 210)), (0.22, col(140, 182, 226)), (P_HORIZON, col(210, 226, 236))])
    sky = sky + np.exp(-dist / 0.12)[..., None] * col(255, 250, 230) * 2.0 + np.exp(-dist / 0.4)[..., None] * col(255, 240, 210) * 0.35
    cl = fbm(W, H, 4, 7, 7, 201) * 1.1 + fbm(W, H, 18, 26, 4, 202) * 0.35
    clouds = np.clip(cl - 0.15, 0, 1) * smoothstep(0.08, 0.2, y) * (1 - smoothstep(0.30, 0.46, y))
    cshade = np.clip(1 - blur(clouds, 6) * 0.6, 0, 1)
    sky = mix(sky, col(236, 240, 246) * 1.1 * cshade[..., None] + col(40, 50, 70) * (1 - cshade[..., None]), clouds * 0.75)
    img = sky.copy()

    # 遠くの木の列(もやで青みがかった緑)
    xs = np.linspace(0, 1, W, dtype=np.float32)
    # 木の列の上の線: 丸い樹冠が並んだ形(半円のこぶを重ねる)
    r_tl = rng(214)
    bumps = np.zeros(W, np.float32)
    for i in range(70):
        c0, rw = r_tl.random() * W, (18 + 40 * r_tl.random())
        bumps = np.maximum(bumps, np.sqrt(np.clip(1 - ((np.arange(W) - c0) / rw) ** 2, 0, 1)) * rw / H * (0.5 + 0.6 * r_tl.random()))
    tl = 0.055 + 0.022 * fbm(W, 1, 5, 1, 3, 211)[0] + bumps
    top = P_HORIZON - tl[None, :]
    leafy = fbm(W, H, 200, 150, 3, 213)
    far = smoothstep(top - 0.003, top + 0.003, y + 0.004 * leafy) * (y < P_HORIZON + 0.01)
    vshade = np.clip((y - top) / np.maximum(tl[None, :], 1e-3), 0, 1)
    far_c = mix(col(108, 134, 112), col(56, 80, 62), vshade ** 0.7) * (0.88 + 0.2 * np.clip(leafy, -1, 1))[..., None]
    far_c = mix(far_c, col(188, 206, 220), 0.30)
    img = mix(img, far_c, far)

    # 芝生(地面の上の位置で模様を作る = 遠くほど細かい)と小道
    X, Z, theta = ground_coords(x, y, P_HORIZON)
    gmask = smoothstep(P_HORIZON - 0.001, P_HORIZON + 0.004, y)
    g1 = noise_at(X, Z, 9.0, 221, 3)
    g2 = noise_at(X, Z, 1.2, 222, 3)
    g3 = noise_at(X, Z, 0.12, 223, 2) * np.clip(1 - Z / 18, 0, 1)
    stripes = smoothstep(-0.15, 0.15, np.sin((X * 0.92 + Z * 0.38) / 2.2 * np.pi))
    stripes = stripes * np.clip(1 - Z / 120, 0, 1)
    grass = col(86, 118, 50) * (0.84 + 0.22 * g1 + 0.12 * g2 + 0.18 * g3)[..., None]
    grass = grass * (0.90 + 0.13 * stripes)[..., None]
    blades = fbm(W, H, 700, 90, 2, 224) * smoothstep(P_HORIZON + 0.15, 1.0, y)
    grass = grass * (0.92 + 0.14 * blades)[..., None]
    grass = mix(grass, col(132, 138, 70), np.clip(noise_at(X, Z, 3.0, 225, 2) * 0.8 - 0.2, 0, 1) * 0.6)   # 乾いて黄ばんだ所
    cx = -2.6 + 0.05 * Z + 1.2 * np.sin(Z / 22.0)
    pd = np.abs(X - cx) - 1.3
    path_m = 1 - smoothstep(-0.04, 0.04 + 0.004 * Z, pd + 0.06 * g2)
    path_c = col(146, 140, 132) * (0.9 + 0.06 * g2 + 0.16 * g3 + 0.08 * noise_at(X, Z, 2.0, 226, 2))[..., None]
    path_m = path_m * (1 - 0.6 * np.clip(blades, 0, 1) * smoothstep(-0.2, 0.0, pd))
    ground = mix(grass, path_c, path_m)
    fog = np.clip(1 - np.exp(-Z / 140), 0, 1)
    ground = mix(ground, col(170, 190, 170), fog * 0.5)
    # 手前の木もれ日(上の木の影がまだらに落ちる)。影は青く、日なたは暖かい
    sh = noise_at(X, Z, 4.0, 231, 4) + 0.35 * noise_at(X, Z, 0.7, 232, 3)
    reach = np.clip(1 - (Z - 2) / 12, 0, 1)
    shadow = smoothstep(-0.7, 0.7, sh + 1.0 * reach - 0.35) * smoothstep(0, 0.2, reach)
    flecks = smoothstep(0.45, 1.0, noise_at(X, Z, 0.35, 233, 2)) * shadow      # 影の中の小さな日だまり(木もれ日)
    shadow = shadow * (1 - 0.85 * flecks)
    ground = ground * mix(col(255, 238, 200) * 1.2, col(150, 172, 205) * 0.5, shadow)
    img = mix(img, ground, gmask)
    shade_m = shadow * gmask

    # 広場の木(遠くから手前へ。遠いものほどかすむ)
    for (tx, base, ht, sd) in [(0.47, 0.512, 0.06, 303), (0.62, 0.518, 0.09, 302), (0.74, 0.516, 0.085, 305), (0.93, 0.535, 0.17, 304), (0.28, 0.58, 0.34, 301)]:
        Zt = CAM_H / np.tan((base - P_HORIZON) * FOV)
        haze = float(np.clip(1 - np.exp(-Zt / 400), 0, 0.3))
        # 木の下の影(日は右上の奥 → 影は手前の左へ)
        bx, by = tx * W, base * H
        yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
        tsh = np.exp(-(((xx - bx + ht * H * 0.25) / (ht * H * 0.55)) ** 2 + ((yy - by - ht * H * 0.03) / (ht * H * 0.06)) ** 2))
        img = img * (1 - 0.45 * tsh)[..., None]
        img, _ = park_tree(img, bx, by, ht * H, sd, haze)

    # ピントは手前の芝生(4 m ほど)。奥の木・遠くの木の列・空はスマホの背景ぼけで少しぼける
    far_w = (1 - smoothstep(0.56, 0.86, y))[..., None]
    img = img * (1 - far_w) + disc_blur(img, 5.0) * far_w
    if not foreground:
        return _park_finish(img, dist)
    # 手前の上の葉(ピントが合っていないので大きくぼける)
    c_low = fbm(W, H, 4, 3, 4, 251)
    c_leaf = fbm(W, H, 40, 30, 3, 253)
    reach = 0.23 - 0.18 * smoothstep(0.1, 0.62, x) + 0.32 * smoothstep(0.7, 1.0, x) * (1 - smoothstep(0.0, 0.5, y))
    fd = (reach - y) * 5 + 0.5 * c_low + 0.45 * c_leaf
    fm = blur(smoothstep(-0.05, 0.05, fd), 9)
    holes = np.clip(blur((c_leaf > 0.55).astype(np.float32), 6) * fm, 0, 1)
    f_c = mix(col(24, 40, 18), col(80, 112, 40), np.clip(0.3 + 0.5 * c_low, 0, 1)) + \
        (np.exp(-dist / 0.3) * 0.8)[..., None] * col(170, 200, 80)
    img = mix(img, f_c, fm * (1 - holes * 0.7))
    # 葉のすき間の光のぼけ(丸い)
    r = rng(271)
    bok = np.zeros((H, W), np.float32)
    for k in range(28):
        px, py = r.random(), r.random() * 0.3
        if fm[int(py * H), int(px * W)] < 0.5:
            continue
        rad = 8 + 26 * r.random() ** 2
        d = np.sqrt((x * W - px * W) ** 2 + (y * H - py * H) ** 2)
        disc = 1 - smoothstep(rad - 1.5, rad + 1.5, d)
        rim = np.exp(-((d - rad + 1.5) / 1.8) ** 2) * 0.15
        bok += (disc * (0.6 + 0.4 * r.random()) + rim) * (0.3 + 0.7 * np.exp(-((px - sx) ** 2 + (py - sy) ** 2) / 0.08))
    img = img + np.clip(bok, 0, 3)[..., None] * col(255, 244, 200) * 0.45
    # 太陽は葉のすき間から。画面の右上が逆光で白っぽい(レンズのにじみ)
    sun_vis = 1 - fm * 0.9
    img = img + (np.exp(-dist / 0.02) * 12)[..., None] * col(255, 248, 228) * sun_vis[..., None]
    return _park_finish(img, dist)


def _park_finish(img, dist):
    img = img + (np.exp(-dist / 0.4) * 0.08)[..., None] * col(255, 246, 225)
    img = bloom(img, 1.0, (4, 18, 70), (0.2, 0.14, 0.1))
    disp = display(img, 0.95)
    disp = grade(disp, lift=(0.015, 0.02, 0.03), gain=(1.0, 0.99, 0.95), sat=0.84, contrast=1.1)
    return disp


# ---------------------------------------------------------------- 夜の街(雨の夜、店の窓ごしに見る商店街の通り)

N_VP = (0.40, 0.52)        # 通りの消える点
N_CAM = 1.5
N_LEFT, N_RIGHT = -11.0, 5.5  # 左右の建物の壁(m)


def _segments(seed, n=40):
    r = rng(seed)
    z, segs = 2.0, []
    for i in range(n):
        ln = 8 + 14 * r.random()
        segs.append((z, z + ln, 9 + 22 * r.random() ** 1.3, int(r.integers(1 << 30))))
        z += ln
    return segs


def _facade(Zs, Ys, side, segs):
    """壁の上の位置(奥行き Zs・高さ Ys)の色(線形)。窓・看板・1 階の店の明かり。壁が無い所は nan"""
    out = np.zeros(Zs.shape + (3,), np.float32)
    valid = np.zeros(Zs.shape, bool)
    for (z0, z1, hgt, sd) in segs:
        m = (Zs >= z0) & (Zs < z1) & (Ys >= 0) & (Ys < hgt)
        if not m.any():
            continue
        r = rng(sd)
        zz, yy = Zs[m] - z0, Ys[m]
        base = col(*[int(v) for v in (24 + 20 * r.random(), 24 + 16 * r.random(), 30 + 18 * r.random())]) * 0.25
        c = np.tile(base, (zz.size, 1))
        # 窓: 3.2 m ごとの階、1.6〜2.6 m ごと
        fh, ww = 3.0, 1.3 + 0.9 * r.random()
        wfrac = 0.35 + 0.3 * r.random()
        floor = np.floor((yy - 3.8) / fh)
        col_i = np.floor(zz / ww)
        fy, fz = (yy - 3.8) / fh - floor, zz / ww - col_i
        win = (yy > 3.8) & (fy > 0.30) & (fy < 0.80) & (np.abs(fz - 0.5) < wfrac / 2) & (yy < hgt - 0.8)
        key = (floor * 131 + col_i * 17 + sd % 1000).astype(np.int64)
        hsh = (np.sin(key * 12.9898) * 43758.5453) % 1
        on = hsh > 0.5
        warm = ((np.sin(key * 78.233) * 12345.678) % 1)
        wc = np.where((warm > 0.35)[:, None], col(255, 196, 120)[None, :], col(200, 220, 255)[None, :]) * \
            (0.15 + 0.6 * ((np.sin(key * 3.7) * 999.1) % 1) ** 2)[:, None]
        dark_win = col(40, 48, 62) * 0.35
        c = np.where(win[:, None], np.where(on[:, None], wc * (0.8 + 0.4 * fy[:, None]), dark_win[None, :]), c)
        # 1 階の店の明かり(0.3〜3.0 m)
        pane = np.mod(zz, 2.2) < 1.9
        shop = (yy < 2.7) & (yy > 0.35) & pane & (zz > 0.6) & (zz < (z1 - z0) - 0.6)
        sc = [col(255, 214, 160), col(255, 236, 210), col(230, 240, 255), col(255, 190, 120)][int(r.integers(4))]
        lit = r.random() > 0.3
        inside = 0.25 + 0.35 * (np.sin(zz * 2.1 + sd) * 0.5 + 0.5) * (1 - yy / 3.5)
        c = np.where(shop[:, None] & lit, sc[None, :] * inside[:, None], c)
        awning = (yy >= 3.0) & (yy < 3.45)
        c = np.where(awning[:, None], col(30, 26, 24)[None, :] * 0.5, c)
        # 縦の看板(壁から少し出ている、光る箱)
        if r.random() > 0.25:
            sz0 = (z1 - z0) * (0.2 + 0.6 * r.random())
            sy0, sy1 = 4.0 + 2 * r.random(), 9 + 8 * r.random()
            sw = 0.9 + 0.8 * r.random()
            sign = (np.abs(zz - sz0) < sw / 2) & (yy > sy0) & (yy < min(sy1, hgt - 0.5))
            frame = sign & ((np.abs(zz - sz0) > sw / 2 - 0.08) | (yy < sy0 + 0.1))
            hue = [col(240, 90, 70), col(250, 214, 120), col(150, 210, 240), col(240, 150, 190), col(250, 248, 236), col(170, 230, 180)][int(r.integers(6))]
            blocks = 0.75 + 0.25 * (np.sin(yy * 2.2 + sd) > -0.2)
            c = np.where(sign[:, None], np.where(frame[:, None], col(20, 20, 22)[None, :] * 0.4, hue[None, :] * 1.3 * blocks[:, None]), c)
        out[m] = c
        valid[m] = True
    return out, valid


def _street(u, v, segL, segR, reflect=False):
    """視線(u: 横、v: 上)の先の色(線形)"""
    h, w = u.shape
    out = np.zeros((h, w, 3), np.float32)
    done = np.zeros((h, w), bool)
    best_t = np.full((h, w), np.inf, np.float32)
    for side, X, segs in [("L", N_LEFT, segL), ("R", N_RIGHT, segR)]:
        with np.errstate(divide="ignore", invalid="ignore"):
            t = X / u
        ok = (t > 0) & np.isfinite(t)
        Zs = np.where(ok, t, -1)
        Ys = N_CAM + v * np.where(ok, t, 0)
        c, valid = _facade(Zs, Ys, side, segs)
        valid &= ok & (Zs < best_t)
        # 遠くはもやで暗く青く(雨上がりの空気)
        fogk = np.exp(-np.maximum(Zs, 0) / 260)[..., None]
        c = c * fogk + col(30, 34, 52) * 0.5 * (1 - fogk)
        out = np.where(valid[..., None], c, out)
        best_t = np.where(valid, Zs, best_t)
        done |= valid
    return out, done, best_t


def night_street(ss=1):
    """通りそのもの(ピントが合っていない背景のもと)。線形の光の強さ"""
    hh, ww = H * ss, W * ss
    ys = (np.arange(hh, dtype=np.float32) + 0.5) / hh
    xs = (np.arange(ww, dtype=np.float32) + 0.5) / ww
    x, y = np.meshgrid(xs, ys)
    k = 2 * np.tan(FOV / 2)
    u = (x - N_VP[0]) * (W / H) * k
    v = (N_VP[1] - y) * k
    segL, segR = _segments(401), _segments(402)
    walls, hit, tw = _street(u, v, segL, segR)
    sky = vgrad(np.clip(y, 0, 1), [(0.0, col(12, 16, 36)), (0.35, col(24, 30, 60)), (0.5, col(72, 58, 72))])
    img = np.where(hit[..., None], walls, sky)
    ground = v < 0
    with np.errstate(divide="ignore"):
        tg = np.where(ground, -N_CAM / np.minimum(v, -1e-6), 1e6)
    gZ, gX = tg, u * tg
    gnd = ground & (tg < tw)
    walls_r, hit_r, _ = _street(u, -v, segL, segR)
    refl = np.where(hit_r[..., None], walls_r, sky * 0.6)
    refl = np.stack([ndimage.gaussian_filter(refl[..., c], (14 * ss, 1.5 * ss)) for c in range(3)], -1)
    asph = noise_at(gX, gZ, 0.6, 411, 3)
    puddle = smoothstep(0.1, 0.5, noise_at(gX, gZ, 3.0, 412, 3)) * 0.8 + 0.2
    curb = (gX > 0.8) | (gX < -9.0)
    base_g = np.where(curb[..., None], col(46, 44, 46), col(26, 26, 30)) * 0.35 * (0.8 + 0.3 * asph[..., None])
    fres = (0.12 + 0.40 * puddle) * np.where(curb, 0.5, 1.0)
    gcol = base_g + refl * fres[..., None]
    fogk = np.exp(-np.minimum(gZ, 400) / 260)[..., None]
    gcol = gcol * fogk + col(30, 34, 52) * 0.5 * (1 - fogk)
    img = np.where(gnd[..., None], gcol, img)
    pts = []   # (画面の x, y, 明るさ, 色): 光の点(街灯・車)
    for X in (-9.4, 1.1):
        for zz in np.arange(8, 260, 18.0):
            pts.append((N_VP[0] + X / zz / ((W / H) * k), N_VP[1] - (5.5 - N_CAM) / zz / k, 40 / zz ** 0.5, col(255, 190, 120)))
            pts.append((N_VP[0] + X / zz / ((W / H) * k), N_VP[1] + (5.5 + N_CAM) / zz / k, 8 / zz ** 0.5, col(255, 190, 120)))
    r = rng(431)
    for c_ in range(9):   # 止まっている・走っている車の光(遠く)
        zz = 18 + 160 * r.random() ** 1.5
        lane = -2.4 if r.random() < 0.5 else -6.0
        tail = lane > -4
        cc = col(255, 40, 30) if tail else col(255, 244, 220)
        for dx in (-0.75, 0.75):
            px, py = N_VP[0] + (lane + dx) / zz / ((W / H) * k), N_VP[1] + (N_CAM - 0.7) / zz / k
            pts.append((px, py, (10 if tail else 30) / zz ** 0.4, cc))
            pts.append((px, py + 2.0 / zz / k, (3 if tail else 8) / zz ** 0.4, cc))
    pt_img = np.zeros_like(img)
    for (px, py, b, c) in pts:
        ix, iy = int(px * ww), int(py * hh)
        if 0 <= ix < ww and 0 <= iy < hh:
            pt_img[iy, ix] += c * b * 30
    pt_img = blur(pt_img, 1.0 * ss)
    img = img + pt_img
    if ss > 1:
        img = img.reshape(H, ss, W, ss, 3).mean(axis=(1, 3))
    return img


def disc_blur(img, radius):
    """レンズのぼけ(丸い光のぼけ)。線形の光で、円盤の形でぼかす"""
    from scipy.signal import fftconvolve
    rr = int(np.ceil(radius)) + 1
    yy, xx = np.mgrid[-rr:rr + 1, -rr:rr + 1].astype(np.float32)
    d = np.sqrt(xx * xx + yy * yy)
    ker = np.clip(radius + 0.5 - d, 0, 1)
    ker *= 1 + 0.25 * smoothstep(radius * 0.6, radius, d)        # ふちが少し明るい(スマホのレンズのぼけ)
    ker /= ker.sum()
    pad = np.pad(img, ((rr, rr), (rr, rr), (0, 0)), mode="edge")
    out = np.stack([fftconvolve(pad[..., c], ker, mode="same") for c in range(3)], -1)
    return out[rr:-rr, rr:-rr]


def raindrops(bg_sharp, bg_blur, seed=451):
    """窓ガラスの雨つぶ(ピントはガラスに合っている)。つぶの中には外の景色が逆さに小さく映る"""
    out = bg_blur.copy()
    r = rng(seed)
    h_, w_ = out.shape[:2]
    yy, xx = np.mgrid[0:h_, 0:w_].astype(np.float32)
    drops = []
    for i in range(520):
        rad = 2.0 + 13 * r.random() ** 3.2
        drops.append((r.random() * w_, r.random() * h_, rad, 0.75 + 0.5 * r.random()))
    # 流れ落ちかけの縦長のつぶ
    for i in range(10):
        drops.append((r.random() * w_, r.random() * h_, 5 + 5 * r.random(), 1.5 + 0.5 * r.random()))
    for (cx, cy, rad, ell) in drops:
        ry_ = rad * ell
        x0, x1 = int(max(0, cx - rad - 2)), int(min(w_, cx + rad + 3))
        y0, y1 = int(max(0, cy - ry_ - 2)), int(min(h_, cy + ry_ + 3))
        if x0 >= x1 or y0 >= y1:
            continue
        dx, dy = (xx[y0:y1, x0:x1] - cx) / rad, (yy[y0:y1, x0:x1] - cy) / ry_
        d = np.sqrt(dx * dx + dy * dy)
        a = 1 - smoothstep(0.85, 1.05, d)
        if a.max() <= 0:
            continue
        # 中: 外の景色を逆さに、縮めて映す(水のレンズ)
        sx = np.clip(cx - dx * rad * 9, 0, w_ - 1)
        sy = np.clip(cy - dy * ry_ * 9 - rad * 4, 0, h_ - 1)
        inner = np.stack([ndimage.map_coordinates(bg_sharp[..., c], [sy.ravel(), sx.ravel()], order=1).reshape(d.shape)
                          for c in range(3)], -1)
        inner = inner * (0.55 + 0.45 * (1 - d ** 2))[..., None]
        rim = smoothstep(0.6, 0.97, d) * a
        inner = inner * (1 - 0.6 * rim)[..., None]
        # 光の点(左上)と下の明るいふち
        spec = np.exp(-(((dx + 0.35) / 0.18) ** 2 + ((dy + 0.4) / 0.14) ** 2)) * 0.6
        low = np.exp(-(((d - 0.8) / 0.12) ** 2)) * np.clip(dy, 0, 1) * 0.5
        inner = inner + (spec + low)[..., None] * (bg_blur[y0:y1, x0:x1].mean(axis=(0, 1)) * 2 + 0.02)
        out[y0:y1, x0:x1] = mix(out[y0:y1, x0:x1], inner, a)
    return out


def night_city():
    sharp = night_street()
    boost = sharp * (1 + 2.5 * smoothstep(0.6, 3.0, sharp.max(axis=-1)))[..., None]   # 明るい点ほど丸くはっきりぼける
    bg = disc_blur(boost, 16)
    bg = bg + blur(boost, 40) * 0.08
    img = raindrops(sharp, bg)
    # ガラスの汚れ・くもり(少しだけ白っぽく)
    smear = np.clip(fbm(W, H, 5, 4, 5, 461) * 0.5 + 0.5, 0, 1)
    img = img + smear[..., None] * col(60, 60, 70) * 0.02
    img = bloom(img, 0.8, (4, 16, 60), (0.3, 0.2, 0.15))
    disp = display(img, 1.7)
    disp = grade(disp, lift=(0.035, 0.035, 0.06), gain=(1.0, 0.98, 1.02), sat=1.0, contrast=1.04)
    return disp


# ---------------------------------------------------------------- 書き出し

def overlay_layer(base, final):
    """base の上に重ねると final になる、透明度つきの層(色, 透明度)。差の小さい所は薄く"""
    diff = np.abs(final - base).max(axis=-1)
    a = np.clip(blur(diff, 1.5) * 5, 0, 1)
    a = np.where(diff > 0.003, np.maximum(a, np.clip(diff * 5, 0, 1)), a)
    safe = np.maximum(a, 1e-3)[..., None]
    rgb = np.clip(base + (final - base) / safe, 0, 1)
    return rgb, a


def main():
    os.makedirs(OUT, exist_ok=True)
    files = []
    # 海: 背景(泡なし)・動く海 3 枚・泡の層
    base = sea_sunset(0.0, foam=False)
    final = sea_sunset(0.0, foam=True)
    files.append(save_rgb(base, "sample-sea.jpg", already_display=True))
    y0, y1 = int(HORIZON * H) - 8, int((SHORE + 0.03) * H)
    for i, t in enumerate((0.0, 0.55, 1.1)):
        fr = base if t == 0 else sea_sunset(t, foam=False)
        files.append(save_rgb(fr[y0:y1], f"sample-sea-water-{i}.jpg", quality=85, already_display=True))
    fy0, fy1 = int((SHORE - 0.05) * H), int((SHORE + 0.03) * H)
    rgb, a = overlay_layer(base[fy0:fy1], final[fy0:fy1])
    files.append(save_rgba(rgb, a, "sample-sea-foam.png"))
    # 公園: 背景・手前の葉の層(ぼけているので半分の大きさ)
    pb = park(foreground=False)
    pf = park(foreground=True)
    files.append(save_rgb(pb, "sample-park.jpg", already_display=True))
    rgb, a = overlay_layer(pb, pf)
    files.append(save_rgba(rgb, a, "sample-park-leaves.png", size=(W // 2, H // 2)))
    # 夜の街
    files.append(save_rgb(night_city(), "sample-night.jpg", already_display=True))
    meta = {"sea_rows": [y0, y1], "foam_rows": [fy0, fy1], "size": [W, H], "sun": SUN}
    print(meta)
    for f in files:
        print(os.path.basename(f), os.path.getsize(f))


if __name__ == "__main__":
    main()

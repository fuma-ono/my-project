"""Q-36(2026-12-24): カットの明るさの段差(match_gammas)を、元の画面全体ではなく、書き出しで見える範囲の明るさで測る。
SNS で切り抜いた窓、切り抜けずに帯になる区間(縮めた全体 + ぼかして −0.08 暗くした余白のうち、帯に隠れない所)。
値は iOS の VAECore `ShownBrightnessTests` と同じ"""
import numpy as np

from vae.highlight import analyze as A
from vae.highlight import render as R

HD, SD, TALL = {"width": 1920, "height": 1080}, {"width": 960, "height": 540}, {"width": 1080, "height": 1920}


def _grid(fn):
    return [fn(r, c) for r in range(8) for c in range(8)]


def _f(grid, bright):
    return {"bright": bright, "bright_grid": grid}


def test_q36_bright_grid_is_8x8_row_major():
    g = np.zeros((360, 640), np.uint8)
    g[:, 320:] = 200                                                  # 右半分が明るい
    g[270:, :] = 255                                                  # 下の 1/4 が白
    grid = A.bright_grid(g)
    assert len(grid) == A.BRIGHT_GRID ** 2 == 64
    assert grid[0] == 0.0 and grid[7] == 200.0                        # 上の行の左端・右端
    assert grid[63] == 255.0 and grid[6 * 8] == 255.0                 # 下の 2 行は白
    assert abs(np.mean(grid) - g.mean()) < 0.1                         # 等分なので、ます目の平均の平均 = 画面全体の平均
    odd = A.bright_grid(np.arange(10 * 9, dtype=np.uint8).reshape(10, 9))   # 割り切れない大きさ: 境目は k × 長さ // 8
    assert len(odd) == 64 and odd[0] == 0.0 and odd[7] == 7.5 and odd[63] == 84.0
    assert A.bright_grid(np.full((4, 6), 50, np.uint8)) == [50.0] * 64      # 8 画素より小さい画像は全体の明るさ


def test_q36_crop_window_measures_only_the_shown_part():
    fr = _f(_grid(lambda r, c: 20.0 if c < 4 else 200.0), 110.0)     # 左が暗く右が明るい横の画(全体の平均 110)
    assert R.shown_brightness(fr, HD, 1080, 1920, 0.0) == 20.0        # 左端を切り抜く(窓は元の幅の 0.316)
    assert R.shown_brightness(fr, HD, 1080, 1920, 1.0) == 200.0       # 右端
    assert R.shown_brightness(fr, HD, 1080, 1920, 0.5) == 110.0       # 中央は明暗が半分ずつ


def test_q36_band_shot_mixes_the_band_and_the_visible_darkened_background():
    u = _f([100.0] * 64, 100.0)
    # 540p の横の画を縦の画面に縮めて置く: 帯は画面の 0.316、残りは中央を拡大した余白(−0.08 × 255 = −20.4)
    assert abs(R.shown_brightness(u, SD, 1080, 1920) - 86.0546875) < 1e-9
    assert R.shown_brightness(u, HD, 1920, 1080) == 100.0             # 同じ向きの素材は全体が見える
    assert R.shown_brightness({"bright": 77.0}, SD, 1080, 1920) == 77.0   # ます目の無い解析(古いキャッシュ)は全体
    # 明るい舞台が中央、まわりが暗い(ライブ): 余白の中央は帯に隠れ、見えるのは暗い上下。全体 77.5 より暗く見える
    stage = _f(_grid(lambda r, c: 220.0 if 2 <= r <= 5 and 2 <= c <= 5 else 30.0), 77.5)
    assert abs(R.shown_brightness(stage, SD, 1080, 1920) - 65.966796875) < 1e-9
    assert R.shown_brightness(stage, HD, 1080, 1920, 0.5) == 125.0     # 切り抜くと舞台が見える
    # 縦の画を横の画面に置くときは、余白の左右が見える
    tall = _f(_grid(lambda r, c: 0.0 if c < 2 else (90.0 if c < 6 else 255.0)), 108.75)
    assert abs(R.shown_brightness(tall, TALL, 1920, 1080) - 100.7373046875) < 1e-9


def test_q36_match_gammas_sees_the_step_between_a_bright_crop_and_a_dark_band():
    """全体の明るさでは 130 → 140 で段差が無いように見えるが、見えるのは 200(切り抜いた明るい左側)→ 126(帯)"""
    a = [_f(_grid(lambda r, c: 200.0 if c < 4 else 60.0), 130.0)] * 4
    b = [_f([140.0] * 64, 140.0)] * 4
    assert R.match_gammas([R.segment_edges(a), R.segment_edges(b)], [1.0, 1.0]) == [1.0, 1.0]
    ea, eb = R.shown_edges(a, HD, 1080, 1920, 0.0), R.shown_edges(b, SD, 1080, 1920, None)
    assert ea == (200.0, 200.0, 200.0) and abs(eb[0] - 126.0546875) < 1e-9
    assert R.match_gammas([ea, eb], [1.0, 1.0]) == [0.698, 1.264]      # 明るい方を下げ、暗い方を上げる(±20 まで)


def test_q36_landscape_output_of_landscape_footage_is_unchanged():
    fr = [_f(_grid(lambda r, c: 20.0 if c < 4 else 200.0), 110.0)] * 3
    assert R.shown_edges(fr, HD, 1920, 1080, None) == R.segment_edges(fr)


def test_q36_edges_are_measured_at_the_frames_nearest_the_cut():
    """segment_frames の最初のフレームは区間の始まりより前(最大 0.5 秒)のことがある。始まり・終わりは、カットの時刻に最も近いフレームで"""
    clip = {"frames": [{"t": i / 2, "bright": b} for i, b in enumerate([10.0, 20.0, 30.0, 40.0, 50.0, 60.0, 70.0, 80.0])]}
    seg = {"start": 1.45, "end": 3.2, "dur": 1.75}
    fr = R.segment_frames(clip, seg)                                   # 1.0 秒〜3.0 秒(1.0 秒は区間の前)
    assert [f["t"] for f in fr] == [1.0, 1.5, 2.0, 2.5, 3.0]
    assert R.segment_edges(fr) == (50.0, 30.0, 70.0)                   # これまで: 最初・最後のフレーム
    assert R.segment_edges(fr, None, seg["start"], seg["end"]) == (50.0, 40.0, 70.0)   # 1.5 秒・3.0 秒
    assert R.shown_edges(fr, {"width": 0, "height": 0}, 1080, 1920, None, 1.45, 3.2) == (50.0, 40.0, 70.0)

"""Q-35(2026-12-24): 実機の前の画面のレビューで iOS 版が変えた書き出しの値を、Python 版にもそろえる。
①最初は黒からフェードインしない(最後のフェードアウトは残す) ②縦の字幕は短辺の 7%(最小 50)・下端は高さの 23%、横は 5%・8% のまま(横の大きさは Q-37 で 6.5%・最小 46 に変えた)
③SNS の切り抜きの拡大の上限 2.7 倍。値は iOS の Milestone5Tests・Milestone6Tests・PortraitSubtitleTests・RenderAndAudioTests と同じ"""
import os
import subprocess

import numpy as np

from vae import subtitles as S
from vae.highlight import captions
from vae.highlight import render as R


# ------------------------------------------------------------ ② 字幕の大きさと高さ
def test_q35_portrait_subtitles_are_larger_and_higher():
    assert R.subtitle_font_size(1080, 1920) == 75                    # 縦: 短辺の 7%
    assert R.subtitle_font_size(1920, 1080) == 70                    # 横: 6.5%(Q-37 で 5% から上げた。test_q37_landscape_subtitles)
    assert R.subtitle_font_size(1280, 720) == 46                     # 横の最小 46(Q-37 で 36 から)
    assert R.subtitle_font_size(360, 640) == 50                      # 縦の最小 50
    assert R.subtitle_font_size(720, 1280) == 50
    assert R.subtitle_bottom(1080, 1920) == 0.23
    assert R.subtitle_bottom(1920, 1080) == 0.08
    assert R.subtitle_bottom(1080, 1080) == 0.08                     # 正方形は横と同じ(iOS: height > width だけが縦)


def _chars(t, step=0.12):
    return [dict(s=i * step, e=(i + 1) * step, w=ch, p=1.0) for i, ch in enumerate(t)]


def test_q35_portrait_lines_fit_the_narrow_canvas():
    """75 画素の縦の字幕でも、1 行は幅(幅 − 左右 6%)に収まり 16 文字まで、1 回の表示は 2 行まで、文字は欠けない。
    縦の 1 行に入るのは約 12 文字(iOS の PortraitSubtitleTests と同じ文)"""
    w, h = 1080, 1920
    fs, ml = R.subtitle_font_size(w, h), int(w * R.SUB_MARGIN_LR)
    meas = S.Measurer(fs, 4)
    maxw = w - 2 * ml
    assert meas.width("このあと駅のほうも") <= maxw                   # 9 文字は入る
    assert meas.width("ここのケーキがすごくおいしいので") > maxw       # 16 文字は入らない
    assert meas.width("あ" * 12) <= maxw < meas.width("あ" * 13)        # 1 行は 12 文字まで
    texts = ["ここのケーキがすごくおいしいので、また来たいです", "きょうはともだちとこうえんにいってみんなであそびました",
             "このあと駅のほうも歩いてみようか", "12月23日の14時10分に集合ね"]
    for t in texts:
        evs = S.build_events(_chars(t), lambda x: x, w, fs, 4, ml, max_line_chars=captions.LINE_CHARS)
        assert evs, t
        shown = "".join("".join(e["lines"]) for e in evs)
        assert [c for c in shown if c not in "、。"] == [c for c in t if c not in "、。"], (t, [e["lines"] for e in evs])
        for e in evs:
            assert len(e["lines"]) <= 2, (t, e["lines"])
            for line in e["lines"]:
                assert len(line.rstrip(S.UNIT_STRIP)) <= captions.LINE_CHARS and meas.width(line) <= maxw, (t, line)


def test_q35_portrait_wraps_earlier_than_landscape():
    t = "ここのケーキがすごくおいしいので、また来たいです"
    tall = S.build_events(_chars(t), lambda x: x, 1080, R.subtitle_font_size(1080, 1920), 4, int(1080 * R.SUB_MARGIN_LR),
                          max_line_chars=captions.LINE_CHARS)
    wide = S.build_events(_chars(t), lambda x: x, 1920, R.subtitle_font_size(1920, 1080), 4, int(1920 * R.SUB_MARGIN_LR),
                          max_line_chars=captions.LINE_CHARS)
    assert sum(len(e["lines"]) for e in tall) >= sum(len(e["lines"]) for e in wide)


# ------------------------------------------------------------ ③ 切り抜きの拡大の上限
def test_q35_sns_crop_allows_720p_but_not_540p():
    seg = {"start": 0.0, "dur": 2.0}
    frame = np.zeros((360, 640, 3), np.uint8)
    none = lambda f: []                                                          # noqa: E731
    assert R.CROP_MAX_UPSCALE == 2.7
    assert R.crop_center({"width": 1920, "height": 1080, "path": "x"}, seg, 1080, 1920, faces_fn=none, frames=[frame]) == 0.5
    assert R.crop_center({"width": 1280, "height": 720, "path": "x"}, seg, 1080, 1920, faces_fn=none, frames=[frame]) == 0.5  # 2.67 倍
    assert R.crop_center({"width": 960, "height": 540, "path": "x"}, seg, 1080, 1920, faces_fn=none, frames=[frame]) is None  # 3.56 倍


# ------------------------------------------------------------ ① 最初のコマ・書き出しの字幕の値(実際に書き出す)
def _solid_clip(tmp_path, idx, w, h, seconds=3.0, words=(), tsegments=()):
    src = str(tmp_path / f"c{idx}.mp4")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"color=c=0x909090:s={w}x{h}:d={seconds}:r=30",
                    "-f", "lavfi", "-i", f"sine=frequency=440:duration={seconds}", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                    "-c:a", "aac", "-shortest", src], check=True)
    frames = [{"t": i / 2, "bright": 140.0, "motion": 5.0} for i in range(int(seconds * 2))]
    return {"idx": idx, "name": f"c{idx}.mp4", "path": src, "has_audio": True, "duration": seconds, "width": w, "height": h,
            "frames": frames, "words": list(words), "tsegments": list(tsegments)}


def _luma(path, t):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{t:.3f}", "-i", path, "-vf", "scale=64:36,format=gray", "-frames:v", "1",
                          "-f", "rawvideo", "-"], check=True, capture_output=True).stdout
    return float(np.frombuffer(raw, np.uint8).mean())


def _seg(clip, start, end, chapter=0, speech=False):
    return {"clip": clip, "start": start, "end": end, "dur": end - start, "speech": speech, "chapter": chapter}


def test_q35_first_frame_is_picture_and_last_fades_out(tmp_path):
    clips = [_solid_clip(tmp_path, 0, 320, 180), _solid_clip(tmp_path, 1, 320, 180)]
    edl = {"style": "vlog", "mood": "bright", "segments": [_seg(0, 0.0, 2.0), _seg(1, 0.0, 2.5)]}
    out = str(tmp_path / "out.mp4")
    info = R.render(clips, edl, out, str(tmp_path / "work"), subtitles_on=False, short=180, title_on=False)
    first, mid, last = _luma(out, 0.0), _luma(out, 1.0), _luma(out, info["duration"] - 0.05)
    assert first > 20, "最初のコマが黒い"
    assert first > mid * 0.8, "最初のコマが暗い(フェードインしている)"
    assert last < mid * 0.5, "最後はフェードアウトする"
    assert R.FIRST_FADE_IN_SEC == 0.0 and R.LAST_FADE_OUT_SEC == 1.2


def _style_fields(ass_path):
    with open(ass_path, encoding="utf-8") as f:
        line = next(l for l in f if l.startswith("Style: Default,"))
    return line[len("Style: "):].strip().split(",")


def test_q35_render_writes_portrait_subtitle_size_and_height(tmp_path):
    text = "きょうは公園に来ました。"
    words = [dict(w, s=0.3 + w["s"], e=0.3 + w["e"], p=0.95) for w in _chars(text, 0.15)]
    clip = _solid_clip(tmp_path, 0, 360, 640, words=words, tsegments=[{"s": 0.3, "e": 0.3 + 0.15 * len(text)}])
    edl = {"style": "sns", "mood": "bright", "segments": [_seg(0, 0.0, 2.8, speech=True)]}
    out = str(tmp_path / "out.mp4")
    work = str(tmp_path / "work")
    info = R.render([clip], edl, out, work, subtitles_on=True, short=360, title_on=False)
    assert info["size"] == [360, 640] and info["subtitles"]
    f = _style_fields(os.path.join(work, "subs.ass"))
    assert int(f[2]) == 50                                           # 縦の最小 50(短辺 360 の 7% = 25)
    assert int(f[-2]) == int(640 * 0.23)                             # 下端は高さの 23%
    assert int(f[-4]) == int(360 * 0.06)                             # 左右の余白は幅の 6%


def test_q35_render_keeps_landscape_subtitle_size_and_height(tmp_path):
    text = "きょうは公園に来ました。"
    words = [dict(w, s=0.3 + w["s"], e=0.3 + w["e"], p=0.95) for w in _chars(text, 0.15)]
    clip = _solid_clip(tmp_path, 0, 640, 360, words=words, tsegments=[{"s": 0.3, "e": 0.3 + 0.15 * len(text)}])
    edl = {"style": "vlog", "mood": "bright", "segments": [_seg(0, 0.0, 2.8, speech=True)]}
    work = str(tmp_path / "work")
    info = R.render([clip], edl, str(tmp_path / "out.mp4"), work, subtitles_on=True, short=360, title_on=False)
    assert info["size"] == [640, 360] and info["subtitles"]
    f = _style_fields(os.path.join(work, "subs.ass"))
    assert int(f[2]) == 46 and int(f[-2]) == int(360 * 0.08)          # 横の最小 46(Q-37 で 36 から)・下端 8% のまま

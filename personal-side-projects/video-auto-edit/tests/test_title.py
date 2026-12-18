"""冒頭のタイトル(撮影日だけを使う。ROADMAP 2-6、Q-26)"""
import datetime
import subprocess

from vae.highlight import title as T


def _mp4(path, **meta):
    cmd = ["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=c=gray:s=64x64:r=10:d=0.3"]
    for k, v in meta.items():
        cmd += ["-metadata", f"{k}={v}"]
    subprocess.run(cmd + ["-c:v", "libx264", "-pix_fmt", "yuv420p", str(path)], check=True)
    return str(path)


def test_capture_date_from_metadata_only(tmp_path):
    assert T.capture_date(_mp4(tmp_path / "a.mp4", creation_time="2026-11-01T05:29:29.000000Z")) is not None
    assert T.capture_date(_mp4(tmp_path / "b.mp4")) is None                      # 更新日時は撮影日として使わない
    assert T.capture_date(_mp4(tmp_path / "c.mp4", creation_time="1970-01-01T00:00:00Z")) is None   # 時計が初期値の機器


def test_title_text_per_style():
    d = datetime.date(2026, 11, 1)
    assert T.text_for([d], "vlog") == ("2026.11.01", "SUN")
    assert T.text_for([d, datetime.date(2026, 11, 3)], "vlog") == ("2026.11.01 – 11.03", "")
    assert T.text_for([d], "cinema") == ("2026 . 11 . 01", "")


def test_plan_title_uses_only_used_clips_and_skips_sns():
    clips = [{"idx": 0, "path": "x", "capture_date": datetime.date(2026, 10, 4)},
             {"idx": 1, "path": "y", "capture_date": datetime.date(2025, 1, 1)},          # 使わない動画の日付は入れない
             {"idx": 2, "path": "z", "capture_date": None}]
    segs = [{"clip": 0}, {"clip": 2}]
    assert T.plan_title(clips, segs, "vlog") == {"style": "vlog", "main": "2026.10.04", "sub": "SUN"}
    assert T.plan_title(clips, segs, "sns") is None                             # SNS は最初の 1 秒で掴むため出さない
    assert T.plan_title(clips, [{"clip": 2}], "vlog") is None                   # 撮影日がわからなければ出さない


def test_title_ass_fades_and_stays_in_the_opening():
    txt, (s0, s1) = T.to_ass({"style": "vlog", "main": "2026.10.04", "sub": "SUN"}, 1920, 1080, 20.0)
    assert r"\fad(300,400)" in txt and "2026.10.04" in txt and "SUN" in txt
    assert 0 < s0 < s1 <= 3.5
    _, (s0, s1) = T.to_ass({"style": "cinema", "main": "2026 . 10 . 04", "sub": ""}, 1920, 1080, 4.0)
    assert s1 <= 4.0 * 0.6 + 1e-6                                               # 短い動画では早めに消す

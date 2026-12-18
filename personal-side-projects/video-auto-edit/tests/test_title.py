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


def test_capture_date_uses_japan_time_for_utc_creation_time(tmp_path):
    """Q-31: creation_time(UTC)をサーバーの時間帯で日付にすると、日本の 0〜9 時の撮影が前の日になっていた"""
    p = _mp4(tmp_path / "early.mp4", creation_time="2026-10-31T16:30:00.000000Z")    # 日本時間 11/1 01:30
    assert T.capture_date(p) == datetime.date(2026, 11, 1)
    assert T.capture_date(p, tz="UTC") == datetime.date(2026, 10, 31)                 # 時間帯は変えられる
    assert T.capture_date(_mp4(tmp_path / "late.mp4", creation_time="2026-11-01T14:59:00Z")) == datetime.date(2026, 11, 1)  # 23:59


def test_capture_date_prefers_the_offset_written_by_the_camera(tmp_path):
    """iPhone の com.apple.quicktime.creationdate は撮った場所の時刻と時差を持つ → その日付(旅先で撮っても、その土地の日付)"""
    cmd = ["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=c=gray:s=64x64:r=10:d=0.3",
           "-metadata", "com.apple.quicktime.creationdate=2026-10-31T23:30:00-0800",
           "-metadata", "creation_time=2026-11-01T07:30:00Z", "-movflags", "use_metadata_tags",
           "-c:v", "libx264", "-pix_fmt", "yuv420p", str(tmp_path / "la.mov")]
    subprocess.run(cmd, check=True)
    assert T.capture_date(str(tmp_path / "la.mov")) == datetime.date(2026, 10, 31)   # ロサンゼルスの 10/31 夜(東京なら 11/1 16:30)


def test_parse_metadata_times():
    assert T._parse("2026-11-01T14:29:29+0900").utcoffset() == datetime.timedelta(hours=9)
    assert T._parse("2026-11-01T05:29:29.000000Z").utcoffset() == datetime.timedelta(0)
    assert T._parse("2026-11-01 05:29:29").tzinfo is None
    assert T._parse("yesterday") is None

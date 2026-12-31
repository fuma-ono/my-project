"""Q-38: iOS 版(VAECore)との突き合わせの黄金の入出力を作る道具(tools/parity_fixtures.py)が動き、同じ結果を作ること"""
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))

import parity_fixtures as pf  # noqa: E402


def test_device_phraser_splits_like_vaecore():
    # VAECore の SubtitleLayout.phrases と同じ: ひらがな → それ以外の所、句読点の後で分け、句読点・長音の前では分けない
    p = pf.DevicePhraser()
    assert p.parse("公園に行く") == ["公園に", "行く"]
    assert p.parse("きょうは、ケーキを") == ["きょうは、", "ケーキを"]
    assert p.parse("すごーい！") == ["すごーい！"]
    assert "".join(p.parse("2026年11月1日の朝")) == "2026年11月1日の朝"


def test_fixed_measurer_matches_vaecore_approx_measure():
    m = pf.FixedMeasurer(70, 4)
    assert abs(m.width("あいう") - (3 * 70 * 1.04 + 8)) < 1e-9
    assert abs(m.width("ab") - (2 * 70 * 0.55 * 1.04 + 8)) < 1e-9


def test_edge_case_export_is_deterministic(tmp_path):
    a, b = tmp_path / "a", tmp_path / "b"
    for out in (a, b):
        pf.main(["export", "--cache", str(tmp_path / "none"), "--out", str(out), "--sets"])
    names = sorted(os.listdir(a))
    assert "EDGE-TALKS.json" in names and "EDGE-30CLIPS.json" in names
    for n in names:
        assert (a / n).read_bytes() == (b / n).read_bytes(), n
    fx = json.loads((a / "EDGE-TALKS.json").read_text(encoding="utf-8"))
    assert set(fx["expected"]) == {"vlog", "sns", "cinema"}
    exp = fx["expected"]["vlog"]
    assert exp["subtitles"] and exp["subtitle_stats"]["dropped_low_confidence"] == 1     # 確信度の低い文は出さない
    assert any("2026年11月1日" in "".join(e["lines"]) for e in exp["subtitles"])        # 漢数字の日付は算用数字
    assert not any("撮れてる" in "".join(e["lines"]) for e in exp["subtitles"])          # 撮影の確認は出さない

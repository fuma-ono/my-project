"""ハイライト PoC の構成判断(planner)の規則。モデルを使わず、特徴量を直接与えて確かめる"""
import os

import numpy as np

from vae.highlight import music, planner
from vae.highlight.analyze import CATEGORIES


def _clip(idx, n_frames, created, emb_dir, cat="scenery", sharp=200.0, bright=120.0, motion=3.0, faces=0, speech=(), shots=None):
    e = np.zeros(512, np.float32)
    e[emb_dir] = 1.0
    frames = [{"t": i / 2, "sharp": sharp, "bright": bright, "sat": 80, "motion": motion, "faces": faces, "face_area": 0.02 * faces,
               "appeal": 0.1, "loud": -30.0, "cat": {k: (0.9 if k == cat else 0.01) for k in CATEGORIES}} for i in range(n_frames)]
    return {"idx": idx, "name": f"c{idx}.mp4", "path": f"c{idx}.mp4", "duration": n_frames / 2, "width": 1080, "height": 1920,
            "has_audio": True, "created": created, "created_source": "metadata", "frames": frames,
            "emb": np.tile(e, (n_frames, 1)), "shots": shots or [(0, n_frames)], "speech": list(speech), "words": []}


def test_every_clip_contributes_and_chronological_order():
    clips = [_clip(0, 20, 1000, 0, "transport"), _clip(1, 20, 3000, 1, "food"), _clip(2, 20, 2000, 2, "people", faces=2)]
    edl = planner.plan(clips)
    used = [s["clip"] for s in edl["segments"]]
    assert set(used) == {0, 1, 2}                                # 撮った素材を無意味に捨てない
    order = [s["created"] for s in edl["segments"][1:]]
    assert order == sorted(order)                                # 冒頭の掴みを除き撮影順


def test_duplicate_takes_are_merged():
    clips = [_clip(0, 12, 1000, 5), _clip(1, 12, 1010, 5)]       # 同じ場面の撮り直し
    edl = planner.plan(clips)
    assert len({s["clip"] for s in edl["segments"]}) <= 2
    assert any("ほぼ同じ場面" in r["reason"] for r in edl["rejected"]) or len(edl["segments"]) == 2


def test_black_or_shaky_clip_is_dropped_but_others_kept():
    clips = [_clip(0, 16, 1000, 0), _clip(1, 16, 2000, 1, sharp=0.0, bright=0.0, motion=0.0)]
    edl = planner.plan(clips)
    assert {s["clip"] for s in edl["segments"]} == {0}
    assert any(r["clip"] == 1 and "除外" in r["reason"] for r in edl["rejected"])


def test_overlapping_ranges_are_not_used_twice():
    c = _clip(0, 40, 1000, 0, shots=[(0, 14), (8, 40)], speech=[(1.0, 9.0)])
    edl = planner.plan([c])
    segs = sorted(edl["segments"], key=lambda s: s["start"])
    for a, b in zip(segs, segs[1:]):
        assert b["start"] >= a["end"] - 1e-6                      # 同じ映像を2回出さない(重なりゼロ)


def test_cuts_snap_to_beats_and_speech_is_not_cut():
    bpm = 120
    beat = 60 / bpm
    clips = [_clip(0, 30, 1000, 0), _clip(1, 30, 2000, 1, speech=[(2.0, 6.3)], cat="people")]
    edl = planner.plan(clips, beat=beat)
    for s in edl["segments"]:
        n = s["dur"] / beat
        assert abs(n - round(n)) < 0.02 or s["end"] >= 15 - 1e-3       # 拍の整数倍(素材の終わりで詰まる場合を除く)
        if not s["speech"]:
            assert round(n) % 2 == 0
            assert s["dur"] >= planner.MIN_CUT_SEC - 1e-6 or s["end"] >= 15 - 1e-3   # 2 秒未満の細切れにしない
        else:
            assert s["start"] <= 2.0 + 1e-6 and s["end"] >= 6.3 - 1e-6   # 話の途中で切らない


def test_music_beat_grid():
    track, beats, downbeats, bpm = music.generate(10, "calm")
    assert track.shape[1] == 2 and len(track) >= 10 * music.SR
    assert abs(beats[1] - beats[0] - 60 / bpm) < 1e-9 and downbeats[1] == beats[4]
    assert np.abs(track).max() <= 0.81


def test_total_length_stays_near_target():
    clips = [_clip(i, 20, 1000 + i * 100, i) for i in range(8)]
    edl = planner.plan(clips, target=20.0, beat=0.5)
    assert len({s["clip"] for s in edl["segments"]}) == 8
    assert edl["total_sec"] <= 20.0 * 1.3


# ------------------------------------------------------------ Sonnet 版の予算と実行の制限(承認の条件)
import json  # noqa: E402

import pytest  # noqa: E402

from vae.highlight import planner_llm as pl  # noqa: E402


class _Usage:
    input_tokens, output_tokens, cache_read_input_tokens, cache_creation_input_tokens = 40000, 3000, 0, 0


class _Msg:
    stop_reason = "end_turn"
    usage = _Usage()
    _request_id = "req_test"

    def __init__(self, choice):
        self.content = [type("B", (), {"type": "text", "text": json.dumps(choice)})()]


class _Stream:
    def __init__(self, msg):
        self.msg = msg

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False

    def get_final_message(self):
        return self.msg


class FakeClient:
    def __init__(self, choice):
        self.calls = 0
        self.choice = choice
        self.messages = self

    def stream(self, **kw):
        self.calls += 1
        self.kw = kw
        return _Stream(_Msg(self.choice))


def _clips3():
    return [_clip(0, 20, 1000, 0, "scenery"), _clip(1, 20, 2000, 1, "food"), _clip(2, 20, 3000, 2, "people", faces=2)]


def test_llm_dry_run_sends_nothing(tmp_path):
    fc = FakeClient({})
    edl, info = pl.plan_with_llm(_clips3(), client=fc, run=False, ledger_path=str(tmp_path / "l.json"), with_images=False)
    assert edl is None and fc.calls == 0 and info["sent"] is False and info["estimate"]["jpy_worst"] > 0


def test_llm_budget_cap_blocks_and_ledger_records(tmp_path):
    led = str(tmp_path / "l.json")
    pl.save_ledger({"cap_jpy": 500.0, "runs": [{"jpy": 490.0}]}, led)                 # ほぼ使い切っている
    fc = FakeClient({})
    with pytest.raises(pl.BudgetExceeded):
        pl.plan_with_llm(_clips3(), client=fc, run=True, ledger_path=led, with_images=False)
    assert fc.calls == 0                                                              # 上限を超える見込みなら送らない


def test_llm_run_once_records_usage_and_builds_edl(tmp_path):
    led = str(tmp_path / "l.json")
    clips = _clips3()
    pl.planner.frame_scores(clips)
    cands = pl.planner.candidates(clips)
    pl.build_request(clips, cands, with_images=False)                          # id を振る
    choice = {"story": "テスト", "mood": "calm", "target_sec": 12, "segments": [
        {"id": cands[2]["id"], "reason": "掴み"}, {"id": cands[0]["id"], "reason": "景色", "role": "締め"},
        {"id": "c999", "reason": "存在しない"}, {"id": cands[2]["id"], "reason": "重複"}], "excluded": [{"id": cands[1]["id"], "reason": "同じ場面"}]}
    fc = FakeClient(choice)
    edl, info = pl.plan_with_llm(clips, cands=cands, client=fc, run=True, ledger_path=led, beat=0.5, with_images=False)
    assert fc.calls == 1 and info["sent"] and info["usage"]["status"] == "ok"
    assert [s["clip"] for s in edl["segments"]] == [cands[2]["clip"], cands[0]["clip"]]      # 順番は Sonnet の指示どおり
    assert len(edl["problems"]) == 2 and edl["story"] == "テスト"
    assert any("同じ場面" in r["reason"] for r in edl["rejected"])
    ledger = pl.load_ledger(led)
    assert len(ledger["runs"]) == 1 and ledger["runs"][0]["input_tokens"] == 40000 and ledger["runs"][0]["jpy"] > 0
    # 1回の費用: 入力 4万 × $2 + 出力 3千 × $10 = $0.11 ≒ 17 円
    assert abs(ledger["runs"][0]["usd"] - 0.11) < 1e-6
    kw = fc.kw                                                                         # 送り方の確認(承認の条件・API の仕様)
    assert kw["model"] == "claude-sonnet-5-5" and "temperature" not in kw and "tool_choice" not in kw


def test_llm_failure_is_not_retried_and_stays_counted(tmp_path):
    led = str(tmp_path / "l.json")

    class Boom(FakeClient):
        def stream(self, **kw):
            self.calls += 1
            raise RuntimeError("network")
    fc = Boom({})
    with pytest.raises(RuntimeError):
        pl.plan_with_llm(_clips3(), client=fc, run=True, ledger_path=led, with_images=False)
    assert fc.calls == 1                                                               # 自動で再実行しない
    r = pl.load_ledger(led)["runs"][0]
    assert r["status"] == "error" and r["jpy"] > 0                                     # 失敗でも最悪の見積もり分は計上し続ける


def test_llm_no_key_no_call(tmp_path, monkeypatch):
    monkeypatch.delenv("ANTHROPIC_API_KEY", raising=False)
    with pytest.raises(RuntimeError):
        pl.plan_with_llm(_clips3(), run=True, ledger_path=str(tmp_path / "l.json"), with_images=False)


def test_metrics_flags_duplicates_defects_and_speech_cuts():
    clips = [_clip(0, 20, 1000, 5, speech=[(2.0, 5.0)]), _clip(1, 20, 2000, 5), _clip(2, 20, 3000, 2, sharp=0.0, bright=0.0)]
    planner.frame_scores(clips)
    edl = {"segments": [
        {"clip": 0, "start": 2.5, "end": 4.0, "dur": 1.5, "cat": "scenery"},          # 話(2.0〜5.0)の途中で始まって切れる
        {"clip": 1, "start": 1.0, "end": 3.0, "dur": 2.0, "cat": "scenery"},          # clip0 とほぼ同じ映像
        {"clip": 2, "start": 0.0, "end": 2.0, "dur": 2.0, "cat": "scenery"}]}         # 真っ黒でぼやけている
    m = planner.metrics(clips, edl, beat=0.5)
    assert m["near_duplicate_pairs"] == 1 and m["defect_segments"] == 1 and m["speech_cut_segments"] == 1
    assert m["clips_used"] == 3 and m["beat_error"] == 0.0 and m["ends_with_scenery"]


# ------------------------------------------------------------ 実動画で見つかった問題(2026-11-22): 切れ目が多すぎる・字幕が崩れる
from vae.highlight import render as hrender  # noqa: E402


def test_trim_to_shot_never_straddles_a_cut():
    assert planner.trim_to_shot(11.5, 13.5, [12.35]) == (12.47, 13.5)            # 長い側(12.35〜13.5)だけを使い、切り替わりから離す
    assert planner.trim_to_shot(11.5, 13.5, []) == (11.5, 13.5)
    s, e = planner.trim_to_shot(10.0, 16.0, [12.0, 15.8])
    assert not any(s < c < e for c in (12.0, 15.8))


def test_candidates_do_not_cross_source_cuts_and_short_pieces_are_dropped():
    c = _clip(0, 30, 1000, 0)
    c["cuts"] = [7.0]                                                           # 15 秒の素材の 7 秒に切り替わり
    planner.frame_scores([c])
    for cand in planner.candidates([c]):
        assert not (cand["start"] + 0.2 < 7.0 < cand["end"] - 0.2)
        assert cand["end"] - cand["start"] >= 2.0 - 1e-3                        # 2 秒未満の細切れは候補にしない


def test_beat_snap_stays_inside_the_shot():
    c = _clip(0, 40, 1000, 0)
    c["cuts"] = [10.0]
    seg = {"clip": 0, "start": 7.6, "end": 9.8, "speech": False, "dur": 2.2}
    planner.snap_to_beats([seg], [c], 0.5)
    assert seg["end"] <= 10.0 - planner.CUT_MARGIN + 1e-6                       # 次の切り替わりの手前まで


def test_segment_count_is_limited():
    clips = [_clip(0, 60, 1000, 0)]
    clips[0]["shots"] = [(i * 8, i * 8 + 8) for i in range(7)]
    edl = planner.plan(clips, target=12.0, beat=0.5)
    assert len(edl["segments"]) <= max(1, int(12.0 / planner.MIN_SEC_PER_CUT))


def test_subtitles_only_for_confident_sentences():
    clip = {"tsegments": [{"s": 0.0, "e": 2.0, "text": "確か"}, {"s": 2.0, "e": 4.0, "text": "怪しい"}, {"s": 4.0, "e": 6.0, "text": "ほぼ確か"}],
            "words": [{"s": 0.1, "e": 0.5, "w": "は", "p": 0.95}, {"s": 0.6, "e": 1.0, "w": "い", "p": 0.9},
                      {"s": 2.1, "e": 2.5, "w": "え", "p": 0.4}, {"s": 2.6, "e": 3.0, "w": "ん", "p": 0.9},
                      {"s": 4.1, "e": 4.5, "w": "ふ", "p": 0.99}, {"s": 4.6, "e": 5.0, "w": "む", "p": 0.01}]}
    groups, dropped = hrender.confident_words(clip, 0.0, 6.0)
    assert [[w["w"] for w in g] for g in groups] == [["は", "い"]] and dropped == 2   # 平均が低い文・1語でも極端に低い文は出さない


def test_boundary_words_are_not_duplicated_across_sentences():
    """実動画(2026-11-22): 文の境目の語が前後の両方の文に入り、字幕が「じゃあ、じゃあ」「これは、これは、これは」になった"""
    clip = {"tsegments": [{"s": 0.0, "e": 1.0, "text": "a"}, {"s": 1.0, "e": 2.0, "text": "b"}],
            "words": [{"s": 0.0, "e": 0.8, "w": "あ", "p": 0.9}, {"s": 0.9, "e": 1.2, "w": "じゃあ、", "p": 0.9},   # 境目(1.0 をまたぐ)
                      {"s": 1.3, "e": 2.0, "w": "い", "p": 0.9}]}
    groups, _ = hrender.confident_words(clip, 0.0, 2.0)
    flat = [w["w"] for g in groups for w in g]
    assert flat.count("じゃあ、") == 1 and flat == ["あ", "じゃあ、", "い"]


def test_natural_edges_start_at_shot_start_and_leave_lead_in():
    s, e = planner.natural_edges(25.8, 34.0, [25.06], 35.5, speech=True)          # 場面の先頭(25.06 の切り替わり)のすぐ近くから選ばれたなら、先頭から使う
    assert abs(s - 25.18) < 1e-6 and e <= 35.5
    s2, e2 = planner.natural_edges(20.0, 23.0, [10.0], 35.5, speech=True)         # 場面の先頭から遠い区間は動かさず、話の前に助走だけ
    assert abs(s2 - 19.5) < 1e-6 and abs(e2 - 23.4) < 1e-6
    assert planner.natural_edges(20.0, 23.0, [10.0], 35.5, speech=False) == (20.0, 23.0)   # 話が無ければ助走・余韻は付けない


def test_dedupe_repeats_removes_stutter_but_keeps_short_words():
    W = lambda *t: [{"w": x} for x in t]
    f = lambda ws: "".join(w["w"] for w in hrender.dedupe_repeats(ws))
    assert f(W("これ", "は", "、", "これ", "は", "何", "でしょう")) == "これは何でしょう"          # 最初のコピーを外し、後ろに続く言葉を残す
    assert f(W("パ", "ック、", "パ", "ック")) == "パック"
    assert f(W("はい", "はい")) == "はいはい"                                  # 2 文字の繰り返し(相づち)は残す
    assert f(W("じゃあ", "、", "いただき", "ます")) == "じゃあ、いただきます"


def test_very_short_fragments_are_not_subtitled():
    clip = {"tsegments": [{"s": 0.0, "e": 0.4, "text": "断片"}, {"s": 1.0, "e": 2.5, "text": "文"}],
            "words": [{"s": 0.0, "e": 0.2, "w": "パ", "p": 0.99}, {"s": 0.2, "e": 0.4, "w": "ック", "p": 0.99},
                      {"s": 1.0, "e": 1.5, "w": "ほ", "p": 0.9}, {"s": 1.5, "e": 2.4, "w": "ん", "p": 0.9}]}
    groups, dropped = hrender.confident_words(clip, 0.0, 3.0)
    assert [[w["w"] for w in g] for g in groups] == [["ほ", "ん"]] and dropped == 1


def test_llm_runs_only_once(tmp_path):
    """オーナーの条件: 実際に送るのは1回だけ。失敗した後の再実行も止める"""
    from vae.highlight import planner_llm as pl
    led = pl.load_ledger(str(tmp_path / "none.json"))
    est = {"jpy_worst": 10.0}
    pl.check_budget(est, led)                                   # 最初は通る
    led["runs"].append({"status": "error", "jpy": 10.0})
    with pytest.raises(pl.BudgetExceeded):
        pl.check_budget(est, led)


def test_llm_default_ledger_is_in_repo_docs():
    from vae.highlight import planner_llm as pl
    assert pl.LEDGER.endswith(os.path.join("docs", "autonomous-hq", "llm_ledger.json")) or os.environ.get("VAE_LLM_LEDGER")


def test_best_window_at_the_end_of_a_clip_is_not_lost():
    """動画の終端に掛かって2秒未満になった窓で、素材ごと候補が消えていた(実動画 scene1)。手前に伸ばして残す"""
    c = _clip(0, 25, 1000, 0)                                    # 25 フレーム = 12.5 秒
    c["duration"] = 12.379                                       # 実際の長さは、最後のフレームより少し短い
    for i, f in enumerate(c["frames"]):
        f["sharp"] = 400.0 if i >= 21 else 20.0                  # 一番良い窓は、ちょうど終端の 4 フレーム(10.5 秒から)
    planner.frame_scores([c])
    cands = planner.candidates([c])
    assert cands and all(x["end"] - x["start"] >= 2.0 - 1e-3 for x in cands)
    assert max(x["end"] for x in cands) <= 12.379 + 1e-6


def test_adjacent_or_overlapping_pieces_of_one_clip_are_merged():
    """同じ動画の 0.0〜2.5 秒 と 2.0〜9.1 秒 を別々に採ると、0.5 秒の同じ映像が2回出る。1つにつなぐ"""
    a = {"clip": 0, "start": 0.0, "end": 2.5, "dur": 2.5, "score": 1.4, "speech": True, "faces": 8}
    b = {"clip": 0, "start": 2.0, "end": 9.1, "dur": 7.1, "score": 0.45, "speech": True, "faces": 6}
    c = {"clip": 1, "start": 0.0, "end": 2.5, "dur": 2.5, "score": 0.4, "speech": False, "faces": 0}
    reasons = {id(a): "採用", id(b): "採用", id(c): "採用"}
    out = planner.merge_adjacent([b, c, a], reasons)
    assert len(out) == 2
    m = next(s for s in out if s["clip"] == 0)
    assert (m["start"], m["end"]) == (0.0, 9.1) and m["score"] == 1.4 and "つないだ" in reasons[id(m)]
    assert reasons[id(b)].startswith("統合")                      # つないで消えた側は「採用」のままにしない


def test_weak_pieces_are_not_used_just_to_fill_the_target_length():
    """長さの目標を満たすために、評価の低い区間を足さない(短くても、良い素材だけの動画にする)"""
    good = _clip(0, 16, 1000, 0, sharp=300.0, faces=2)
    weak = _clip(1, 16, 2000, 1, sharp=30.0, bright=50.0, motion=30.0)
    planner.frame_scores([good, weak])
    edl = planner.plan([good, weak], target=40.0)
    extra = [s for s in edl["segments"] if s["clip"] == 1 and s["score"] < planner.FILL_MIN_SCORE]
    assert len(extra) <= 1                                         # 弱い動画は、代表の1区間まで(それ以上は足さない)


def test_speech_pieces_close_together_are_merged_to_not_cut_a_conversation():
    a = {"clip": 0, "start": 6.0, "end": 8.0, "dur": 2.0, "score": 0.5, "speech": True, "faces": 4}
    b = {"clip": 0, "start": 8.4, "end": 10.5, "dur": 2.1, "score": 0.3, "speech": True, "faces": 4}
    out = planner.merge_adjacent([a, b], {id(a): "", id(b): ""})
    assert len(out) == 1 and (out[0]["start"], out[0]["end"]) == (6.0, 10.5)
    # 片方が会話でないなら、間隔 0.4 秒では結合しない(結合は元の辞書を更新するので、新しく作る)
    p = {"clip": 0, "start": 6.0, "end": 8.0, "dur": 2.0, "score": 0.5, "speech": False, "faces": 4}
    q = {"clip": 0, "start": 8.4, "end": 10.5, "dur": 2.1, "score": 0.3, "speech": True, "faces": 4}
    assert len(planner.merge_adjacent([p, q], {})) == 2


def test_single_clip_is_not_cut_down_to_a_tiny_video(monkeypatch):
    """1 本の素材で、代表の区間だけが採られ、他は『評価が低い』として退けられて、2 秒の動画になっていた(実動画 REAL-1 の後退)。
    完成が最低の長さに満たないうちは、評価が低くても足す。評価の値は素材全体の相対値なので、下限を上げて『弱い候補』を作る"""
    n, bounds = 54, [0, 6, 22, 38, 54]
    c = _clip(0, n, 1000, 0, shots=[(a, b) for a, b in zip(bounds, bounds[1:])])
    for k, (a, b) in enumerate(zip(bounds, bounds[1:])):
        e = np.zeros(512, np.float32)
        e[k] = 1.0
        c["emb"][a:b] = e                                       # 場面ごとに別の絵(同じ場面として重複除外されない)
        for i in range(a, b):
            c["frames"][i]["sharp"] = 300.0 if k == 0 else 100.0   # 最初の場面だけが良く、他は評価が下限を下回る
    monkeypatch.setattr(planner, "FILL_MIN_SCORE", 0.5)
    monkeypatch.setattr(planner, "MIN_OUTPUT_SEC", 0.0)
    tiny = planner.plan([c], target=15.0)["total_sec"]            # 最低の長さの規則が無いとき(以前の動き)
    monkeypatch.setattr(planner, "MIN_OUTPUT_SEC", 8.0)
    edl = planner.plan([c], target=15.0)
    assert tiny < 8.0 and edl["total_sec"] >= 8.0 - 0.5
    assert any("短すぎる" in s["reason"] or "つないだ" in s["reason"] for s in edl["segments"])   # 足した区間は、そのまま、または隣と 1 つにつながって残る


# ------------------------------------------------------------ Q-04(2026-12-06): 文(ASR の区切り)の途中でカットしない
from vae import quality  # noqa: E402


def _talk_clip(tsegs, speech=((2.0, 6.3),), n=40, shots=None, cuts=None):
    c = _clip(0, n, 1000, 0, cat="people", faces=1, speech=speech, shots=shots)
    c["tsegments"] = [{"s": a, "e": b, "text": "x"} for a, b in tsegs]
    c["cuts"] = list(cuts or [])
    return c


def test_sentence_edges_extend_a_cut_sentence_to_its_ends():
    c = _talk_clip([(1.2, 4.0), (4.1, 8.5)])
    s, e = planner.sentence_edges(1.5, 6.7, c)
    assert planner.cuts_sentence(1.5, 6.7, c) == 2           # 修正前の区間: 始まりも終わりも文の途中
    assert (s, e) == (1.05, 8.65) and planner.cuts_sentence(s, e, c) == 0


def test_sentence_edges_drop_the_sentence_when_the_shot_ends_inside_it():
    """文が場面の切り替わりをまたぐ(外へ広げられない)ときは、その文を内側に外す。短くなりすぎるなら、そのまま"""
    c = _talk_clip([(1.0, 3.0), (5.0, 9.0)])
    s, e = planner.sentence_edges(0.5, 7.0, c, lo=0.0, hi=7.5)
    assert (s, e) == (0.5, 4.85) and planner.cuts_sentence(s, e, c) == 0
    s, e = planner.sentence_edges(4.0, 6.0, c, lo=0.0, hi=7.5)   # 外すと 2 秒未満になる: 素材ごと消さない
    assert (s, e) == (4.0, 6.0)


def test_plan_never_cuts_an_asr_sentence_even_when_vad_is_shorter():
    """VAD の発話区間(2.0〜6.3 秒)より、文字起こしの文(1.2〜4.0、4.1〜8.5 秒)が長いとき、
    以前は VAD に合わせて切るため、文の途中で始まり・終わっていた(SYN-1・REAL-3 の『文の途中』)"""
    for beat in (None, 0.5, 60 / 92):
        clips = [_talk_clip([(1.2, 4.0), (4.1, 8.5)]), _clip(1, 30, 2000, 1)]
        edl = planner.plan(clips, beat=beat)
        assert quality.speech_cuts(clips, edl) == 0, (beat, [(s["start"], s["end"]) for s in edl["segments"]])
        talk = [s for s in edl["segments"] if s["clip"] == 0]
        assert talk and talk[0]["start"] <= 1.2 + planner.SENT_MARGIN and talk[0]["end"] >= 8.5 - planner.SENT_MARGIN


def test_beat_snap_does_not_push_an_edge_into_the_next_sentence():
    c = _talk_clip([(1.0, 3.0), (3.6, 7.0)])
    seg = {"clip": 0, "start": 0.85, "end": 3.15, "speech": True}      # 1 つ目の文だけ。次の文は 3.6 秒から
    planner.snap_to_beats([seg], [c], beat=1.0)                        # 拍に合わせると 3.85 秒まで伸び、次の文に掛かる
    assert planner.cuts_sentence(seg["start"], seg["end"], c) == 0 and seg["start"] <= 1.0 and seg["end"] >= 3.0


# ------------------------------------------------------------ Q-03(2026-12-06、Owner 承認): 映像として使えない動画は除外する
def test_dark_clip_with_talk_is_excluded_even_as_the_clips_only_piece():
    """以前は『各動画の最良の候補は、はっきりした欠陥(ぶれ・ぼけ)が無ければ残す』ため、
    暗いだけの動画(鮮明さは十分)が代表として採用され、完成動画が暗い映像で始まった(REAL-3 の冒頭 7.6 秒)"""
    good = _clip(0, 30, 2000, 0)
    dark = _clip(1, 30, 1000, 1, bright=12.0, speech=[(1.0, 6.0)], cat="people")      # 撮影は先 = 以前は冒頭に来た
    edl = planner.plan([good, dark])
    assert {s["clip"] for s in edl["segments"]} == {0}
    assert edl["clips_excluded_unusable"] == [1] and edl["warning"] is None
    assert all("使えない動画" in r["reason"] for r in edl["rejected"] if r["clip"] == 1)


def test_only_the_usable_part_of_a_half_dark_clip_is_used():
    c = _clip(0, 40, 1000, 0, shots=[(0, 20), (20, 40)])
    for f in c["frames"][:20]:
        f["bright"] = 10.0                                                    # 前半 10 秒は真っ暗
    edl = planner.plan([c])
    assert edl["segments"] and all(s["start"] >= 10.0 - 1e-6 for s in edl["segments"])
    assert not edl["clips_excluded_unusable"]


def test_sharp_fast_action_is_not_excluded_but_blurry_shaking_is():
    """動きが大きくても鮮明なら使う(スポーツ・乗り物)。動きが大きく、ぼやけている(振り回し)なら除く"""
    calm = _clip(0, 20, 1000, 0)
    action = _clip(1, 20, 2000, 1, motion=60.0, sharp=4000.0, cat="sports")
    shaky = _clip(2, 20, 3000, 2, motion=60.0, sharp=50.0)
    edl = planner.plan([calm, action, shaky])
    assert 1 in {s["clip"] for s in edl["segments"]}
    assert edl["clips_excluded_unusable"] == [2]


# ------------------------------------------------------------ Q-06(2026-12-06): スポーツ・イベントの場面
def test_sports_and_event_are_scene_categories_weighted_as_highlights():
    from vae.highlight.analyze import CATEGORIES as C
    assert "sports" in C and "event" in C and "イベント" not in " ".join(C["indoor"][1])
    assert planner.CAT_WEIGHT["sports"] >= planner.CAT_WEIGHT["scenery"] and planner.CAT_WEIGHT["event"] > planner.CAT_WEIGHT["indoor"]


def test_sharp_fast_action_is_chosen_even_when_its_appeal_is_low():
    """UGC-SPORT のパラグライダー: 鮮明(sharp 4700)だが動きが大きい(motion 48)。以前は評価で -2 点され、
    『動き 40 超 = 欠陥』として各動画の代表からも外れ、1 秒も使われなかった"""
    calm = [_clip(i, 20, 1000 * (i + 1), i, faces=1) for i in range(3)]
    action = _clip(3, 20, 5000, 3, motion=48.0, sharp=4700.0, cat="sports")
    for f in action["frames"]:
        f["appeal"] = -0.3
    edl = planner.plan(calm + [action])
    assert 3 in {s["clip"] for s in edl["segments"]}


def test_camera_swing_is_not_mistaken_for_cuts_but_real_cuts_are_kept():
    from vae.highlight.analyze import hard_cuts
    swing = [round(0.3 + 0.2 * i, 2) for i in range(80)]                  # パラグライダー: 0.2 秒ごとに「場面変化」
    assert hard_cuts(swing) == []
    assert hard_cuts([4.1, 14.8]) == [4.1, 14.8]                           # 編集済みの動画の本当の切り替わり
    assert hard_cuts([4.1, 4.2, 14.8]) == [4.1, 14.8]                     # 切り替わり + 直後の 1 コマ
    assert hard_cuts([2.0] + swing[40:]) == [2.0]                         # 動きの前の切り替わりは残す


def test_a_real_cut_inside_fast_motion_is_kept():
    """UGC-VLOG の湖 → 岸辺: 切り替わりの直後にカメラが動き、7 回の「場面変化」のひと続きになった。
    以前は丸ごと捨てて、区間が切り替わりをまたいだ"""
    from vae.highlight.analyze import hard_cuts
    n = 40
    emb = np.zeros((n, 4))
    emb[:, 0] = 1.0
    emb[37:] = [0.6, 0.8, 0, 0]                                            # 18.5 秒から別の場面(類似度 0.6)
    burst = [18.7, 18.77, 18.97, 19.17, 19.37, 19.57, 19.77]
    assert hard_cuts(burst, emb) == [18.7]
    assert hard_cuts([round(0.3 + 0.2 * i, 2) for i in range(80)], np.tile([1.0, 0, 0, 0], (n, 1))) == []   # 同じ場面の振り回し


def test_a_still_image_without_talk_is_kept_short():
    """Q-08: 止まった画(写真・静止した映像)を長く使うと、動画が止まって見える"""
    still = _clip(0, 16, 1000, 0, motion=0.0, faces=1)
    planner.frame_scores([still])
    cands = planner.candidates([still])
    assert cands and all(c["end"] - c["start"] <= 2.0 + 1e-6 for c in cands)
    talk = _clip(0, 16, 1000, 0, motion=0.0, faces=1, speech=[(1.0, 6.0)])
    planner.frame_scores([talk])
    assert max(c["end"] - c["start"] for c in planner.candidates([talk])) >= 5.0      # 話している間は切らない


def test_blurry_shaking_still_scores_lower_than_sharp_action():
    sharp = _clip(0, 10, 1000, 0, motion=60.0, sharp=4000.0)
    blurry = _clip(1, 10, 2000, 1, motion=60.0, sharp=100.0)
    planner.frame_scores([sharp, blurry])
    gap = sharp["frames"][0]["score"] - blurry["frames"][0]["score"]
    assert gap > 1.5                                   # 鮮明さの差だけでなく、ぶれの減点(2 点)がほぼ丸ごと効く


def test_when_every_clip_is_unusable_the_best_one_is_used_with_a_warning():
    a = _clip(0, 20, 1000, 0, bright=10.0)
    b = _clip(1, 20, 2000, 1, bright=25.0)
    edl = planner.plan([a, b])
    assert edl["segments"] and {s["clip"] for s in edl["segments"]} == {1} and edl["warning"]


# ------------------------------------------------------------ Q-05(2026-12-06): 暗い場面の露出補正
def test_exposure_gamma_lifts_only_dark_segments():
    f = lambda b: [{"bright": b}] * 4                                     # noqa: E731
    assert hrender.exposure_gamma(f(120.0)) == 1.0 and hrender.exposure_gamma(f(85.0)) == 1.0   # 十分に明るい
    assert hrender.exposure_gamma(f(3.0)) == 1.0                         # 真っ黒は持ち上げない(見えるものが無い)
    g50, g70 = hrender.exposure_gamma(f(50.0)), hrender.exposure_gamma(f(70.0))
    assert 1.0 < g70 < g50 <= hrender.EXPO_MAX_GAMMA


def test_dark_segment_is_rendered_brighter(tmp_path):
    import subprocess
    src = str(tmp_path / "dark.mp4")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "color=c=0x2d2d2d:s=320x180:d=2:r=30",
                    "-c:v", "libx264", "-pix_fmt", "yuv420p", src], check=True)

    def mean_luma(path):
        raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vf", "scale=64:36,format=gray", "-frames:v", "1",
                              "-f", "rawvideo", "-"], check=True, capture_output=True).stdout
        return float(np.frombuffer(raw, np.uint8).mean())

    seg = {"start": 0.0, "end": 1.5, "dur": 1.5}
    g = hrender.exposure_gamma([{"bright": mean_luma(src)}])
    plain, lifted = str(tmp_path / "plain.mp4"), str(tmp_path / "lifted.mp4")
    hrender._segment(src, seg, 320, 180, plain)
    hrender._segment(src, seg, 320, 180, lifted, gamma=g)
    assert g > 1.0 and mean_luma(lifted) > mean_luma(plain) + 20


def test_sharp_fast_motion_stays_one_shot_but_blurry_whip_pan_splits():
    """Q-09: 鮮明な速い動き(スポーツ)は 1 つの場面として続け、ぶれた振り回しと意味の変化では区切る"""
    from vae.highlight.analyze import shots_from_embeddings
    n = 20
    emb = np.zeros((n, 512), np.float32)
    emb[:, 0] = 1.0
    emb[14:, 0], emb[14:, 1] = 0.0, 1.0                                    # 14 フレーム目で別の場面
    stats = [{"motion": 55.0, "sharp": 3000.0} for _ in range(n)]          # ずっと鮮明で速い動き
    assert shots_from_embeddings(emb, stats) == [(0, 14), (14, 20)]
    stats[6] = {"motion": 60.0, "sharp": 40.0}                             # 6 フレーム目だけ、ぶれた振り回し
    assert shots_from_embeddings(emb, stats) == [(0, 6), (6, 14), (14, 20)]


def test_long_shot_gives_several_candidates():
    """Q-09: 長い 1 つの場面(スポーツの連続した動きなど)からも、複数の候補を作る"""
    c = _clip(0, 40, 1000, 0)                                              # 20 秒、場面は 1 つ
    planner.frame_scores([c])
    cands = planner.candidates([c])
    assert len(cands) >= 3
    spans = sorted((x["start"], x["end"]) for x in cands)
    assert all(b <= a2 + 1e-6 for (_, b), (a2, _) in zip(spans, spans[1:]))  # 候補どうしは重ならない


def test_shot_pieces_also_split_at_detected_cuts():
    c = _clip(0, 40, 1000, 0)
    c["cuts"] = [7.0]
    assert list(planner.shot_pieces(c)) == [(0, 14), (14, 40)]


def test_speech_at_clip_end_still_lands_on_the_beat():
    """Q-09(SYN-1): 話が動画の終わりまで続くと拍の倍数にできず、後のカットがすべて拍からずれた。話の無い端を削ってそろえる"""
    c = _clip(0, 23, 1000, 0, speech=[(0.5, 11.2)])                      # 11.5 秒、話は 0.5〜11.2 秒
    beat = 60 / 92
    seg = {"clip": 0, "start": 0.0, "end": 11.5, "speech": True, "dur": 11.5}
    planner.snap_to_beats([seg], [c], beat)
    n = seg["dur"] / beat
    assert abs(n - round(n)) < 0.01                                       # 拍の倍数
    assert seg["start"] <= 0.5 + 1e-6 and seg["end"] >= 11.2 - 1e-6       # 話は切らない


def test_speech_is_not_trimmed_when_it_fills_the_whole_clip():
    c = _clip(0, 23, 1000, 0, speech=[(0.0, 11.5)])
    seg = {"clip": 0, "start": 0.0, "end": 11.5, "speech": True, "dur": 11.5}
    planner.snap_to_beats([seg], [c], 60 / 92)
    assert seg["start"] == 0.0 and seg["end"] == 11.5                      # 拍より話を優先する


def test_filling_does_not_overshoot_the_target():
    """Q-09: 目標の長さに近いときは、大きく超える区間を足さない(足した後に他の区間を削ることになる)"""
    c0 = _clip(0, 60, 1000, 0)
    for k in range(6):                                                    # 30 秒の 1 場面。5 秒ごとに違う画
        c0["emb"][k * 10:(k + 1) * 10] = 0
        c0["emb"][k * 10:(k + 1) * 10, 10 + k] = 1
    edl = planner.plan([c0, _clip(1, 20, 2000, 1), _clip(2, 6, 3000, 2)], target=15.0)
    # 各動画の代表で 13 秒。5 秒の区間を足すと 18 秒になり、足した後に全体を削ることになる
    assert [(s["start"], s["end"]) for s in edl["segments"]] == [(0.0, 5.0), (0.0, 5.0), (0.0, 3.0)]
    assert not any("短縮" in s["reason"] for s in edl["segments"])


def test_match_gammas_softens_only_large_brightness_steps():
    """Q-11: カットの前後で明るさが大きく違うときだけ、両側を少しずつ寄せる"""
    g = hrender.match_gammas([(137.0, 126.0, 148.0), (100.0, 100.0, 100.0)], [1.0, 1.0])
    assert g[0] < 1.0 < g[1]                                               # 明るい方を少し暗く、暗い方を少し明るく
    after = [hrender._lifted(137.0, g[0]), hrender._lifted(100.0, g[1])]
    assert 137.0 - hrender.MATCH_MAX - 1e-6 <= after[0] < 137.0 and 100.0 < after[1] <= 100.0 + hrender.MATCH_MAX + 1e-6
    assert hrender.match_gammas([(120.0, 120.0, 120.0), (100.0, 100.0, 100.0)], [1.0, 1.0]) == [1.0, 1.0]   # 小さな差はそのまま
    assert hrender.match_gammas([(20.0, 20.0, 20.0), (150.0, 150.0, 150.0)], [1.0, 1.0])[0] == 1.0          # とても暗い区間(夜景など)は動かさない


def test_frozen_tail_of_moving_footage_is_not_used():
    """Q-13(UGC-VLOG): 元動画の途中で画が止まっている部分を、動いている場面に続けて 3 秒使い、再生が止まったように見えた"""
    c = _clip(0, 20, 1000, 0, motion=20.0)                                 # 10 秒
    for f in c["frames"][12:]:
        f["motion"] = 0.0                                                  # 6 秒目から止まった画(動画の大半は動いている)
    planner.frame_scores([c])
    for x in planner.candidates([c]):
        ia, ib = int(x["start"] * 2), int(x["end"] * 2)
        moving = [f["motion"] for f in c["frames"][ia:ib]]
        if moving[0] >= planner.STILL_MOTION:
            tail = len(moving) - max(i for i, m in enumerate(moving) if m >= planner.STILL_MOTION) - 1
            assert tail / 2 <= planner.STILL_EDGE_SEC + 1e-6               # 動いている区間の後ろに、止まった画を長く続けない
        else:
            assert x["end"] - x["start"] <= planner.STILL_MAX_SEC + 1e-6   # 止まった画だけの候補は 2 秒まで(Q-08)


def test_a_weak_scene_is_shortened_to_make_room_for_a_better_one():
    """Q-12、C-03: 各動画の代表だけで長さが埋まるときも、平凡な場面を長く見せるより、
    その場面を短くして良い場面をもう 1 つ入れる(Owner の比較で「庭 2 秒 + 自撮りもう 1 場面」を選んだ)"""
    a = _clip(0, 20, 1000, 0, "people", faces=1, shots=[(0, 10), (14, 20)])   # 良い動画。5 秒と 3 秒の、離れた 2 場面
    a["emb"][10:] = 0
    a["emb"][10:, 7] = 1
    b = _clip(1, 10, 2000, 1, "transport", sharp=30.0)                         # 平凡な動画(5 秒)
    edl = planner.plan([a, b], target=9.5)
    assert any(s["clip"] == 0 and s["start"] >= 7.0 for s in edl["segments"])          # 良い動画の 2 場面目を使う
    weak = [s for s in edl["segments"] if s["clip"] == 1]
    assert len(weak) == 1 and weak[0]["end"] - weak[0]["start"] < 5.0 - 1e-6          # 平凡な場面は短くした
    assert weak[0]["end"] - weak[0]["start"] >= planner.MIN_CUT_SEC - 1e-6
    assert not any("全体の長さに合わせて短縮" in s["reason"] for s in edl["segments"])    # 他の場面までそろって削らない


def test_blurry_footage_of_the_floor_is_unusable_but_sharp_ground_is_kept():
    """Q-16(IMG_4217): 会話は入っているが、映像は暗くぶれた床だけ。暗さ・鮮明さの閾値に掛からず 10 秒採用していた"""
    floor = _clip(0, 20, 1000, 0, "indoor", sharp=21.0, bright=63.0, motion=22.0)
    for f in floor["frames"]:
        f["ground"] = True                                               # 場面の種類のどれより床・地面に近い
    rocks = _clip(1, 20, 2000, 1, "nature", sharp=3000.0, motion=20.0)  # 意図して撮った鮮明な足元(岩場)
    for f in rocks["frames"]:
        f["ground"] = True
    good = _clip(2, 20, 3000, 2, "scenery")
    assert planner.frame_unusable(floor["frames"][0]) and not planner.frame_unusable(rocks["frames"][0])
    edl = planner.plan([floor, rocks, good])
    used = {s["clip"] for s in edl["segments"]}
    assert 0 not in used and {1, 2} <= used
    assert 0 in edl["clips_excluded_unusable"]


def test_sharp_footage_of_only_the_ground_is_not_treated_as_a_highlight():
    """Q-17(UGC-DAILY の 62fc): 鮮明に映った地面ばかりの映像を、評価のいちばん高い場面として使っていた。
    使えない映像ではない(足元の岩場などは残す)が、見どころとしては下げ、同じ動画の景色の部分を選ぶ"""
    walk = _clip(0, 40, 1000, 0, "scenery", sharp=3000.0)                 # 前半は鮮明な地面、後半は景色
    for i, f in enumerate(walk["frames"]):
        if i < 20:
            f["ground"], f["ground_margin"] = True, 0.07                    # 種類の判定は「風景」だが、地面ばかり
        else:
            f["ground"], f["ground_margin"] = False, -0.05
            f["cat"] = {k: (0.9 if k == "nature" else 0.01) for k in CATEGORIES}   # 種類の重みは風景より少し低い
    other = _clip(1, 20, 1060, 1, "food")
    planner.frame_scores([walk, other])
    assert walk["frames"][5]["score"] < walk["frames"][30]["score"]
    assert not planner.frame_unusable(walk["frames"][5])                   # 鮮明な地面は、使えない映像ではない
    edl = planner.plan([walk, other])
    seg = [s for s in edl["segments"] if s["clip"] == 0]
    assert seg and all(s["start"] >= 10.0 - 1e-6 for s in seg)              # 景色の部分(10 秒以降)を使う


def test_a_title_card_is_not_treated_as_a_highlight():
    """Q-18(UGC-DAILY の 3744): 題字だけの画面を「スポーツ」と分類し、評価の高い場面として使っていた。同じ動画の人の場面を選ぶ"""
    vlog = _clip(0, 40, 1000, 0, "sports")                                 # 前半は題字(種類の判定は「スポーツ」)、後半は人
    for i, f in enumerate(vlog["frames"]):
        if i < 20:
            f["text_margin"] = 0.13
        else:
            f["text_margin"] = -0.05
            f["cat"] = {k: (0.9 if k == "people" else 0.01) for k in CATEGORIES}   # 種類の重みはスポーツより低い
    other = _clip(1, 20, 1060, 1, "food")
    planner.frame_scores([vlog, other])
    assert vlog["frames"][5]["score"] < vlog["frames"][30]["score"]
    edl = planner.plan([vlog, other])
    seg = [s for s in edl["segments"] if s["clip"] == 0]
    assert seg and all(s["start"] >= 10.0 - 1e-6 for s in seg)              # 人の部分(10 秒以降)を使う


def test_a_clip_with_little_to_show_is_kept_short(monkeypatch):
    """Q-15(UGC-VERT の庭 4730): どの動画からも 1 場面は使うが、見どころの少ない動画を 4 秒見せていた。
    Owner の比較(C-03)では「庭 2 秒」を選んだ。評価の低い代表は短くし、良い場面に時間を回す"""
    a = _clip(0, 20, 1000, 0, "scenery")
    b = _clip(1, 20, 1060, 1, "people", faces=1)
    weak = _clip(2, 20, 1120, 2, "transport")                              # 平凡な庭の映像
    base = {0: 1.0, 1: 1.6, 2: 0.15}                                       # 評価は低いが、捨てるほどではない(0 以上)

    def fake_scores(clips, *a, **k):
        for c in clips:
            for f in c["frames"]:
                f["score"], f["top"] = base[c["idx"]], max(f["cat"], key=f["cat"].get)
    monkeypatch.setattr(planner, "frame_scores", fake_scores)
    edl = planner.plan([a, b, weak])
    seg = [s for s in edl["segments"] if s["clip"] == 2]
    assert len(seg) == 1                                                   # 撮った素材として残す
    assert seg[0]["end"] - seg[0]["start"] <= planner.WEAK_REP_SEC + 1e-6
    assert any(s["end"] - s["start"] > planner.MIN_CUT_SEC + 1e-6 for s in edl["segments"] if s["clip"] != 2)


def test_still_picture_slowly_zooms_in_and_moving_footage_does_not(tmp_path):
    """止まった画をそのまま映すと、動画が止まったように見える(Q-08・Q-13)。ゆっくり寄って画に動きを付ける(Ken Burns)"""
    import subprocess
    still = [{"motion": 0.0}] * 6
    moving = [{"motion": 20.0}] * 6
    assert hrender.wants_ken_burns(still, 3.0) and not hrender.wants_ken_burns(moving, 3.0)
    assert not hrender.wants_ken_burns(still, 1.0)                         # 短すぎる区間には使わない
    src = str(tmp_path / "still.mp4")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=320x180:d=3:r=30,trim=end_frame=1,loop=89:1",
                    "-c:v", "libx264", "-pix_fmt", "yuv420p", src], check=True)

    def frame(path, i):
        raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vf", f"select=eq(n\\,{i}),scale=80:45,format=gray",
                              "-frames:v", "1", "-f", "rawvideo", "-"], check=True, capture_output=True).stdout
        return np.frombuffer(raw, np.uint8).astype(float)

    seg = {"start": 0.0, "end": 2.0, "dur": 2.0}
    plain, zoomed = str(tmp_path / "plain.mp4"), str(tmp_path / "zoomed.mp4")
    hrender._segment(src, seg, 320, 180, plain)
    hrender._segment(src, seg, 320, 180, zoomed, ken_burns=True)
    assert np.abs(frame(plain, 0) - frame(plain, 59)).mean() < 1.0        # そのままでは止まっている
    assert np.abs(frame(zoomed, 0) - frame(zoomed, 59)).mean() > 3.0      # 寄っていくので、画が変わる
    assert np.abs(frame(zoomed, 0) - frame(plain, 0)).mean() < 3.0        # 始まりは元の画のまま


def test_finished_audio_is_brought_to_the_target_loudness(tmp_path):
    """BGM だけの動画は -21 LUFS 前後で、他の動画より小さく聞こえた。完成の音全体を目標の大きさ(-16 LUFS)にそろえる"""
    from vae import audio
    sr = 48000
    t = np.arange(sr * 4) / sr
    quiet = (0.05 * np.sin(2 * np.pi * 330 * t))[:, None].repeat(2, 1).astype(np.float32)
    out, info = hrender.normalize_loudness(quiet, sr, str(tmp_path))
    p = str(tmp_path / "out.wav")
    audio.write_wav(p, out, sr)
    lufs, _ = audio.integrated_lufs(p)
    assert info["gain_db"] > 0 and abs(lufs - hrender.LUFS_MUSIC) < 0.5
    silent = np.zeros((sr * 2, 2), np.float32)                             # 音の無い動画は持ち上げない
    out2, info2 = hrender.normalize_loudness(silent, sr, str(tmp_path))
    assert info2["gain_db"] == 0.0 and not out2.any()


def test_scenes_shot_far_apart_are_joined_with_a_short_dissolve(tmp_path):
    """撮影の時間が離れた場面(章)の境目だけ、短いディゾルブでつなぐ(Q-21)。同じ章の中はハードカット。完成の長さは変わらない"""
    import subprocess
    segs = [{"dur": 2.0, "chapter": 0}, {"dur": 2.0, "chapter": 0}, {"dur": 2.0, "chapter": 1}, {"dur": 0.6, "chapter": 2}]
    assert hrender.dissolve_after(segs) == [False, True, False, False]   # 短すぎる区間との境目は切り替えのまま
    srcs = []
    for name, color in [("red", "red"), ("blue", "blue")]:
        p = str(tmp_path / f"{name}.mp4")
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"color=c={color}:s=320x180:d=3:r=30",
                        "-c:v", "libx264", "-pix_fmt", "yuv420p", p], check=True)
        srcs.append(p)
    a, b = str(tmp_path / "a.mp4"), str(tmp_path / "b.mp4")
    seg = {"start": 0.0, "end": 2.0, "dur": 2.0}
    hrender._segment(srcs[0], seg, 320, 180, a, tail=hrender.XFADE_SEC)
    hrender._segment(srcs[1], seg, 320, 180, b)
    files = hrender.join_with_dissolves([a, b], [2.0, 2.0], [True, False], str(tmp_path / "x"))
    assert len(files) == 1

    def red_minus_blue(i):
        raw = subprocess.run(["ffmpeg", "-v", "error", "-i", files[0], "-vf", f"select=eq(n\\,{i}),scale=8:8,format=rgb24",
                              "-frames:v", "1", "-f", "rawvideo", "-"], check=True, capture_output=True).stdout
        px = np.frombuffer(raw, np.uint8).reshape(-1, 3).astype(float)
        return px[:, 0].mean() - px[:, 2].mean()

    n = int(subprocess.run(["ffprobe", "-v", "error", "-count_frames", "-select_streams", "v:0", "-show_entries",
                            "stream=nb_read_frames", "-of", "csv=p=0", files[0]], check=True, capture_output=True, text=True).stdout)
    assert n == 120                                                        # 2 秒 + 2 秒のまま
    assert red_minus_blue(50) > 150 and red_minus_blue(110) < -150         # 前は赤、後は青
    assert abs(red_minus_blue(67)) < 80                                    # 境目の少し後は、2 つが混ざっている


def test_edit_style_changes_length_tempo_and_joins():
    """目的別の編集スタイル(Phase 2-5): 同じ素材から、SNS は短くテンポよく縦、シネマは長めでディゾルブ。既定は今までの Vlog"""
    from vae.highlight import styles

    def mk():
        return [_clip(i, 40, 1000 + i * 60, i, c, motion=8.0) for i, c in enumerate(["scenery", "people", "water", "nature", "food", "city"])]

    beat = 60 / 118
    runs = {}
    for st in (None, "vlog", "sns", "cinema"):
        first = planner.plan(mk(), style=st)
        runs[st] = planner.plan(mk(), target=first["target_sec"], mood=first["mood"], beat=beat, style=st)
    seg = lambda e: [(s["clip"], s["start"], s["end"]) for s in e["segments"]]
    assert seg(runs[None]) == seg(runs["vlog"]) and runs[None]["style"] == "vlog"          # 既定は Vlog のまま
    sns, vlog, cin = runs["sns"], runs["vlog"], runs["cinema"]
    assert sns["total_sec"] < vlog["total_sec"] < cin["total_sec"]
    assert max(s["dur"] for s in sns["segments"] if not s["speech"]) <= styles.STYLES["sns"]["max_cut"] + beat
    assert sns["mood"] == "bright" and cin["mood"] == "emotional"
    clips = mk()
    assert hrender.canvas_for(clips, [{"clip": 0, "dur": 3.0}], 1080, "portrait") == (1080, 1920)
    land = [dict(c, width=1920, height=1080) for c in clips]
    assert hrender.canvas_for(land, [{"clip": 0, "dur": 3.0}], 1080, "portrait") == (1080, 1920)   # 横の素材でも SNS は縦
    assert hrender.canvas_for(land, [{"clip": 0, "dur": 3.0}], 1080) == (1920, 1080)
    two = [{"clip": 0, "dur": 3.0, "chapter": 0}, {"clip": 1, "dur": 3.0, "chapter": 0}, {"clip": 1, "dur": 3.0, "chapter": 0}]
    assert hrender.dissolve_after(two, "clip", 0.8) == [True, False, False]            # シネマ: 元の動画が変わる所
    assert hrender.dissolve_after(two, "chapter", 0.5) == [False, False, False]
    assert hrender.dissolve_after(two, "none", 0.0) == [False, False, False]


def test_loud_peaks_are_held_below_the_ceiling_before_export():
    """シネマの静かな BGM を -16 LUFS まで持ち上げると、書き出しのリミッターだけでは True Peak が +0.9 dBTP になった。
    書き出しの前に、ピークを先読みで抑える。ピークの無い所の音量は変えない"""
    sr = 48000
    t = np.arange(sr * 2) / sr
    x = (0.2 * np.sin(2 * np.pi * 220 * t))[:, None].repeat(2, 1).astype(np.float32)
    x[sr:sr + 480] *= 8.0                                                   # 10 ms の大きな山(1.6)
    y = hrender.limit_peaks(x, sr)
    assert np.abs(y).max() <= 10 ** (hrender.PEAK_CEIL_DB / 20) + 1e-4
    assert np.allclose(y[: sr // 2], x[: sr // 2])                          # 山から離れた所はそのまま
    quiet = x[: sr // 2].copy()
    assert np.array_equal(hrender.limit_peaks(quiet, sr), quiet)           # 天井を超えなければ何もしない


def test_a_shot_that_stops_partway_also_slowly_zooms():
    """SNS の 2 秒の区間で、後半 1.2 秒が止まって見えた(動きの中央値では判定できない)。止まった画が 4 割以上なら寄る"""
    part = [{"motion": 48.9}, {"motion": 61.6}, {"motion": 2.0}, {"motion": 0.07}, {"motion": 0.01}]
    assert hrender.wants_ken_burns(part, 2.0)
    assert not hrender.wants_ken_burns([{"motion": 30.0}] * 4 + [{"motion": 0.0}], 2.0)


def test_finished_video_never_exceeds_the_true_peak_limit(tmp_path):
    """AAC にすると、抑えたはずのピークが 2 dB ほど上がることがある(シネマで -0.8 dBTP)。書き出した後に測り、
    超えていれば音だけを下げて付け直す"""
    import subprocess
    from vae import audio
    sr = 48000
    t = np.arange(sr * 2) / sr
    hot = (0.99 * np.sin(2 * np.pi * 997 * t))[:, None].repeat(2, 1).astype(np.float32)
    wav = str(tmp_path / "mix.f32")
    hot.tofile(wav)
    mp4 = str(tmp_path / "out.mp4")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "color=c=gray:s=320x180:d=2:r=30", "-f", "f32le", "-ar", str(sr),
                    "-ac", "2", "-i", wav, "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", mp4], check=True)
    assert audio.integrated_lufs(mp4)[1] > hrender.TP_MAX_DB                # そのままでは上限を超える
    g = hrender._keep_true_peak(mp4, wav, sr)
    assert g < 0 and audio.integrated_lufs(mp4)[1] <= hrender.TP_MAX_DB + 0.2


def test_sns_crop_follows_the_face_and_falls_back_when_it_cannot():
    """縦の書き出しで横の素材を切り抜くとき、顔を中心にする。拡大しすぎる素材・人が左右に離れた場面は切り抜かない"""
    from vae.highlight import render as R
    seg = {"start": 0.0, "dur": 2.0}
    frame = np.zeros((360, 640, 3), np.uint8)
    hd = {"width": 1920, "height": 1080, "path": "x"}
    right = lambda f: [(480.0, 100.0, 60.0, 60.0, 0.9)]          # 右寄りの顔(x 0.75〜0.84)
    cx = R.crop_center(hd, seg, 1080, 1920, faces_fn=right, frames=[frame])
    assert cx is not None and cx > 0.8                              # 窓が右へ寄る
    win = 1080 * 1080 / 1920 / 1920
    left = cx * (1 - win)
    assert left <= 480 / 640 and left + win >= 540 / 640           # 顔が窓に入っている
    none = lambda f: []
    assert R.crop_center(hd, seg, 1080, 1920, faces_fn=none, frames=[frame]) == 0.5
    apart = lambda f: [(20.0, 100.0, 50.0, 50.0, 0.9), (560.0, 100.0, 50.0, 50.0, 0.9)]
    assert R.crop_center(hd, seg, 1080, 1920, faces_fn=apart, frames=[frame]) is None
    sd = {"width": 960, "height": 540, "path": "x"}                # 縦いっぱいで 3.56 倍(Q-35: 上限 2.7 倍。720p の 2.67 倍は切り抜く)
    assert R.crop_center(sd, seg, 1080, 1920, faces_fn=right, frames=[frame]) is None
    hd720 = {"width": 1280, "height": 720, "path": "x"}
    assert R.crop_center(hd720, seg, 1080, 1920, faces_fn=right, frames=[frame]) is not None
    tall = {"width": 1080, "height": 1920, "path": "x"}
    assert R.crop_center(tall, seg, 1080, 1920, faces_fn=right, frames=[frame]) is None


def test_ambient_sound_overlaps_across_cuts_but_speech_is_left_alone():
    """会話の無い場面どうしのカットだけ、環境音を前後 0.25 秒重ねる。会話・ディゾルブ・音の足りない所は重ねない"""
    from vae.highlight import render as R
    by = {0: {"has_audio": True, "duration": 10.0}, 1: {"has_audio": True, "duration": 10.0},
          2: {"has_audio": False, "duration": 10.0}}
    seg = lambda c, st, d, sp=False: {"clip": c, "start": st, "dur": d, "speech": sp}
    segs = [seg(0, 1.0, 2.0), seg(1, 3.0, 2.0), seg(0, 5.0, 2.0, True), seg(1, 0.1, 2.0), seg(2, 1.0, 2.0), seg(0, 8.0, 1.9)]
    pre, post = R.ambient_overlaps(segs, [False] * 6, by)
    assert post[0] == pre[1] == R.AMBIENT_OVERLAP_SEC          # 環境音どうし
    assert post[1] == pre[2] == post[2] == pre[3] == 0.0       # 会話の前後
    assert post[3] == pre[4] == 0.0                            # 音の無い動画
    assert pre[5] == 0.0 and post[5] == 0.0
    pre, post = R.ambient_overlaps(segs, [True] + [False] * 5, by)
    assert post[0] == pre[1] == 0.0                            # ディゾルブの境目は既に重ねている
    segs2 = [seg(0, 1.0, 8.9), seg(1, 0.1, 2.0)]               # 前の動画の終わりまで 0.1 秒、次の頭も 0.1 秒しか無い
    assert R.ambient_overlaps(segs2, [False, False], by) == ([0.0, 0.0], [0.0, 0.0])


def test_last_word_past_clip_end_is_kept():
    """Q-28: 文字起こしの最後の語の終わり(11.776)が動画の長さ(11.76)を越え、字幕が「思いまし」で切れていた"""
    clip = {"duration": 11.76, "tsegments": [{"s": 10.0, "e": 11.776, "text": "思いました。"}],
            "words": [{"s": 10.0 + 0.3 * i, "e": 10.3 + 0.3 * i, "w": c, "p": 0.9} for i, c in enumerate("思いまし")] +
                     [{"s": 11.726, "e": 11.776, "w": "た。", "p": 0.9}]}
    groups, _ = hrender.confident_words(clip, 10.0, 11.76)
    assert "".join(w["w"] for g in groups for w in g) == "思いました。"
    # 動画の途中で終わる区間では、大きく越える語は入れない(声が途中で切れるため)
    clip2 = dict(clip, duration=20.0)
    groups2, _ = hrender.confident_words(clip2, 10.0, 11.5)
    assert "".join(w["w"] for g in groups2 for w in g) == "思いまし"

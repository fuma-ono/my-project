"""iOS 版(VAECore)と Python 版の編集の判断をそろえるための、黄金の入出力(フィクスチャ)を作る(Q-38)。

2 段階:
  analyze  評価の素材セットを解析し、解析の結果をローカルのキャッシュに置く(重い。CLIP・YuNet・ReazonSpeech。Git に入れない)
  export   キャッシュ(と合成の境界条件)から、VAECore が受け取るのと同じ特徴量と、Python 版の判断(構成・書き出しの判断・
           タイトル・字幕・BGM の拍)を JSON にする。動画・音声は含めない

  python tools/parity_fixtures.py analyze --cache /path/to/cache
  python tools/parity_fixtures.py export --cache /path/to/cache --out <ios>/VAECore/Tests/VAECoreTests/Fixtures/parity

フィクスチャの特徴量は小さくするため、元の解析から次のように変える(Python の判断もこの変えた特徴量から計算するので、
iOS 版との比較には影響しない):
- CLIP の埋め込み(512 次元)は、素材セットごとの主成分(中心化しない SVD)24 次元に縮めて長さ 1 にそろえる
- 数値は小数 4 桁(明るさのます目は整数)
- Owner の素材(REAL-4 など、eval/sets.json で Git・公開・再配布を禁じた組)は書き出さない(解析の数値も公開のリポジトリに置かない)
"""
import argparse
import copy
import glob
import hashlib
import json
import os
import pickle
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, ROOT)
sys.path.insert(0, HERE)

SETS = ["SYN-1", "SYN-2", "UGC-VLOG", "UGC-VERT", "UGC-SPORT", "UGC-DAILY"]
PRIVATE = {"REAL-1", "REAL-2", "REAL-3", "REAL-4"}    # Owner の撮影素材(eval/sets.json: Git・公開・再配布禁止)。書き出さない
STYLES = ["vlog", "sns", "cinema"]
EMB_DIM = 24
CANVAS_SHORT = 1080


# ───────────────────────── 解析(重い) ─────────────────────────
def analyze(a):
    import quality_eval as qe
    from vae import vad
    from vae.highlight import analyze as an
    from vae.transcribe import make_transcriber
    os.makedirs(a.cache, exist_ok=True)
    analyzer = None
    for set_id in a.sets:
        s, files, _ = qe.load_set(set_id)
        out = []
        for i, (name, path) in enumerate(files):
            st = os.stat(path)
            key = hashlib.sha256(f"{path}|{st.st_size}|{st.st_mtime_ns}|{an.ANALYSIS_VERSION}|boxes1".encode()).hexdigest()[:20]
            cp = os.path.join(a.cache, key + ".pkl")
            if not os.path.exists(cp):
                if analyzer is None:
                    analyzer = an.Analyzer(transcriber=make_transcriber("reazon"), vad_fn=lambda x: vad.speech_vad(x, 0.5, 0.4))
                    real_faces = analyzer.faces
                rec = []

                def faces(f, _real=real_faces, _rec=rec):
                    r = _real(f)
                    hh, ww = f.shape[:2]
                    _rec.append([[x / ww, (x + bw) / ww, bw * bh / float(ww * hh)] for x, y, bw, bh, sc in r])
                    return r
                analyzer.faces = faces
                print(f"[{set_id} {i + 1}/{len(files)}] {name}", file=sys.stderr, flush=True)
                c = analyzer.clip_file(path, i)
                c["face_boxes"] = rec
                c.pop("path", None)
                pickle.dump(c, open(cp, "wb"))
            c = pickle.load(open(cp, "rb"))
            c["idx"], c["name"] = i, name
            out.append(c)
        pickle.dump(out, open(os.path.join(a.cache, f"set-{set_id}.pkl"), "wb"))
        print(f"{set_id}: {len(out)} 本", file=sys.stderr, flush=True)


# ───────────────────────── 特徴量の整え方 ─────────────────────────
def r4(x):
    return round(float(x), 4)


def project_emb(clips, dim=EMB_DIM):
    """素材セットのすべてのフレームの埋め込みを、中心化しない SVD の上位 dim 次元に縮め、長さ 1 にそろえる"""
    allv = np.concatenate([np.asarray(c["emb"], float) for c in clips if len(c["emb"])])
    _, _, vt = np.linalg.svd(allv, full_matrices=False)
    basis = vt[:dim]
    for c in clips:
        e = np.asarray(c["emb"], float) @ basis.T
        e /= np.maximum(np.linalg.norm(e, axis=1, keepdims=True), 1e-9)
        c["emb"] = np.round(e, 4)
        c["emb"] /= np.maximum(np.linalg.norm(c["emb"], axis=1, keepdims=True), 1e-9)   # 丸めた後にもう一度(両方で同じ値を使う)


def normalize_clip(c):
    """フィクスチャに入れる値に丸める(Python の判断も、丸めた後の値から計算する)"""
    for f in c["frames"]:
        for k in ("sharp", "bright", "sat", "motion", "face_area", "appeal", "loud", "ground_margin", "text_margin", "t"):
            if k in f:
                f[k] = r4(f[k])
        f["bright_grid"] = [int(round(float(v))) for v in f.get("bright_grid", [])]
        f["cat"] = {k: r4(v) for k, v in f["cat"].items()}
        f["faces"] = int(f["faces"])
        f["ground"] = bool(f.get("ground", False))
    c["face_boxes"] = [[[r4(v) for v in b] for b in fb] for fb in c.get("face_boxes") or [[] for _ in c["frames"]]]
    c["speech"] = [(r4(a), r4(b)) for a, b in c["speech"]]
    c["cuts"] = [r4(t) for t in c.get("cuts", [])]
    c["shots"] = [(int(a), int(b)) for a, b in c["shots"]]
    c["duration"] = r4(c["duration"])
    c["created"] = r4(c["created"])
    ts = [{"s": r4(g["s"]), "e": r4(g["e"])} for g in (c.get("tsegments") or [])]
    c["words"] = [{"w": w["w"], "s": r4(w["s"]), "e": r4(w["e"]), "p": r4(w.get("p", 1.0))} for w in (c.get("words") or [])]
    c["tsegments"] = [dict(g, text=o.get("text", "")) for g, o in zip(ts, c.get("tsegments") or [])]
    return c


def to_fixture_clip(c):
    """VAECore の ClipAnalysis と同じ形(JSON は snake_case)"""
    boxes = c.get("face_boxes") or [[] for _ in c["frames"]]
    return {
        "idx": c["idx"], "name": c["name"], "duration": c["duration"], "width": int(c["width"]), "height": int(c["height"]),
        "has_audio": bool(c["has_audio"]), "created": c["created"], "created_source": c.get("created_source", "metadata"),
        "capture_date": c.get("capture_date"),
        "frames": [{"t": f["t"], "sharp": f["sharp"], "bright": f["bright"], "bright_grid": f["bright_grid"], "sat": f.get("sat", 0.0),
                    "motion": f["motion"], "faces": f["faces"], "face_area": f["face_area"],
                    "face_boxes": [{"x0": b[0], "x1": b[1], "area": b[2]} for b in boxes[i]],
                    "appeal": f["appeal"], "loud": f["loud"], "ground": f["ground"], "ground_margin": f.get("ground_margin", -1.0),
                    "text_margin": f.get("text_margin", -1.0), "cat": f["cat"], "score": 0.0, "top": ""}
                   for i, f in enumerate(c["frames"])],
        "emb": [[float(v) for v in e] for e in c["emb"]],
        "shots": [{"start": a, "end": b} for a, b in c["shots"]],
        "cuts": c["cuts"], "speech": [[a, b] for a, b in c["speech"]],
        "words": [{"s": w["s"], "e": w["e"], "w": w["w"], "p": w["p"], "drop": False} for w in c["words"]],
        "tsegments": [[g["s"], g["e"]] for g in c["tsegments"]],
        "features": [],
    }


# ───────────────────────── Python 版の判断 ─────────────────────────
class FixedMeasurer:
    """字幕の幅の測り方を両方で同じにする(VAECore の SubtitleLayout.approxMeasure と同じ式)。
    U+2000 より前の文字 = 文字の大きさの 0.55 倍、それ以外 = 1 倍、合計の 1.04 倍 + 両端の縁取り"""

    def __init__(self, font_size, outline, font_path=None):
        self.fs, self.ol = float(font_size), float(outline)

    def width(self, t):
        return sum(self.fs * (0.55 if ord(ch) < 0x2000 else 1.0) for ch in t) * 1.04 + 2 * self.ol


class DevicePhraser:
    """端末の文節の分け方(BudouX の代わり。VAECore の SubtitleLayout.phrases と同じ): 文字の種類の切り替わり
    (ひらがな → それ以外)と、句読点・閉じかっこの後、開きかっこの前。句読点・閉じかっこ・長音の前では区切らない"""
    AFTER = set("、。,，！？!?…」』）)】")
    BEFORE = set("「『（(【")

    @staticmethod
    def _hira(ch):
        return 0x3041 <= ord(ch) <= 0x309F

    def parse(self, text):
        out, cur = [], ""
        for i, ch in enumerate(text):
            if i > 0:
                prev = text[i - 1]
                if not (ch in self.AFTER or ch == "ー") and (prev in self.AFTER or ch in self.BEFORE or (self._hira(prev) and not self._hira(ch))):
                    out.append(cur)
                    cur = ""
            cur += ch
        return out + ([cur] if cur else [])


class _FacesFrame:
    def __init__(self, boxes):
        self.boxes = boxes
        self.shape = (1, 1000, 3)


def crop_samples(c, s, n=None):
    """render.crop_center が動画から取り出す n コマの代わりに、その時刻に最も近い解析のフレームの顔の位置を使う"""
    from vae.highlight import render as hr
    n = n or hr.CROP_SAMPLES
    ts = [f["t"] for f in c["frames"]]
    out = []
    for k in range(n):
        t = s["start"] + s["dur"] * (k + 0.5) / n
        i = min(range(len(ts)), key=lambda j: (abs(ts[j] - t), j)) if ts else None
        out.append(_FacesFrame(c["face_boxes"][i] if i is not None else []))
    return out


def python_decisions(clips, style):
    import datetime
    from vae import subtitles
    from vae.highlight import captions, music, planner, render as hr, title as titles
    clips = copy.deepcopy(clips)
    for c in clips:
        d = c.get("capture_date")
        c["capture_date"] = datetime.date.fromisoformat(d) if d else None
    first = planner.plan(clips, style=style)
    mood = first["mood"]
    bpm = music.MOODS[mood]["bpm"]
    beat = 60.0 / bpm
    edl = planner.plan(clips, target=first["target_sec"], mood=mood, beat=beat, style=style)
    by = {c["idx"]: c for c in clips}
    segs = edl["segments"]
    st = planner.styles.get(style)
    xd = st["xfade"] or hr.XFADE_SEC
    w, h = hr.canvas_for(clips, segs, CANVAS_SHORT, st["orientation"])

    def faces_fn(fr):
        return [(b[0] * 1000, 0.0, (b[1] - b[0]) * 1000, b[2] / max(b[1] - b[0], 1e-9) if b[1] > b[0] else 0.0, 1.0) for b in fr.boxes]
    seg_fr = [hr.segment_frames(by[s["clip"]], s) for s in segs]
    expo = [hr.exposure_gamma(fr) for fr in seg_fr]
    crops = [hr.crop_center(by[s["clip"]], s, w, h, faces_fn=faces_fn, frames=crop_samples(by[s["clip"]], s))
             if st.get("fill") == "crop" else None for s in segs]
    match = hr.match_gammas([hr.shown_edges(fr, by[s["clip"]], w, h, cx, s["start"], s["end"])
                             for fr, s, cx in zip(seg_fr, segs, crops)], expo)
    xf = hr.dissolve_after(segs, st["dissolve"], xd)
    timeline, t = [], 0.0
    for i, s in enumerate(segs):
        s["exposure_gamma"] = round(expo[i] * match[i], 3)
        s["match_gamma"] = match[i]
        s["ken_burns"] = hr.wants_ken_burns(seg_fr[i], s["dur"])
        s["dissolve_out"] = xf[i]
        s["crop_x"] = crops[i]
        timeline.append((t, t + s["dur"]))
        t += s["dur"]
    pre, post = hr.ambient_overlaps(segs, xf, by)
    fs = hr.subtitle_font_size(w, h)
    evs, dropped, skipped, too_fast = build_subtitles(clips, segs, timeline, by, w, fs, DevicePhraser())
    evs_bx, _, _, _ = build_subtitles(clips, segs, timeline, by, w, fs, None)
    tt = titles.plan_title(clips, segs, style)
    keep = ("clip", "start", "end", "dur", "beats", "chapter", "speech", "cat", "faces", "score", "exposure_gamma", "match_gamma",
            "ken_burns", "dissolve_out", "crop_x")
    return {
        "style": style, "first_target_sec": first["target_sec"], "target_sec": edl["target_sec"],
        "material_good_sec": edl["material_good_sec"], "mood": mood, "bpm": bpm, "beat": round(beat, 6), "warning": edl["warning"],
        "clips_excluded_unusable": edl["clips_excluded_unusable"], "total_sec": edl["total_sec"], "n_candidates": edl["n_candidates"],
        "canvas": [w, h], "subtitle_font_size": fs,
        "segments": [{k: (round(v, 4) if isinstance(v, float) else v) for k, v in s.items() if k in keep} for s in segs],
        "ambient_pre": [round(x, 3) for x in pre], "ambient_post": [round(x, 3) for x in post],
        "title": ({"main": tt["main"], "sub": tt["sub"], "style": tt["style"]} if tt else None),
        "subtitles": [{"s": round(e["s"], 3), "e": round(e["e"], 3), "lines": e["lines"]} for e in evs],
        "subtitles_budoux": [{"s": round(e["s"], 3), "e": round(e["e"], 3), "lines": e["lines"]} for e in evs_bx],
        "subtitle_stats": {"dropped_low_confidence": dropped, "skipped": len(skipped), "too_fast": too_fast},
    }


def build_subtitles(clips, segs, timeline, by, w, fs, phraser):
    """render.render の字幕の部分と同じ手順。幅は決まった測り方。phraser: 文節の分け方(None は BudouX = Python 版そのもの)"""
    from vae import subtitles
    from vae.highlight import captions, render as hr
    evs, dropped, skipped = [], 0, []
    orig, orig_bx = subtitles.Measurer, subtitles.BUDOUX
    subtitles.Measurer = FixedMeasurer
    if phraser is not None:
        subtitles.BUDOUX = phraser
    try:
        for (a, b), s in zip(timeline, segs):
            groups, dr = hr.confident_words(by[s["clip"]], s["start"], s["end"])
            dropped += dr
            for kept in groups:
                kept, why = captions.clean_words(hr.dedupe_repeats(kept))
                if kept is None:
                    skipped.append(why)
                    continue
                kept = captions.arabic_numerals(kept)
                words = [dict(wd, s=wd["s"] - s["start"] + a, e=min(wd["e"] - s["start"] + a, b)) for wd in kept]
                for e in subtitles.build_events(words, lambda x: x, w, fs, 4, int(w * hr.SUB_MARGIN_LR),
                                                max_line_chars=captions.LINE_CHARS) if words else []:
                    e["e"] = min(e["e"], b)
                    e["seg"], e["voice_s"] = (a, b), e.get("src_s", e["s"])
                    if e["e"] - e["s"] > 0.2:
                        evs.append(e)
    finally:
        subtitles.Measurer, subtitles.BUDOUX = orig, orig_bx
    evs.sort(key=lambda e: e["s"])
    for e1, e2 in zip(evs, evs[1:]):
        e1["e"] = min(e1["e"], e2["s"] - 0.02)
    evs = [e for e in evs if e["e"] - e["s"] > 0.2]
    too_fast = captions.fit_reading_speed(evs)
    return evs, dropped, skipped, too_fast


# ───────────────────────── 合成の境界条件 ─────────────────────────
def _frame(t, rng, bright=120.0, sharp=400.0, motion=6.0, faces=0, face_area=0.0, cat="scenery", appeal=0.0, loud=-40.0):
    cats = {k: 0.01 for k in ("scenery", "food", "people", "city", "night", "nature", "water", "transport", "indoor", "animal", "sports", "event")}
    cats[cat] = 0.89
    g = [int(round(max(0.0, min(255.0, bright + 24 - 7 * r + 2 * c)))) for r in range(8) for c in range(8)]   # 上が明るい(空)
    return {"t": t, "sharp": sharp * (1 + 0.1 * rng.normal()), "bright": bright + rng.normal(0, 2), "bright_grid": g, "sat": 80.0,
            "motion": max(0.0, motion + rng.normal(0, 0.5 if motion > 1 else 0.05)), "faces": faces, "face_area": face_area,
            "appeal": appeal + 0.01 * rng.normal(), "loud": loud + rng.normal(0, 1), "ground": False, "ground_margin": -0.05,
            "text_margin": -0.05, "cat": cats}


def _emb(n, rng, base=None, drift=0.02):
    base = rng.normal(size=EMB_DIM) if base is None else base
    out = []
    for _ in range(n):
        v = base + drift * rng.normal(size=EMB_DIM)
        out.append(v / np.linalg.norm(v))
    return np.array(out)


def synth_clip(idx, name, dur, rng, w=1920, h=1080, created=1_766_000_000.0, kind="normal", cat="scenery", faces=0,
               words=None, cuts=(), audio=True, date="2026-11-01", box=None):
    n = max(1, int(dur * 2))
    fr = []
    for i in range(n):
        t = i / 2
        if kind == "dark":
            f = _frame(t, rng, bright=18.0, sharp=30.0, motion=3.0, cat=cat)
        elif kind == "still":
            f = _frame(t, rng, motion=0.2, cat=cat)
        elif kind == "shaky":
            f = _frame(t, rng, motion=55.0, sharp=60.0, cat=cat)
        elif kind == "dim":
            f = _frame(t, rng, bright=55.0, cat=cat)
        else:
            f = _frame(t, rng, motion=6.0 + 4 * np.sin(i / 3), cat=cat, appeal=0.05 * np.sin(i / 5 + idx))
        if faces:
            f["faces"], f["face_area"] = faces, 0.03
        fr.append(f)
    fr[0]["motion"] = 0.0
    emb = _emb(n, rng)
    shots, a = [], 0
    for ct in cuts:
        b = int(round(ct * 2))
        shots.append((a, b))
        a = b
    shots.append((a, n))
    speech, tsegs, ws = [], [], []
    for sent in words or []:
        s0, e0, toks = sent
        step = (e0 - s0) / len(toks)
        for k, tok in enumerate(toks):
            ws.append({"w": tok, "s": round(s0 + k * step, 3), "e": round(s0 + (k + 1) * step - 0.02, 3), "p": 0.92})
        speech.append((s0, e0))
        tsegs.append({"s": s0, "e": e0, "text": "".join(toks)})
    b = box or [0.40, 0.55, 0.03]
    return {"idx": idx, "name": name, "duration": float(dur), "width": w, "height": h, "has_audio": audio, "created": created,
            "created_source": "metadata", "capture_date": date, "frames": fr, "emb": emb, "shots": shots, "cuts": list(cuts),
            "speech": speech, "words": ws, "tsegments": tsegs,
            "face_boxes": [[b] if faces else [] for _ in range(n)]}


LONG_TALK = [
    (0.6, 4.2, ["えーと", "、", "きょう", "は", "十一月", "一日", "で", "、", "みんな", "で", "公園", "に", "来", "ました", "。"]),
    (4.8, 9.6, ["お弁当", "を", "持って", "きて", "、", "芝生", "の", "上", "で", "食べ", "て", "から", "遊び", "ました", "。"]),
    (10.2, 15.8, ["午後", "三時", "ごろ", "に", "なって", "、", "ちょっと", "風", "が", "強く", "なって", "きた", "ので", "そろそろ", "帰り", "ます", "。"]),
    (16.4, 21.0, ["はい", "、", "じゃあ", "、", "また", "来週", "も", "来たい", "と", "思い", "ます", "。"]),
]


def edge_cases():
    """合成の境界条件(特徴量だけ。動画は無い)"""
    rng = np.random.default_rng(38)
    day = 1_766_000_000.0
    cases = {}
    cases["EDGE-1CLIP"] = [synth_clip(0, "one.mov", 12.0, rng, cat="scenery")]
    cases["EDGE-30CLIPS"] = [synth_clip(i, f"c{i:02d}.mov", float(3 + (i * 7) % 11), rng, created=day + i * 300 + (3600 if i >= 15 else 0),
                                        cat=["scenery", "food", "people", "city", "nature", "water"][i % 6], faces=1 if i % 4 == 0 else 0,
                                        w=1920 if i % 5 else 1080, h=1080 if i % 5 else 1920, kind="still" if i % 7 == 3 else "normal")
                             for i in range(30)]
    cases["EDGE-ALLDARK"] = [synth_clip(i, f"dark{i}.mov", 8.0 + i, rng, kind="dark", created=day + i * 60) for i in range(3)]
    cases["EDGE-ALLSTILL"] = [synth_clip(i, f"still{i}.mov", 9.0 + 2 * i, rng, kind="still", created=day + i * 60,
                                         cat=["scenery", "indoor", "food"][i]) for i in range(3)]
    cases["EDGE-LONGSPEECH"] = [synth_clip(0, "talk.mov", 22.0, rng, cat="people", faces=1, words=LONG_TALK),
                                synth_clip(1, "park.mov", 10.0, rng, cat="nature", created=day + 120),
                                synth_clip(2, "dim.mov", 8.0, rng, kind="dim", cat="city", created=day + 4000)]
    cases["EDGE-NOFACES"] = [synth_clip(i, f"land{i}.mov", 10.0 + i, rng, cat=["scenery", "city", "water", "nature"][i], created=day + i * 400,
                                        cuts=(4.0,) if i == 1 else ()) for i in range(4)]
    cases["EDGE-PORTRAIT"] = [synth_clip(i, f"port{i}.mov", 8.0 + 3 * i, rng, w=1080, h=1920, cat=["people", "food", "animal"][i],
                                         faces=1 if i != 1 else 0, created=day + i * 200) for i in range(3)]
    cases["EDGE-MIXED"] = [synth_clip(0, "shaky.mov", 9.0, rng, kind="shaky", cat="transport"),
                           synth_clip(1, "face_l.mov", 10.0, rng, cat="people", faces=1, box=[0.05, 0.20, 0.03], created=day + 60),
                           synth_clip(2, "face_r.mov", 10.0, rng, cat="people", faces=2, box=[0.70, 0.95, 0.03], created=day + 120),
                           synth_clip(3, "wide.mov", 10.0, rng, cat="people", faces=1, created=day + 180, w=1280, h=720),
                           synth_clip(4, "small.mov", 10.0, rng, cat="people", faces=1, created=day + 240, w=960, h=540)]
    # 字幕の判断を広く見る: 会話だけの短い動画 6 本(数字・日付・時刻・言い淀み・合図・撮影の確認・長い文・確信度の低い文)
    talks = [
        [(0.4, 3.0, ["はい", "、", "じゃあ", "、", "始め", "ます", "。"]), (3.4, 7.2, ["二千二十六年", "十一月", "一日", "の", "朝", "九時", "半", "です", "。"])],
        [(0.3, 3.6, ["えーと", "、", "あの", "、", "ここ", "が", "きのう", "見つけた", "お店", "です", "。"]),
         (4.0, 7.6, ["ケーキ", "が", "三つ", "で", "千二百円", "でした", "。"])],
        [(0.5, 2.2, ["撮れ", "てる", "？"]), (2.6, 7.8, ["ともだち", "と", "うみ", "に", "いって", "すな", "の", "うえ", "で", "あそんで", "から",
                                                       "かえり", "に", "アイス", "を", "たべ", "ました", "。"])],
        [(0.6, 4.0, ["十二分", "に", "楽しめ", "た", "と", "思い", "ます", "。"]), (4.4, 7.4, ["一緒", "に", "来て", "くれて", "ありがとう", "。"])],
        [(0.2, 3.2, ["よし", "、", "じゃあ", "、", "いこう", "か", "。"]), (3.6, 7.6, ["午後", "二時", "十分", "に", "駅", "の", "三番", "線", "から", "乗り", "ます", "。"])],
        [(0.4, 2.0, ["うん", "。"]), (2.4, 7.0, ["すごく", "きれい", "な", "夕日", "が", "見え", "て", "感動", "し", "ました", "。"])],
    ]
    cases["EDGE-TALKS"] = [synth_clip(i, f"talk{i}.mov", 8.0, rng, cat="people", faces=1, words=t, created=day + i * 240,
                                      w=1080 if i % 2 else 1920, h=1920 if i % 2 else 1080) for i, t in enumerate(talks)]
    for w in cases["EDGE-TALKS"][5]["words"][-5:]:
        w["p"] = 0.4                                                     # 確信度の低い文(出さない)
    # 顔が左右に離れている(切り抜けない)場面
    for f, fb in zip(cases["EDGE-MIXED"][2]["frames"], cases["EDGE-MIXED"][2]["face_boxes"]):
        fb.append([0.02, 0.12, 0.02])
    return cases


# ───────────────────────── 書き出し ─────────────────────────
def export(a):
    os.makedirs(a.out, exist_ok=True)
    scen = {}
    for set_id in a.sets:
        if set_id in PRIVATE:
            print(f"書き出さない(Owner の素材。Git・公開・再配布禁止): {set_id}", file=sys.stderr)
            continue
        p = os.path.join(a.cache, f"set-{set_id}.pkl")
        if not os.path.exists(p):
            print(f"解析がありません(analyze を先に): {set_id}", file=sys.stderr)
            continue
        clips = pickle.load(open(p, "rb"))
        import quality_eval as qe
        from vae.highlight import title as titles
        _, files, _ = qe.load_set(set_id)
        for c, (_, path) in zip(clips, files):
            d = titles.capture_date(path)
            c["capture_date"] = d.isoformat() if d else None
        scen[set_id] = clips
    if not a.no_edge:
        scen.update(edge_cases())
    index = []
    for sid, clips in scen.items():
        clips = copy.deepcopy(clips)
        project_emb(clips) if not sid.startswith("EDGE") else None
        clips = [normalize_clip(c) for c in clips]
        for c in clips:
            c["emb"] = np.asarray(c["emb"], float)
            if sid.startswith("EDGE"):
                c["emb"] = np.round(c["emb"], 4)
                c["emb"] /= np.linalg.norm(c["emb"], axis=1, keepdims=True)
        fx = {"scenario": sid, "version": 1, "note": "Q-38 parity fixture (features only, no media). Generated by tools/parity_fixtures.py",
              "clips": [to_fixture_clip(c) for c in clips], "expected": {}}
        for style in STYLES:
            fx["expected"][style] = python_decisions(clips, style)
        path = os.path.join(a.out, f"{sid}.json")
        with open(path, "w", encoding="utf-8") as f:
            json.dump(fx, f, ensure_ascii=False, separators=(",", ":"))
        index.append({"scenario": sid, "clips": len(clips), "bytes": os.path.getsize(path)})
        print(sid, len(clips), os.path.getsize(path), {s: (len(fx["expected"][s]["segments"]), fx["expected"][s]["total_sec"]) for s in STYLES})
    with open(os.path.join(a.out, "index.json"), "w", encoding="utf-8") as f:
        json.dump(index, f, ensure_ascii=False, indent=1)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    s1 = sub.add_parser("analyze")
    s1.add_argument("--cache", required=True)
    s1.add_argument("--sets", nargs="*", default=SETS)
    s2 = sub.add_parser("export")
    s2.add_argument("--cache", required=True)
    s2.add_argument("--out", required=True)
    s2.add_argument("--sets", nargs="*", default=SETS)
    s2.add_argument("--no-edge", action="store_true")
    a = p.parse_args(argv)
    analyze(a) if a.cmd == "analyze" else export(a)


if __name__ == "__main__":
    main()

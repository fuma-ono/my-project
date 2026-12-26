"""構成の決定(編集者の判断を規則で表したもの): 区間の評価 → 重複の整理 → 選択 → 順番と章 → 長さ → 拍への合わせ込み

出力は EDL(編集決定リスト)。各区間に「なぜ選んだか」を残し、評価の材料にする。
将来、構成判断を LLM(Claude など)に任せる場合も、同じ EDL の形で受け取る(planner_llm、承認待ち)。
"""
import numpy as np

from . import styles
from .analyze import CATEGORIES, FPS

CAT_WEIGHT = {"scenery": 1.0, "night": 1.0, "food": 0.9, "people": 0.9, "water": 0.9, "animal": 0.9,
              "nature": 0.8, "city": 0.75, "transport": 0.55, "indoor": 0.5, "sports": 1.0, "event": 0.95}
MIN_CUT_SEC = 2.0                         # 会話の無い区間の最短(秒)。実動画で 1.0 秒の区間ができたため(2026-11-22)
ENDING_CATS = ("scenery", "night", "water", "nature")


def _z(x):
    x = np.asarray(x, float)
    return (x - x.mean()) / (x.std() + 1e-6) if len(x) > 1 else np.zeros_like(x)


# Q-03(2026-12-06、Owner 承認): 映像として使えない動画は、撮った素材でも完成動画に入れない
DARK, BLOWN = 35, 230        # 明るさ(0〜255)の下限・上限。frame_scores の「暗すぎ・白飛び」と同じ
BLUR_SHARP = 5.0             # 鮮明さ(ラプラシアンの分散)がこれ未満は、ぼけて見えない
SHAKE_MOTION = 40.0          # 動きがこれを超え、かつ
SHAKE_SHARP = 150.0          # 鮮明さがこれ未満なら、大きなブレ・振り回し(動いていても鮮明なら、スポーツ・乗り物などの動きのある映像として使う)
SHARP_MOTION_FACTOR = 0.2    # 鮮明な速い動きの、評価での減点の割合(ぶれた振り回しは 1.0)
CLIP_USABLE_MIN = 0.3        # 使えるフレームがこの割合に満たない動画は、動画ごと除外する(QUALITY_EVAL の暫定の閾値と同じ)
GROUND_FREE = 0.0            # 床・地面への近さ(ground_margin: 場面の種類のどれより床・地面に近い幅)が、これを超えた分だけ減点する
GROUND_FULL = 0.08           # この幅で減点が最大になる(地面ばかりの映像。UGC-DAILY の 62fc は中央値 0.067、庭の 4730 は 0.118)
GROUND_PEN = 1.5             # 地面ばかりの映像の、見どころ(interest)の減点の最大(Q-17)。1.0 では 62fc の採用が 7 秒のまま変わらなかった
TEXT_FREE = 0.06             # 文字だけの画面への近さ(text_margin)が、これを超えた分だけ減点する(合成の図形の映像は 0.06 まで)
TEXT_FULL = 0.12             # この幅で減点が最大になる(UGC-DAILY の 3744 の題字は最大 0.129)
TEXT_PEN = 1.5               # 題字・ロゴの画面の、見どころの減点の最大(Q-18)
SEG_UNUSABLE_MAX = 0.5       # 区間の中の使えないフレームがこの割合を超える候補は使わない


def frame_unusable(f):
    """絶対的な使用可否(素材全体の相対値ではない): 真っ暗・白飛び・ぼけ・大きなブレ・ぼやけた床や地面。
    動きが大きいだけでは除かない: パラグライダーの映像(UGC-SPORT)は 9 割のフレームで動きが 40 を超えるが鮮明で、
    以前は動画ごと除外していた。ブレて使えない映像(UGC-VERT の室内の振り回し)は、動きが大きく鮮明さも低い"""
    return (f["bright"] < DARK or f["bright"] > BLOWN or f["sharp"] < BLUR_SHARP
            or (f["motion"] > SHAKE_MOTION and f["sharp"] < SHAKE_SHARP)
            # 床・地面を、ぼやけたまま映した映像(ポケットや手に持ったまま撮れた映像)。鮮明な地面は除かない(Q-16、IMG_4217)
            or (f.get("ground", False) and f["sharp"] < SHAKE_SHARP))


def clip_usable_share(c):
    fr = c["frames"]
    return 1.0 - sum(frame_unusable(f) for f in fr) / max(1, len(fr))


def frame_scores(clips, boost=None, face_boost=0.0):
    """すべての動画のフレームを同じ基準で採点する(動画どうしを比べるため、全体で標準化)。
    boost: 編集スタイルが重視する場面の種類への加点(ペットなら動物)、face_boost: 人の顔への加点"""
    boost = boost or {}
    allf = [f for c in clips for f in c["frames"]]
    sharp = _z([np.log1p(f["sharp"]) for f in allf])
    appeal = _z([f["appeal"] for f in allf])
    k = 0
    for c in clips:
        med_loud = float(np.median([f["loud"] for f in c["frames"]])) if c["frames"] else -60
        for f in c["frames"]:
            q = 0.6 * sharp[k]
            if f["bright"] < 35 or f["bright"] > 230:
                q -= 1.5                                   # 暗すぎ・白飛び
            if f["motion"] > 28:
                pen = min(2.0, (f["motion"] - 28) / 10)    # 手ぶれ・激しい振り回し
                # 動いていても鮮明なら、スポーツ・乗り物などの見せ場。frame_unusable と同じ考え方で、減点を小さくする(Q-06)
                q -= pen * (SHARP_MOTION_FACTOR if f["sharp"] >= SHAKE_SHARP else 1.0)
            interest = 0.9 * appeal[k]
            top = max(f["cat"], key=f["cat"].get)
            interest += 0.6 * CAT_WEIGHT.get(top, 0.6) + sum(b * f["cat"].get(k, 0.0) for k, b in boost.items())
            if f["faces"]:
                interest += 0.4 + min(0.6, f["face_area"] * 12) + face_boost    # 人の表情は思い出の中心
            if f["loud"] - med_loud > 8:
                interest += 0.3                              # 歓声・笑い声などの盛り上がり(音の山)
            # 鮮明でも地面ばかりの映像は、思い出の見どころにならない。場面の種類の判定(人・自然など)が付いても下げる(Q-17)
            gm = f.get("ground_margin", 0.0)
            interest -= GROUND_PEN * min(1.0, max(0.0, (gm - GROUND_FREE) / (GROUND_FULL - GROUND_FREE)))
            # 題字・ロゴなど文字だけの画面は、撮った場面ではない。種類の判定(スポーツなど)が付いても下げる(Q-18)
            tm = f.get("text_margin", -1.0)
            interest -= TEXT_PEN * min(1.0, max(0.0, (tm - TEXT_FREE) / (TEXT_FULL - TEXT_FREE)))
            f["score"] = float(q + interest)
            f["top"] = top
            k += 1


def _trim_to_best(c, nd, by_idx):
    """区間 c を長さ nd に縮める。区間の中で最も評価の高い部分を残す"""
    fr = by_idx[c["clip"]]["frames"]
    ia, ib, n = int(c["start"] * FPS), int(c["end"] * FPS), max(1, int(round(nd * FPS)))
    sc = np.array([f["score"] for f in fr[ia:ib]])
    i = int(np.convolve(sc, np.ones(n) / n, mode="valid").argmax()) if len(sc) >= n else 0
    c["start"] = round(c["start"] + i / FPS, 3)
    c["end"] = round(min(c["end"], c["start"] + nd), 3)


CUT_MARGIN = 0.12                         # 場面の切り替わりから離す秒数(前後のコマが混ざらないように)
MIN_SEC_PER_CUT = 3.0                     # 完成動画の中で、区間1つあたりの平均の長さの目安(切れ目が多すぎないように)
MIN_OUTPUT_SEC = 8.0         # 完成の最低の長さ。これに満たないうちは、評価の下限(FILL_MIN_SCORE)を適用しない
FILL_NEAR = 0.85             # 完成がすでに目標の長さのこの割合に達していたら、
FILL_OVER = 1.15             # 足した後に目標のこの割合を超える区間は、長さを埋めるためには足さない
FILL_MIN_SCORE = 0.0         # 長さを埋めるためだけに足す区間の評価の下限(各動画の代表は、この限りでない)
STILL_MOTION = 0.5           # 動きがこれ未満の区間は、止まった画(写真・静止した映像)
STILL_EDGE_SEC = 1.0         # 動いている区間の端に、止まった画はこの長さまで残す(Q-13)
SHRINK_OVER = 1.1           # 完成が目標の長さのこの割合を超えたら、会話の無い区間をそろって短くする
WEAK_REP = 0.3              # 各動画の代表でも、評価がこれ未満(会話なし)なら短く見せる(Q-15。0.5 以上では UGC-DAILY の動物の場面まで縮み、選ぶ場面の質が下がった)
WEAK_REP_SEC = 3.0          # その長さ。2.0 では UGC-VERT の区間の長さの中央値が 2 秒になり、カット・テンポが 5.00→4.69 に下がった
ROOM_GAIN = 0.1             # 短くする区間より、この分以上評価の高い場面だけを、場所を空けて足す(Q-12、C-03)
STILL_MAX_SEC = 2.0          # 止まった画で話の無い区間は、この長さまで(長く映すと、動画が止まったように見える。Q-08)
SPEECH_MERGE_GAP = 1.0       # 会話どうしの区間は、これ以内の間隔なら1つにつなぐ(会話の途中を切らない)


def trim_to_shot(start, end, cuts, margin=CUT_MARGIN):
    """区間 [start, end] が元動画の切り替わりをまたぐとき、いちばん長い側だけにする。またがなければそのまま"""
    inside = [t for t in cuts if start + 0.2 < t < end - 0.2]
    s, e = start, end
    if inside:
        pts = [start] + inside + [end]
        best = max(range(len(pts) - 1), key=lambda i: pts[i + 1] - pts[i])
        s = pts[best] + (margin if best > 0 else 0.0)
        e = pts[best + 1] - (margin if best + 1 < len(pts) - 1 else 0.0)
    for t in cuts:                                              # 端のすぐそばの切り替わりも、またがない(外へ寄せる)
        if s - 1e-9 <= t <= s + 0.2 + 1e-9:
            s = t + margin
        if e - 0.2 - 1e-9 <= t <= e + 1e-9:
            e = t - margin
    return round(s, 3), round(e, 3)


def shot_bounds(t, cuts, duration, margin=CUT_MARGIN):
    """時刻 t を含む、切り替わりに挟まれた範囲 (下限, 上限)"""
    lo = max([0.0] + [c + margin for c in cuts if c + margin <= t])
    hi = min([duration] + [c - margin for c in cuts if c - margin > t])
    return lo, hi


EDGE_SNAP = 1.5                           # 場面の先頭・末尾にこの秒数以内まで近いときは、先頭・末尾まで使う(途中から始まらない)
LEAD_IN, TAIL = 0.5, 0.4                  # 話の前の助走と、話の後の余韻(場面の内側で)


def natural_edges(start, end, cuts, duration, speech=False):
    """区間の始まりと終わりを、場面の自然な切れ目に寄せる。場面の先頭のすぐ近くから始まるなら先頭から、
    話を含むなら、話の前に少し助走をつけ、後に余韻を残す(「途中から始まる」「ぶつ切り」を避ける)"""
    lo, hi = shot_bounds((start + end) / 2, cuts, duration)
    s, e = start, end
    if s - lo <= EDGE_SNAP:
        s = lo
    if hi - e <= EDGE_SNAP:
        e = hi
    if speech:
        s, e = max(lo, s - LEAD_IN), min(hi, e + TAIL)
    return round(s, 3), round(e, 3)


SENT_MIN = 0.5               # これより短い文字起こしの文は、文の区切りの判定に使わない(品質評価 quality.speech_cuts と同じ)
SENT_MARGIN = 0.2            # 文の端からこれ以内の切れ目は「文の途中」とみなさない(同上)
SENT_PAD = 0.15              # 文を丸ごと含めるとき、文の前後に残す余白
SENT_MAX_LEN = 12.0          # 文を丸ごと含めるために広げてよい区間の長さの上限(超えるときは、その文を内側に外す)


def sentences(c):
    """文字起こし(ASR)の文の区切り [(始まり, 終わり)]。VAD の発話区間とは別に、話の切れ目を文の単位で見る"""
    return [(float(g["s"]), float(g["e"])) for g in (c.get("tsegments") or []) if g["e"] - g["s"] >= SENT_MIN]


def cuts_sentence(start, end, c):
    """区間の始まり・終わりのうち、文の途中に落ちている数(品質評価の『文の途中で切れている数』と同じ判定)"""
    n = 0
    for a, b in sentences(c):
        if a < end and b > start:
            n += sum(1 for edge in (start, end) if a + SENT_MARGIN < edge < b - SENT_MARGIN)
    return n


def sentence_edges(start, end, c, lo=0.0, hi=None, min_len=MIN_CUT_SEC, max_len=SENT_MAX_LEN):
    """区間の端が文の途中に落ちていたら、文の端に寄せる(Q-04: 文の途中でカットしない)。
    外へ広げて文を丸ごと含めるのを優先する。場面の範囲(lo〜hi)や長さの上限で広げられないときは、
    内側へ縮めてその文を外す。縮めると min_len に満たないときは、そのままにする(素材ごと消さない)"""
    hi = c["duration"] if hi is None else hi
    sents = sentences(c)
    s, e = start, end
    for _ in range(4):                                   # 広げた先が別の文に掛かることがあるので、落ち着くまで繰り返す
        changed = False
        for a, b in sents:
            if a + SENT_MARGIN < s < b - SENT_MARGIN:   # 始まりが文の途中
                ns = max(lo, a - SENT_PAD)
                if ns <= a + SENT_MARGIN and e - ns <= max(max_len, e - s):
                    s, changed = ns, True
                elif e - (b + SENT_PAD) >= min_len - 1e-6:
                    s, changed = min(hi, b + SENT_PAD), True
            if a + SENT_MARGIN < e < b - SENT_MARGIN:   # 終わりが文の途中
                ne = min(hi, b + SENT_PAD)
                if ne >= b - SENT_MARGIN and ne - s <= max(max_len, e - s):
                    e, changed = ne, True
                elif (a - SENT_PAD) - s >= min_len - 1e-6:
                    e, changed = max(lo, a - SENT_PAD), True
        if not changed:
            break
    return round(s, 3), round(e, 3)


LEN_BONUS = 0.15            # 候補の区間の長さ 1 秒あたりの加点


def shot_pieces(c):
    """場面(意味の変化で区切った shots)を、元動画の切り替わり(cuts)でも区切る。戻り値: [(開始フレーム, 終了フレーム)]"""
    cut_f = sorted({int(round(t * FPS)) for t in c.get("cuts", [])})
    for a, b in c["shots"]:
        pts = [a] + [f for f in cut_f if a < f < b] + [b]
        for x, y in zip(pts, pts[1:]):
            if y > x:
                yield x, y


def candidates(clips, min_len=2.0, max_len=5.0, speech_max=9.0):
    """ショットごとに、最も良い連続区間を候補にする。話している区間は文の切れ目まで含める"""
    out = []
    n_min = max(1, int(min_len * FPS))
    n_max = max(n_min, int(max_len * FPS))
    for c in clips:
        fr = c["frames"]
        todo = list(shot_pieces(c))
        while todo:
            a, b = todo.pop(0)
            seg = fr[a:b]
            if not seg:
                continue
            sc = np.array([f["score"] for f in seg])
            best, best_i, best_n = -1e9, 0, min(len(seg), n_max)
            for n in range(min(n_min, len(seg)), min(n_max, len(seg)) + 1):
                cs = np.convolve(sc, np.ones(n) / n, mode="valid")
                i = int(cs.argmax())
                val = cs[i] + LEN_BONUS * n / FPS           # 少し長い区間を好む(落ち着いて見られる)
                if val > best:
                    best, best_i, best_n = val, i, n
            # 長い場面(スポーツの連続した動き・歩きながらの自撮りなど)は、残りの部分からも候補を作る(Q-09)。
            # 1 つの場面から 1 候補だけだと、長い場面の他の見どころを選べない
            for x, y in ((a, a + best_i), (a + best_i + best_n, b)):
                if y - x >= n_max:
                    todo.append((x, y))
            s = (a + best_i) / FPS
            e = min(c["duration"], (a + best_i + best_n) / FPS)
            # 話の途中で切らない: 区間に掛かる発話を含める
            for sa, sb in c["speech"]:
                if sa < e and sb > s and (max(e, sb) - min(s, sa)) <= speech_max:
                    s, e = min(s, sa), max(e, sb)
            s, e = trim_to_shot(s, e, c.get("cuts", []))                 # 元動画の切り替わりをまたがない
            s, e = natural_edges(s, e, c.get("cuts", []), c["duration"], speech=any(sa < e and sb > s for sa, sb in c["speech"]))
            lo, hi = shot_bounds((s + e) / 2, c.get("cuts", []), c["duration"])
            s, e = sentence_edges(s, e, c, lo, hi, min_len=min_len)            # 文(ASR の区切り)の途中で始めない・終えない
            if e - s < min_len - 1e-3:                                   # 動画の終端に掛かって短くなった: 場面の内側で手前に伸ばす(素材ごと消さない)
                lo, hi = shot_bounds((s + e) / 2, c.get("cuts", []), c["duration"])
                if hi - lo >= min_len - 1e-3:
                    e = min(hi, max(e, s + min_len))
                    s = max(lo, e - min_len)
            if e - s < min(min_len, c["duration"]) - 1e-3:
                continue
            ia, ib = int(s * FPS), max(int(s * FPS) + 1, int(e * FPS))
            # 話の無い、止まった画は短く(SYN-1 で静止画を 3.9 秒使い、静止・繰り返しが増えた。Q-08)
            if e - s > STILL_MAX_SEC + 1e-6 and float(np.mean([f["motion"] for f in fr[ia:ib]])) < STILL_MOTION and \
                    not any(sa < e and sb > s for sa, sb in c["speech"]) and not any(a < e and b > s for a, b in sentences(c)):
                mid = (s + e) / 2
                s, e = round(mid - STILL_MAX_SEC / 2, 3), round(mid + STILL_MAX_SEC / 2, 3)
                ia, ib = int(s * FPS), max(int(s * FPS) + 1, int(e * FPS))
            # 動いている映像の端で、画が止まっている部分は使わない(元動画の止まった部分。再生が止まったように見える。Q-13)
            elif not any(sa < e and sb > s for sa, sb in c["speech"]) and not any(a < e and b > s for a, b in sentences(c)):
                mo = [f["motion"] for f in fr[ia:ib]]
                head = next((i for i, m in enumerate(mo) if m >= STILL_MOTION), len(mo))
                tail = next((i for i, m in enumerate(reversed(mo)) if m >= STILL_MOTION), len(mo))
                if head < len(mo) and max(head, tail) / FPS > STILL_EDGE_SEC:
                    # 止まった部分は STILL_EDGE_SEC まで残す。それで短すぎるときは、最短の長さまで止まった部分を残す
                    ns = s + max(0.0, head / FPS - STILL_EDGE_SEC)
                    ne = e - max(0.0, tail / FPS - STILL_EDGE_SEC)
                    if ne - ns < min_len:
                        ne = min(e, ns + min_len)
                        ns = max(s, ne - min_len)
                    s, e = round(ns, 3), round(ne, 3)
                    ia, ib = int(s * FPS), max(int(s * FPS) + 1, int(e * FPS))
            emb = c["emb"][ia:ib].mean(axis=0)
            emb /= np.linalg.norm(emb) + 1e-6
            cats = {}
            for f in fr[ia:ib]:
                cats[f["top"]] = cats.get(f["top"], 0) + 1
            top = max(cats, key=cats.get)
            # 話を含むか: VAD の発話、または文字起こしの文が掛かる(後の短縮や拍への合わせ込みで、話を切らないため)
            speech = any(sa < e and sb > s for sa, sb in c["speech"]) or any(a < e and b > s for a, b in sentences(c))
            out.append({"clip": c["idx"], "name": c["name"], "start": round(s, 3), "end": round(e, 3),
                        "score": float(np.mean([f["score"] for f in fr[ia:ib]])), "cat": top,
                        "cat_ja": CATEGORIES[top][0], "faces": int(max(f["faces"] for f in fr[ia:ib])),
                        "speech": speech, "created": c["created"], "emb": emb,
                        "unusable": float(np.mean([frame_unusable(f) for f in fr[ia:ib]])),
                        "sharp": float(np.mean([f["sharp"] for f in fr[ia:ib]])),
                        "motion": float(np.mean([f["motion"] for f in fr[ia:ib]]))})
    return out


def merge_adjacent(chosen, reasons, gap=0.35):
    """同じ動画で、時間が重なる・ほぼ隣り合う区間は1つにつなぐ。同じ映像の繰り返しや、連続した動き・話の途中のカットを避ける。
    評価の高い方の区間を残し、時間の範囲を広げる"""
    out = []
    for c in sorted(chosen, key=lambda c: (c["clip"], c["start"])):
        p = out[-1] if out else None
        if p is not None and p["clip"] == c["clip"] and c["start"] - p["end"] <= (SPEECH_MERGE_GAP if p["speech"] and c["speech"] else gap):
            s, o = (c, p) if c["score"] > p["score"] else (p, c)
            lo, hi = min(p["start"], c["start"]), max(p["end"], c["end"])
            s["start"], s["end"] = lo, hi
            s["dur"] = round(hi - lo, 3)
            s["speech"] = bool(p["speech"] or c["speech"])
            s["faces"] = max(p["faces"], c["faces"])
            reasons[id(s)] = reasons.get(id(s), "") + f"。隣り合う区間({o['start']:.1f}〜{o['end']:.1f}秒)を1つにつないだ"
            reasons[id(o)] = f"統合: 同じ動画の隣り合う区間と1つにつないだ(→ {lo:.1f}〜{hi:.1f}秒)"
            out[-1] = s
        else:
            out.append(c)
    return out


def fit_speech_to_beats(s0, e0, lo, hi, cl, beat):
    """話を含む区間 s0〜e0 を、場面 lo〜hi の内側で、拍の倍数の長さにする。話(VAD の発話・文)は切らない。
    できなければ None。戻り値: (開始, 終了)"""
    talk = [(a, b) for a, b in list(cl["speech"]) + list(sentences(cl)) if a < e0 and b > s0]
    t_lo = min([a for a, _ in talk] + [e0])
    t_hi = max([b for _, b in talk] + [s0])
    n = int((min(hi, e0) - max(lo, s0)) / beat + 1e-6)
    if n < 2:
        return None
    L = n * beat
    a_min, a_max = max(lo, t_hi - L), min(t_lo, hi - L)
    if a_min > a_max + 1e-6:
        return None
    a = min(max(e0 - L, a_min), a_max)                     # 終わりの位置をなるべく保つ
    return round(a, 3), round(a + L, 3)


def snap_to_beats(chosen, clips, beat):
    """拍への合わせ込み: 話していない区間は拍の倍数(2拍以上)の長さにして、カットを拍に乗せる。話は切らない。
    beat が無いときは長さだけを入れる。構成を決めた方法(規則・LLM)によらず同じ処理を使う"""
    if beat:
        for c in chosen:
            s0, e0 = c["start"], c["end"]
            d = c["end"] - c["start"]
            if c["speech"]:
                n = int(np.ceil(d / beat))                     # 話は切らず、次の拍まで伸ばす
            else:
                n = max(int(np.ceil(MIN_CUT_SEC / beat / 2)) * 2, int(round(d / beat / 2)) * 2)   # 1秒台の細切れにしない
            c["beats"] = n
            c["dur"] = n * beat
            cl = next(cl for cl in clips if cl["idx"] == c["clip"])
            clipdur = cl["duration"]
            lo, hi = shot_bounds((c["start"] + c["end"]) / 2, cl.get("cuts", []), clipdur)     # 元の切り替わりの内側に収める
            if c["dur"] > hi - lo:
                if not c["speech"]:
                    c["dur"] = max(beat * 2, int((hi - lo) / beat / 2) * 2 * beat)
                else:
                    # 話が動画(場面)の端まで続き、次の拍まで伸ばせない: 話の無い端を削って 1 拍短くする。
                    # 拍からずれた長さのままにすると、それより後のカットがすべて拍からずれる(Q-09、SYN-1)
                    fit = fit_speech_to_beats(s0, e0, lo, hi, cl, beat)
                    if fit:
                        c["start"], c["dur"] = fit[0], fit[1] - fit[0]
                    else:
                        c["dur"] = hi - lo
            c["start"] = min(max(c["start"], lo), max(lo, hi - c["dur"]))
            c["end"] = round(min(hi, c["start"] + c["dur"]), 3)
            c["start"] = round(c["start"], 3)
            if cuts_sentence(c["start"], c["end"], cl) > cuts_sentence(s0, e0, cl):
                # 拍に合わせたことで文の途中に掛かった: 拍の長さのまま端を寄せ直す。だめなら拍より文の区切りを優先して元の範囲に戻す
                L = c["end"] - c["start"]
                opts = [(s0, s0 + L), (e0 - L, e0), (s0, s0 + L + beat), (e0 - L - beat, e0)]
                ok = [(a, b) for a, b in opts if lo - 1e-6 <= a and b <= hi + 1e-6 and a <= s0 + 1e-6 and b >= e0 - 1e-6
                      and cuts_sentence(a, b, cl) <= cuts_sentence(s0, e0, cl)]
                c["start"], c["end"] = (round(ok[0][0], 3), round(ok[0][1], 3)) if ok else (s0, e0)
            c["dur"] = round(c["end"] - c["start"], 3)
    else:
        for c in chosen:
            c["dur"] = round(c["end"] - c["start"], 3)


def plan(clips, target=None, mood=None, beat=None, min_score=-0.8, dup_sim=0.93, mmr_lambda=0.75, style=None):
    """EDL を作る。target(秒)を省くと素材から決める。beat(秒)を渡すと区間の長さを拍の倍数にそろえる。
    style: 目的別の編集スタイル(styles.STYLES の名前。省くと Vlog)"""
    st = dict(styles.get(style))
    st["sec_per_cut"] = st["sec_per_cut"] or MIN_SEC_PER_CUT
    st["weak_sec"] = st["weak_sec"] or WEAK_REP_SEC
    fill_min = FILL_MIN_SCORE if st.get("fill_min") is None else st["fill_min"]
    style = style if style in styles.STYLES else styles.DEFAULT
    if mood is None and st["mood"]:
        mood = st["mood"]
    frame_scores(clips, st["boost"], st["face_boost"])
    cands = candidates(clips, max_len=st["cand_max"]) if st.get("cand_max") else candidates(clips)
    reasons = {}
    warning = None
    # 0) 映像として使えない動画を、動画ごと除外する(Q-03)。以前は「各動画から必ず 1 区間を残す」だったため、
    #    真っ黒・暗くぶれた動画まで採用し、完成動画の冒頭が真っ黒になった(REAL-3、2026-11-22)
    usable_share = {c["idx"]: clip_usable_share(c) for c in clips}
    bad_clips = {k for k, v in usable_share.items() if v < CLIP_USABLE_MIN}
    if bad_clips and len(bad_clips) == len(clips):
        by = {c["idx"]: c for c in clips}                           # すべて使えない: 最も見られる動画だけで作り、利用者に知らせる
        keep = max(usable_share, key=lambda k: (usable_share[k], -float(np.mean([abs(f["bright"] - 118.0) for f in by[k]["frames"]] or [255])),
                                                 float(np.mean([f["score"] for f in by[k]["frames"]] or [0]))))
        bad_clips.discard(keep)
        warning = "映像がとても暗い・ぶれている動画だけでした。いちばん見られる動画で作りました"
    kept_cands = []
    for c in cands:
        if c["clip"] in bad_clips:
            reasons[id(c)] = f"除外: 映像として使えない動画(使える映像が {usable_share[c['clip']] * 100:.0f}%)"
        elif c["unusable"] > SEG_UNUSABLE_MAX and not warning:
            reasons[id(c)] = f"除外: 区間の {c['unusable'] * 100:.0f}% が真っ暗・白飛び・ぼけ・大きなブレ"
        else:
            kept_cands.append(c)
    if cands and not kept_cands:                                   # 使える区間が 1 つも無い: 最も見られる区間だけで作り、知らせる
        least = min(cands, key=lambda c: (c["unusable"], -c["score"]))
        kept_cands.append(least)
        reasons.pop(id(least), None)
        warning = warning or "使える映像がほとんどありませんでした。いちばん見られる場面で作りました"
    # 1) 質の低い候補を外す(暗い・ぶれ・意味の薄い場面)。ただし各動画の最良の候補は、
    #    はっきりした欠陥(真っ暗・白飛び・大きなぶれ)が無ければ残す(撮った素材を無意味に捨てない)
    best_of = {}
    for c in kept_cands:
        if c["clip"] not in best_of or c["score"] > best_of[c["clip"]]["score"]:
            best_of[c["clip"]] = c
    good = []
    for c in kept_cands:
        defect = (c["motion"] > SHAKE_MOTION and c["sharp"] < SHAKE_SHARP) or c["sharp"] < BLUR_SHARP
        if c["score"] < min_score and not (best_of[c["clip"]] is c and not defect):
            reasons[id(c)] = "除外: 画質または見どころの評価が低い"
        else:
            good.append(c)
    # 2) ほぼ同じ場面(連写・撮り直し)は評価の高い方だけ残す
    good.sort(key=lambda c: -c["score"])
    uniq = []
    for c in good:
        # 会話を含む区間どうしは、見た目が似ていても話の中身が違うので重複として扱わない
        dup = next((u for u in uniq if float(u["emb"] @ c["emb"]) > dup_sim and not (u["speech"] and c["speech"])), None)
        # 同じ動画の時間が重なる候補(発話に合わせて伸ばした区間など)は、同じ映像が2回出るので片方だけ
        over = next((u for u in uniq if u["clip"] == c["clip"] and
                     min(u["end"], c["end"]) - max(u["start"], c["start"]) > 0.3 * min(u["end"] - u["start"], c["end"] - c["start"])), None)
        if over is not None and dup is None:
            reasons[id(c)] = f"除外: {over['name']} の {over['start']:.1f}〜{over['end']:.1f}秒 と時間が重なる(評価の高い方を使用)"
            continue
        if dup is not None:
            reasons[id(c)] = f"除外: {dup['name']} の {dup['start']:.1f}秒 とほぼ同じ場面(評価の高い方を使用)"
        else:
            uniq.append(c)
    # 2b) スタイルの区間の長さの上限(SNS はテンポよく 3 秒まで)。会話の区間は切らない
    by_idx = {c["idx"]: c for c in clips}
    if st["max_cut"]:
        for c in uniq:
            if not c["speech"] and c["end"] - c["start"] > st["max_cut"] + 1e-3:
                _trim_to_best(c, st["max_cut"], by_idx)
                reasons[id(c)] = f"{styles.get(style)['label']}のテンポに合わせて {st['max_cut']:.1f} 秒に短縮"
    # 3) 長さの決定: 良い素材の量に応じて(Vlog は 15〜75 秒。スタイルごとに変える)
    material = sum(c["end"] - c["start"] for c in uniq)
    if target is None:
        a_, b_, lo_, hi_ = st["target"]
        target = float(np.clip(a_ + b_ * material, lo_, hi_))
    # 4) 選択: 使える動画のすべてから少なくとも1区間(撮った素材を無意味に捨てない)→ 残りを評価と多様性(MMR)で
    chosen = []
    by_clip = {}
    for c in uniq:
        by_clip.setdefault(c["clip"], []).append(c)
    for k, cs in by_clip.items():
        best = max(cs, key=lambda c: c["score"])
        chosen.append(best)
        reasons[id(best)] = f"採用: この動画で最も評価の高い場面({best['cat_ja']})"
        # 撮った素材として残すが、見どころの少ない動画は短く見せ、空いた時間を良い場面に回す(Q-15。Owner の比較で「庭 2 秒」を選んだ、C-03)
        if best["score"] < WEAK_REP and not best["speech"] and best["end"] - best["start"] > st["weak_sec"] + 1e-3:
            _trim_to_best(best, st["weak_sec"], by_idx)
            reasons[id(best)] += f"。見どころが少ないため {st['weak_sec']:.1f} 秒に短縮"
    total = sum(c["end"] - c["start"] for c in chosen)
    rest = [c for c in uniq if c not in chosen]
    while rest and total < target:
        # 長さを埋めるためだけの追加は、評価の下限(FILL_MIN_SCORE)を満たすものに限る。ただし、完成が最低の長さ(MIN_OUTPUT_SEC)に
        # 満たないうちは、評価が低くても足す(短すぎる動画より、少し質の落ちる場面を含む動画のほうが良い)
        pool = [c for c in rest if c["score"] >= fill_min or total < MIN_OUTPUT_SEC]
        # 目標の長さに近いときは、大きく超える区間を足さない(足した後に他の区間を削ることになる。Q-09)
        if total >= FILL_NEAR * target:
            pool = [c for c in pool if total + (c["end"] - c["start"]) <= FILL_OVER * target]
        if not pool:
            break
        def mmr(c):
            sim = max(float(c["emb"] @ s["emb"]) for s in chosen) if chosen else 0
            return mmr_lambda * c["score"] - (1 - mmr_lambda) * 3 * sim
        nxt = max(pool, key=mmr)
        rest.remove(nxt)
        chosen.append(nxt)
        total += nxt["end"] - nxt["start"]
        reasons[id(nxt)] = f"採用: 評価が高く、他と違う場面({nxt['cat_ja']})" if nxt["score"] >= fill_min else \
            f"採用: 完成が短すぎるため、評価は低いが足した({nxt['cat_ja']})"
    # 4b) 各動画の代表だけで長さが埋まり、それより良い場面が入らないとき: 評価の低い代表(会話なし)を最短まで縮めて場所を空け、
    #     良い場面を足す。1 つの平凡な場面を長く見せるより、良い場面を 1 つ多く見せる(Q-12。Owner の比較で「庭 2 秒 + 自撮りもう 1 場面」を選んだ、C-03)
    max_seg0 = max(len(by_clip), int(target / st["sec_per_cut"]))
    for x in sorted(rest, key=lambda c: -c["score"]):
        if x["score"] < fill_min or len(chosen) >= max_seg0:
            break
        xd = x["end"] - x["start"]
        need = total + xd - (SHRINK_OVER * target - 0.05)    # 少し余裕を持たせる(後の全体の短縮が働かないように)
        if need <= 0 or any(float(x["emb"] @ s["emb"]) > dup_sim for s in chosen):
            continue
        cheap = sorted((c for c in chosen if not c["speech"] and c["score"] < x["score"] - ROOM_GAIN
                        and c["end"] - c["start"] > MIN_CUT_SEC + 1e-3), key=lambda c: c["score"])
        if sum(c["end"] - c["start"] - MIN_CUT_SEC for c in cheap) < need - 1e-6:
            continue
        for c in cheap:
            if need <= 1e-6:
                break
            d = c["end"] - c["start"]
            nd = max(MIN_CUT_SEC, d - need)
            _trim_to_best(c, nd, by_idx)
            need -= d - (c["end"] - c["start"])
            total -= d - (c["end"] - c["start"])
            reasons[id(c)] = reasons.get(id(c), "") + f"。より良い場面を入れるため {nd:.1f} 秒に短縮"
        rest.remove(x)
        chosen.append(x)
        total += xd
        reasons[id(x)] = f"採用: 評価の低い場面を短くして足した、より良い場面({x['cat_ja']})"
    chosen = merge_adjacent(chosen, reasons)
    if st["max_cut"]:                                              # つないだ区間も、スタイルの長さの上限に収める
        for c in chosen:
            if not c["speech"] and c["end"] - c["start"] > st["max_cut"] + 1e-3:
                _trim_to_best(c, st["max_cut"], by_idx)
    total = sum(c["end"] - c["start"] for c in chosen)
    rest = [c for c in rest if c not in chosen]
    for c in rest:
        reasons.setdefault(id(c), "不採用: 評価が低く、長さを埋めるためだけには使わない" if c["score"] < fill_min else "不採用: 長さの上限に収まらない(評価が下位)")
    # 長すぎるとき: 評価の低いものから落とす(各動画の代表は残す)
    reps = {max(cs, key=lambda c: c["score"])["clip"]: max(cs, key=lambda c: c["score"]) for cs in by_clip.values()}
    # 切れ目が多すぎないように: 区間1つあたり平均 3 秒以上になる数まで(各動画の代表は残す)
    max_seg = max(len(reps), int(target / st["sec_per_cut"]))
    while len(chosen) > max_seg:
        worst = min((c for c in chosen if reps.get(c["clip"]) is not c), key=lambda c: c["score"], default=None)
        if worst is None:
            break
        chosen.remove(worst)
        total -= worst["end"] - worst["start"]
        reasons[id(worst)] = "不採用: 切れ目が多くなりすぎるため(評価が下位)"
    while total > target * 1.25 and len(chosen) > len(reps):
        worst = min((c for c in chosen if reps.get(c["clip"]) is not c), key=lambda c: c["score"])
        chosen.remove(worst)
        total -= worst["end"] - worst["start"]
        reasons[id(worst)] = "不採用: 全体の長さに収めるため(評価が下位)"
    # まだ長いとき: 会話の無い区間を中央に寄せて短くする(最短 2 秒)。会話は切らない
    if total > target * SHRINK_OVER:
        # まず、見どころの少ない場面(会話なし)を最短まで縮める。他の場面までそろって削るのはその後(Q-15)
        excess = total - (SHRINK_OVER * target - 0.05)
        for c in sorted((c for c in chosen if not c["speech"] and c["score"] < WEAK_REP), key=lambda c: c["score"]):
            d = c["end"] - c["start"]
            if excess <= 1e-6 or d <= MIN_CUT_SEC + 1e-3:
                continue
            nd = max(MIN_CUT_SEC, d - excess)
            _trim_to_best(c, nd, by_idx)
            excess -= d - (c["end"] - c["start"])
            reasons[id(c)] = reasons.get(id(c), "") + f"。全体の長さに収めるため {nd:.1f} 秒に短縮"
        total = sum(c["end"] - c["start"] for c in chosen)
    if total > target * SHRINK_OVER:
        quiet = [c for c in chosen if not c["speech"]]
        fixed = sum(c["end"] - c["start"] for c in chosen if c["speech"])
        room = max(0.0, target - fixed)
        qsum = sum(c["end"] - c["start"] for c in quiet)
        if quiet and qsum > room:
            r = max(room / qsum, 0.0)
            for c in quiet:
                d = c["end"] - c["start"]
                nd = max(2.0, d * r)
                if nd < d:
                    mid = (c["start"] + c["end"]) / 2
                    c["start"], c["end"] = round(mid - nd / 2, 3), round(mid + nd / 2, 3)
                    reasons[id(c)] = reasons.get(id(c), "") + "。全体の長さに合わせて短縮"
        total = sum(c["end"] - c["start"] for c in chosen)
    # 5) 順番: 撮影した順(時系列がいちばん自然な物語になる)。同じ動画の中は時刻順
    chosen.sort(key=lambda c: (c["created"], c["clip"], c["start"]))
    # 締め: 最後の章に景色・夜景があれば、それを最後に回して少し長めに
    tail = chosen[-max(1, len(chosen) // 4):]
    end_c = next((c for c in reversed(tail) if c["cat"] in ENDING_CATS), None)
    if end_c is not None and end_c is not chosen[-1]:
        chosen.remove(end_c)
        chosen.append(end_c)
        reasons[id(end_c)] += "。締めの場面として最後に配置"
    # 掴み: 冒頭は、最初の章で最も印象的な場面から始める
    head = chosen[:max(1, len(chosen) // 4)]
    hook = max(head, key=lambda c: c["score"])
    if hook is not chosen[0] and not hook["speech"]:
        chosen.remove(hook)
        chosen.insert(0, hook)
        reasons[id(hook)] += "。冒頭の掴みとして最初に配置"
    # 6) 章: 撮影時刻が20分以上空いたら章を分ける(つなぎ方を変える目安)
    chapter, prev_t = 0, None
    for c in chosen:
        if prev_t is not None and abs(c["created"] - prev_t) > 1200:
            chapter += 1
        c["chapter"] = chapter
        prev_t = c["created"]
    snap_to_beats(chosen, clips, beat)
    if mood is None:
        cats = [c["cat"] for c in chosen]
        lively = sum(1 for c in chosen if c["faces"] or c["motion"] > 8) / max(1, len(chosen))
        mood = "bright" if lively > 0.4 else ("emotional" if cats.count("scenery") + cats.count("night") > len(cats) / 2 else "calm")
    edl = [{k: v for k, v in c.items() if k != "emb"} | {"reason": reasons.get(id(c), "")} for c in chosen]
    rejected = [{k: v for k, v in c.items() if k != "emb"} | {"reason": reasons.get(id(c), "")}
                for c in cands if c not in chosen]
    return {"target_sec": round(target, 2), "material_good_sec": round(material, 2), "mood": mood, "warning": warning, "style": style,
            "clips_excluded_unusable": sorted(bad_clips),
            "total_sec": round(sum(c["dur"] for c in chosen), 2), "segments": edl, "rejected": rejected,
            "n_candidates": len(cands)}


def metrics(clips, edl, beat=None, dup_sim=0.93):
    """完成した構成を、同じ物差しで測る客観指標(無料版と Sonnet 版の比較・6項目の評価の材料)。
    聴感・映像の好み・満足度は測れない(人の確認が必要)"""
    by = {c["idx"]: c for c in clips}
    segs = edl["segments"]
    embs, scores, defects, speech_cut = [], [], 0, 0
    for s in segs:
        c = by[s["clip"]]
        ia, ib = int(s["start"] * FPS), max(int(s["start"] * FPS) + 1, int(s["end"] * FPS))
        fr = c["frames"][ia:ib] or c["frames"][-1:]
        scores.append(float(np.mean([f.get("score", 0.0) for f in fr])))
        e = c["emb"][ia:ib].mean(axis=0) if len(c["emb"][ia:ib]) else c["emb"][-1]
        embs.append(e / (np.linalg.norm(e) + 1e-6))
        sharp = float(np.mean([f["sharp"] for f in fr]))
        bright = float(np.mean([f["bright"] for f in fr]))
        motion = float(np.mean([f["motion"] for f in fr]))
        defects += bool(sharp < 5 or motion > 40 or bright < 35 or bright > 230)
        for sa, sb in c["speech"]:                                  # 話の途中で切れているか(区間に掛かる発話が丸ごと入っていない)
            if sa < s["end"] and sb > s["start"] and (sa < s["start"] - 0.15 or sb > s["end"] + 0.15):
                speech_cut += 1
    dup = sum(1 for i in range(len(embs)) for j in range(i + 1, len(embs)) if float(embs[i] @ embs[j]) > dup_sim)
    beat_err = None
    if beat and segs:
        beat_err = round(float(np.mean([abs(s["dur"] / beat - round(s["dur"] / beat)) for s in segs])), 3)
    pool = [f.get("score", 0.0) for c in clips for f in c["frames"]]
    cats = [s.get("cat") for s in segs]
    return {"segments": len(segs), "total_sec": round(sum(s["dur"] for s in segs), 1),
            "clips_used": len({s["clip"] for s in segs}), "clips_total": len(clips),
            "mean_score": round(float(np.mean(scores)), 2) if scores else None, "pool_mean_score": round(float(np.mean(pool)), 2) if pool else None,
            "defect_segments": defects, "near_duplicate_pairs": dup, "speech_cut_segments": speech_cut,
            "categories_used": len(set(cats)), "beat_error": beat_err,
            "opens_with_score_rank": (sorted(scores, reverse=True).index(scores[0]) + 1) if scores else None,
            "ends_with_scenery": bool(cats) and cats[-1] in ENDING_CATS}

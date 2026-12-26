"""EDL から1本の動画を書き出す: 区間の切り出し(大きさ・fps をそろえる。向きが違う素材はぼかした背景で埋める)
→ 拍に乗せたカットでつなぐ → BGM と元の音(会話は聞こえるように、それ以外は雰囲気として小さく)を混ぜる → 字幕"""
import os

import numpy as np

from .. import proc, subtitles
from . import captions, music, styles, title as titles

FPS = 30
LUFS_MUSIC = -16.0           # 完成動画の音の大きさの目標(統合ラウドネス)。SNS・動画サービスの目安に合わせる
NORM_MAX_GAIN_DB = 12.0      # 音の大きさをそろえるときの増減の上限(ほぼ無音の動画を大きく持ち上げない)
# 書き出しのリミッターの上限(0.75 ≒ -2.5 dBFS)。0.84 では、音の大きさをそろえた後に標本の間のピーク(True Peak)が -0.8 dBTP まで出た
SUB_MIN_CONF = 0.70          # 字幕にする文(Whisper の区切り)の、語の確信度の平均の下限。間違った字幕より、字幕なしを選ぶ
SUB_MIN_WORD = 0.10          # 1語でもこれを下回る文は出さない
SUB_MIN_SEC = 0.70           # これより短い文(相づち・単語の途中で切れた断片)は出さない
SUB_END_TOL = 0.06           # 語の終わりが区間の終わりをこれ以内だけ越えても、その語を字幕に入れる(Q-28)。文字起こしの最後の語の
                             # 終わりは、動画の長さを少し越えることがある(SYN-2: 「た。」11.776 秒、動画 11.76 秒 →「思いまし」で切れていた)
DEFAULT_SUB_STYLE = "clean"
# 字幕の字の大きさと高さ(Q-35・Q-37、iOS の VideoRenderer.subtitleFontSize・TextRenderer.subtitleBottom と同じ値)。
# 横は短辺の 6.5%(1920×1080 で 70 画素、最小 46)、下端は高さの 8%。縦は短辺の 7%(1080×1920 で 75 画素、最小 50)、下端は高さの 23%。
# 横を 5%(54 画素)から上げた理由(Q-37、2026-12-26): 横の動画はスマホを縦に持ったまま写真のアプリで見ることが多く、上下に黒帯が
# 付いて幅いっぱいの小さな絵になる(6.9 型で 5% は約 12pt、6.5% は約 16pt = iOS の本文 17pt に近い)。全画面・テレビでは、日本の
# 放送の字幕の大きさ(画面の高さの約 1/15 = 6.7%)と同じくらいで、大きすぎない。縦は手に持った画面いっぱいに見るので 7% のまま。
# 1 行 16 文字・2 行までと左右の余白(幅の 6%)は同じ。横の 1 行は 16 文字で幅の 6 割強(文字数の上限で決まる)、縦の 1 行は約 12 文字
SUB_FONT_RATIO, SUB_FONT_MIN = 0.065, 46
SUB_FONT_RATIO_PORTRAIT, SUB_FONT_MIN_PORTRAIT = 0.07, 50
SUB_BOTTOM, SUB_BOTTOM_PORTRAIT = 0.08, 0.23
SUB_MARGIN_LR = 0.06
# 最初・最後のフェード(秒)。Q-35: 最初は黒からフェードインせず、最初のコマから絵にする(写真のサムネイル・共有のプレビューが
# 黒くならないように。iOS と同じ)。最後のフェードアウトは残す
FIRST_FADE_IN_SEC = 0.0
LAST_FADE_OUT_SEC = 1.2


def subtitle_font_size(w, h):
    """字幕の字の大きさ(画素)。縦(高さ > 幅)は短辺の 7%(最小 50)、それ以外は 6.5%(最小 46)"""
    short = min(w, h)
    if h > w:
        return max(SUB_FONT_MIN_PORTRAIT, int(short * SUB_FONT_RATIO_PORTRAIT))
    return max(SUB_FONT_MIN, int(short * SUB_FONT_RATIO))


def subtitle_bottom(w, h):
    """字幕の文字の下端の、画面の下からの高さ(高さに対する割合)"""
    return SUB_BOTTOM_PORTRAIT if h > w else SUB_BOTTOM


def dedupe_repeats(words, min_chars=3):
    """直後に同じ言い回しが繰り返されるとき(「これは、これは何でしょう」)、後ろの繰り返しを取り除く。
    語(トークン)の境目が合うときだけ取り除く。読点・空白は無視して比べる"""
    import re
    out = list(words)
    for _ in range(4):
        text = "".join(w["w"] for w in out)
        starts, pos = [], 0
        for w in out:
            starts.append(pos)
            pos += len(w["w"])
        plain = [(i, ch) for i, ch in enumerate(text) if ch not in "、,，。 　"]
        s = "".join(ch for _, ch in plain)
        m = re.search(r"(.{%d,12}?)\1" % min_chars, s)
        if not m:
            break
        a, b = plain[m.start()][0], plain[m.start() + len(m.group(1)) - 1][0] + 1      # 取り除く範囲(最初のコピー。後ろに続く言葉を残す)
        drop = [i for i, w in enumerate(out) if starts[i] >= a and starts[i] + len(w["w"]) <= b + 1]      # 語の後ろの読点は一緒に外す
        covered = sum(len(out[i]["w"]) for i in drop)
        if not drop or covered < (b - a) - 3:                                          # 境目が合わない
            break
        out = [w for i, w in enumerate(out) if i not in drop]
    return out


def confident_words(clip, start, end, min_conf=SUB_MIN_CONF, min_word=SUB_MIN_WORD):
    """区間 [start, end] の中で、字幕にしてよい語を、文(Whisper の区切り)ごとのグループにして返す。確信度が高い文だけ。
    文の境目にある語は、重なりが最も大きい1つの文にだけ入れる(二重にならない)。戻り値: (グループのリスト, 出さなかった文の数)"""
    dur = clip.get("duration")
    tol = 1.0 if dur is not None and end >= dur - SUB_END_TOL else SUB_END_TOL   # 動画の終わりまで使う区間: 最後の語は越えていてよい
    words = [w for w in (clip.get("words") or []) if start <= w["s"] < end and w["e"] <= end + tol]
    sgs = [sg for sg in (clip.get("tsegments") or []) if sg["e"] > start and sg["s"] < end]
    groups = {i: [] for i in range(len(sgs))}
    for w in words:
        best, best_ov = None, 0.0
        for i, sg in enumerate(sgs):
            ov = min(w["e"], sg["e"]) - max(w["s"], sg["s"])
            if ov > best_ov:
                best, best_ov = i, ov
        if best is not None:
            groups[best].append(w)
    keep, dropped = [], 0
    for i in range(len(sgs)):
        ws = groups[i]
        if not ws:
            continue
        ps = [w["p"] for w in ws]
        if sum(ps) / len(ps) >= min_conf and min(ps) >= min_word and ws[-1]["e"] - ws[0]["s"] >= SUB_MIN_SEC:
            keep.append(ws)
        else:
            dropped += 1
    return keep, dropped


def canvas_for(clips, segments, short=1080, orientation="auto"):
    """書き出しの向き: 採用した区間の長さで多い向き(スタイルが縦を指定したら縦)。短辺 short"""
    if orientation == "portrait":
        return short, short * 16 // 9
    by = {c["idx"]: c for c in clips}
    port = sum(s["dur"] for s in segments if by[s["clip"]]["height"] > by[s["clip"]]["width"])
    land = sum(s["dur"] for s in segments) - port
    return (short, short * 16 // 9) if port >= land else (short * 16 // 9, short)


# Q-05(2026-12-06): 暗い場面の露出補正。解析した明るさ(縮小した灰色画像の平均、0〜255)から、区間ごとにガンマで持ち上げる
EXPO_DARK = 80.0             # 区間の平均の明るさがこれ未満なら補正する
EXPO_TARGET = 105.0          # 補正後に目指す明るさ(平均)
EXPO_MAX_GAMMA = 1.8         # 持ち上げすぎると、暗部のノイズが目立つ(目視で確かめる)


def exposure_gamma(frames):
    """区間のフレーム(解析結果)から、ffmpeg の eq=gamma の値を決める。補正しないときは 1.0"""
    if not frames:
        return 1.0
    m = float(np.mean([f["bright"] for f in frames]))
    if m >= EXPO_DARK or m < 8.0:                     # 十分に明るい / 真っ黒(持ち上げても見えるものが無い)
        return 1.0
    g = np.log(m / 255.0) / np.log(EXPO_TARGET / 255.0)
    return round(float(min(EXPO_MAX_GAMMA, max(1.0, g))), 3)


# Q-11(2026-12-06): カットでの明るさの段差を和らげる。隣り合う区間の、カットの前後の明るさの差が大きいときだけ、
# 両側の区間をガンマで少しずつ寄せる(区間全体の明るさを変える。場面の雰囲気を変えすぎないよう上限を置く)
MATCH_THR = 35.0             # カットの前後の明るさの差(0〜255)がこれを超えたら寄せる(品質の物差しは 40 超を段差とする)
MATCH_SHARE = 0.3            # 1 つのカットで、差のこの割合ずつ両側を寄せる
MATCH_MAX = 20.0             # 1 区間の明るさを動かす上限
MATCH_RANGE = (40.0, 225.0)  # これより暗い・明るい区間は動かさない(夜景・逆光・雪などの意図した明るさ)


def _lifted(m, g):
    """明るさ m(0〜255)の区間に eq=gamma=g をかけた後の、おおよその明るさ"""
    return 255.0 * (max(m, 1e-3) / 255.0) ** (1.0 / g)


def match_gammas(edges, gammas):
    """edges: 区間ごとの (平均, 始まりの明るさ, 終わりの明るさ)。gammas: 露出補正のガンマ。
    戻り値: 区間ごとに、露出補正に掛け合わせるガンマ(1.0 = 変えない)"""
    n = len(edges)
    lift = [[_lifted(v, gammas[i]) for v in edges[i]] for i in range(n)]
    shift = [0.0] * n
    for i in range(n - 1):
        d = lift[i + 1][1] - lift[i][2]                       # 次の区間の始まり − この区間の終わり
        if abs(d) > MATCH_THR:
            shift[i] += MATCH_SHARE * d
            shift[i + 1] -= MATCH_SHARE * d
    out = []
    for i in range(n):
        m = lift[i][0]
        sh = float(np.clip(shift[i], -MATCH_MAX, MATCH_MAX))
        if abs(sh) < 1.0 or not (MATCH_RANGE[0] <= m <= MATCH_RANGE[1]):
            out.append(1.0)
            continue
        out.append(round(float(np.log(m / 255.0) / np.log((m + sh) / 255.0)), 3))
    return out


def segment_edges(frames, shown=None, start=None, end=None):
    """区間の (平均, 始まりの明るさ, 終わりの明るさ)。解析の明るさ(2 fps)から。
    shown: フレームごとに、書き出しで見える範囲の明るさを返す関数(Q-36。None は元の画面全体の明るさ)。
    start・end(Q-36): 始まり・終わりの明るさを、区間の最初・最後のフレームではなく、カットの時刻に最も近いフレームで測る
    (segment_frames の最初のフレームは区間の始まりより最大 0.5 秒前で、書き出しには映らないことがある)"""
    b = [(shown(f) if shown else f["bright"]) for f in frames] or [0.0]
    i0, i1 = 0, len(b) - 1
    if frames and start is not None:
        i0 = min(range(len(frames)), key=lambda k: abs(frames[k]["t"] - start))
    if frames and end is not None:
        i1 = min(range(len(frames)), key=lambda k: abs(frames[k]["t"] - end))
    return float(np.mean(b)), float(b[i0]), float(b[i1])


# Q-36(2026-12-24): カットの明るさの段差は、元の画面全体ではなく、書き出しで実際に見える範囲の明るさで測る。
# SNS で切り抜いた窓は元の画面の 3 割ほどの幅で、窓の外の明るさは見えない。切り抜けずに帯になる区間は、縮めた全体(帯)と、
# 中央を拡大してぼかし −0.08 暗くした余白のうち、帯に隠れない上下(または左右)とを合わせた明るさになる
# (UGC-SPORT の SNS で、ライブの映像の余白に見えるのは暗い客席の上下で、明るい舞台の中央は帯に隠れていた)
BAND_BG_DARKEN = 0.08 * 255.0   # ぼかした余白の明るさの下げ(_segment の eq=brightness=-0.08)


def _grid_sum(grid, x0, y0, x1, y1):
    """縦横 n 等分のます目の明るさ grid(上の行から、各行は左から)の、四角 (x0, y0)〜(x1, y1)(0〜1)の
    明るさ × 面積の合計と面積(ます目と重なる面積で重み付け。ます目の中は一様とみなす)"""
    n = int(round(len(grid) ** 0.5))
    tot = area = 0.0
    for r in range(n):
        oy = min(y1, (r + 1) / n) - max(y0, r / n)
        if oy <= 0:
            continue
        for c in range(n):
            ox = min(x1, (c + 1) / n) - max(x0, c / n)
            if ox > 0:
                tot += ox * oy * grid[r * n + c]
                area += ox * oy
    return tot, area


def shown_brightness(f, clip, w, h, crop_x=None):
    """1 コマの、書き出し(w×h)で見える範囲の明るさ(0〜255、露出補正の前)。ます目の明るさが無い解析(古いキャッシュ)は画面全体。
    crop_x: 切り抜いて全面にするときの位置(crop_center の値)。None は全体を縮めて置き、余白をぼかす"""
    full = float(f["bright"])
    grid = f.get("bright_grid")
    sw, sh = clip.get("width") or 0, clip.get("height") or 0
    if not grid or sw <= 0 or sh <= 0:
        return full
    if crop_x is not None:                                    # 縦いっぱいに拡大して、横の窓だけを見せる
        win = (sh * w / h) / sw
        if win >= 1.0:
            return full
        left = crop_x * (1.0 - win)
        t, a = _grid_sum(grid, left, 0.0, left + win, 1.0)
        return t / a if a > 0 else full
    fit, fill = min(w / sw, h / sh), max(w / sw, h / sh)
    fw, fh = sw * fit / w, sh * fit / h                       # 縮めた全体(帯)の幅・高さ(画面に対する割合)
    fa = fw * fh
    if fa >= 0.999:
        return full
    wx, wy = w / (sw * fill), h / (sh * fill)                 # 余白: 全面に拡大して中央を切り抜いた範囲(元の画面に対する割合)
    bx0, by0 = (1 - wx) / 2, (1 - wy) / 2
    t, a = _grid_sum(grid, bx0, by0, bx0 + wx, by0 + wy)
    hx0, hy0 = bx0 + wx * (1 - fw) / 2, by0 + wy * (1 - fh) / 2   # 余白のうち、帯に隠れる中央
    th, ah = _grid_sum(grid, hx0, hy0, hx0 + wx * fw, hy0 + wy * fh)
    bg = (t - th) / (a - ah) if a - ah > 1e-9 else full
    return fa * full + (1.0 - fa) * max(0.0, bg - BAND_BG_DARKEN)


def shown_edges(frames, clip, w, h, crop_x=None, start=None, end=None):
    """区間の (平均, 始まり, 終わり) の、書き出しで見える範囲の明るさ(match_gammas に渡す)。start・end は区間の元の時刻"""
    return segment_edges(frames, lambda f: shown_brightness(f, clip, w, h, crop_x), start, end)


def segment_frames(clip, s):
    from .analyze import FPS as AFPS
    ia = int(s["start"] * AFPS)
    ib = max(ia + 1, int(np.ceil(s["end"] * AFPS)))
    return clip["frames"][ia:ib]


# Q-21(2026-12-12): 撮影の時間が離れた場面(章)の境目だけ、短いディゾルブでつなぐ。同じ章の中は拍に乗せたハードカットのまま
XFADE_SEC = 0.5              # 章の境目のディゾルブの長さ(前の区間の続きを、次の区間の頭に重ねる。完成の長さは変わらない)


def dissolve_after(segs, rule="chapter", d=XFADE_SEC):
    """区間 i の後にディゾルブを入れるか。rule: chapter = 章(撮影時間が離れた所)の境目、clip = 元の動画が変わる所すべて
    (シネマ)、none = 入れない。どちらの区間も d の 2 倍以上の長さのときだけ"""
    out = []
    for a, b in zip(segs, segs[1:]):
        edge = (a.get("chapter", 0) != b.get("chapter", 0)) if rule == "chapter" else (a["clip"] != b["clip"]) if rule == "clip" else False
        out.append(bool(edge) and d > 0 and min(a["dur"], b["dur"]) >= 2 * d)
    return out + [False]


def join_with_dissolves(parts, durs, xf_after, out, d=XFADE_SEC):
    """parts: 区間ごとの中間ファイル(xf_after[i] のとき、区間 i は d 秒長く書き出してある)。
    ディゾルブでつながる区間をまとめて 1 つに書き出し直す。戻り値: concat に渡すファイルの一覧"""
    runs, cur = [], [0]
    for i in range(1, len(parts)):
        if xf_after[i - 1]:
            cur.append(i)
        else:
            runs.append(cur)
            cur = [i]
    runs.append(cur)
    files = []
    for r in runs:
        if len(r) == 1:
            files.append(parts[r[0]])
            continue
        ins, fc, prev, off = [], [], "[0:v]", 0.0
        for j, i in enumerate(r):
            ins += ["-i", parts[i]]
        for j in range(1, len(r)):
            off += durs[r[j - 1]]
            lab = f"[x{j}]"
            fc.append(f"{prev}[{j}:v]xfade=transition=fade:duration={d}:offset={off:.3f}{lab}")
            prev = lab
        o = os.path.join(os.path.dirname(out), f"run{r[0]:03d}.mp4")
        n = int(round(sum(durs[i] for i in r) * FPS))
        proc.run(["ffmpeg", "-y", "-v", "error", *ins, "-filter_complex", ";".join(fc), "-map", prev, "-frames:v", str(n),
                  "-c:v", "libx264", "-preset", "veryfast", "-crf", "17", "-pix_fmt", "yuv420p", "-r", str(FPS), o],
                 timeout=600, mem_limit_mb=3000)
        files.append(o)
    return files


KB_MOTION = 1.0              # 区間のフレームの動きの中央値がこれ未満(ほぼ止まった画)なら、ゆっくり寄る(Ken Burns)
KB_STILL_SHARE = 0.4         # 区間の中の止まった画(動き < KB_MOTION)がこの割合以上なら寄る
KB_MIN_SEC = 1.5             # これより短い区間には使わない
KB_ZOOM = 0.06               # 区間の終わりまでに寄る割合(6%。気づかない程度に、画が止まって見えないように)


def wants_ken_burns(frames, dur):
    """止まった画(写真・三脚の映像・動きの止まった場面)は、そのままだと動画が止まったように見える(Q-08・Q-13)。
    ゆっくり寄って、画に動きを付ける。動いている映像には使わない"""
    if dur < KB_MIN_SEC or not frames:
        return False
    # 止まった画が区間の 4 割以上(2 秒の区間で 0.8 秒ほど)。中央値では、SNS の 2 秒の区間で 1.2 秒止まって見えた(2026-12-12)
    return float(np.mean([f["motion"] < KB_MOTION for f in frames])) >= KB_STILL_SHARE


def ken_burns_filter(w, h, n, zoom=KB_ZOOM):
    """中央に向かってゆっくり寄る。2 倍に拡大してから寄せ、1 画素ずつのがたつきを抑える"""
    return (f"scale={2 * w}:{2 * h},zoompan=z='1+{zoom}*on/{max(1, n - 1)}':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)'"
            f":d=1:s={w}x{h}:fps={FPS}")


# 縦の書き出しに横の素材を置くとき(SNS)、切り抜いて全面にするかどうか。切り抜くと元の幅の 3 割ほどしか残らないので、
# 拡大しすぎてぼやける素材(720p など)と、人が左右に離れて収まらない場面は、これまでどおり全体を見せて余白をぼかす
CROP_MAX_UPSCALE = 2.7       # 元の画素を何倍まで拡大してよいか(1080p を縦 1920 にすると 1.78 倍、720p は 2.67 倍、540p は 3.56 倍)。
                             # Q-35: 2.0 → 2.7(iOS の RenderPlanner.cropMaxUpscale と同じ)。720p の横の動画も縦いっぱいにする
CROP_SAMPLES = 5             # 顔を探すコマの数(区間に均等に)


def _sample_rgb(src, s, n=CROP_SAMPLES, width=640):
    """区間から n コマを RGB で取り出す(顔の位置を探すため)"""
    out = []
    for k in range(n):
        t = s["start"] + s["dur"] * (k + 0.5) / n
        raw = proc.run_bytes(["ffmpeg", "-v", "error", "-ss", f"{t:.3f}", "-i", src, "-frames:v", "1",
                              "-vf", f"scale={width}:-2", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], timeout=120)
        if raw:
            hh = len(raw) // (width * 3)
            out.append(np.frombuffer(raw[:hh * width * 3], np.uint8).reshape(hh, width, 3))
    return out


def crop_center(clip, s, w, h, faces_fn=None, frames=None):
    """切り抜いて全面にするときの横の中心(0〜1、0.5 が中央)。切り抜かないときは None。
    人の顔が写っていれば顔(面積で重み付け)を中心にする。顔が切り抜きの幅に収まらなければ切り抜かない"""
    sw, sh = clip["width"], clip["height"]
    if sw * h <= sh * w * 1.05:                          # 素材の方が縦長か同じ向き: 切り抜く必要がない
        return None
    if h / sh > CROP_MAX_UPSCALE:                         # 縦いっぱいにすると拡大しすぎる
        return None
    win = (sh * w / h) / sw                              # 切り抜く幅(元の幅に対する割合)
    if faces_fn is None:
        from .models import Faces
        faces_fn = Faces()
    if frames is None:
        frames = _sample_rgb(clip["path"], s)
    boxes = []
    for f in frames:
        fw = f.shape[1]
        boxes += [(x / fw, (x + bw) / fw, bw * bh) for x, y, bw, bh, sc in faces_fn(f)]
    if not boxes:                                         # 顔が無ければ中央。目立つ物を探す方法(色の違い・輪郭・CLIP)は
        return 0.5                                        # 犬の場面で道ばたの草に寄るなど当てにならなかった(2026-12-13)
    lo, hi = min(b[0] for b in boxes), max(b[1] for b in boxes)
    if hi - lo > win:                                     # 人が左右に離れていて、切り抜くと誰かが切れる
        return None
    tot = sum(b[2] for b in boxes)
    cx = sum((b[0] + b[1]) / 2 * b[2] for b in boxes) / tot
    left = min(max(cx - win / 2, hi - win), lo)          # 窓の左端: 顔の中心に寄せつつ、全員が窓に入る範囲で
    left = min(max(left, 0.0), 1.0 - win)                # 画面の外に出さない
    return round(left / (1.0 - win), 4) if win < 1.0 else 0.5


def _segment(src, s, w, h, out, fade_in=0.0, fade_out=0.0, gamma=1.0, ken_burns=False, tail=0.0, crop_x=None):
    """1区間を切り出して、大きさ・fps・色をそろえた中間ファイル(映像のみ)を作る。
    tail: 次の区間へのディゾルブのために、区間の後ろに足す秒数(元の動画が足りなければ最後のコマを伸ばす)
    crop_x: 切り抜いて全面にするときの切り抜きの位置(0 = 左端、1 = 右端)。None は全体を見せて余白をぼかす"""
    n = int(round((s["dur"] + tail) * FPS))
    expo = f"eq=gamma={gamma:.3f}," if gamma and abs(gamma - 1.0) > 1e-3 else ""
    kb = f"{ken_burns_filter(w, h, n)}," if ken_burns else ""
    pad = f"tpad=stop_mode=clone:stop_duration={tail:.3f}," if tail else ""
    if crop_x is not None:
        place = f"scale={w}:{h}:force_original_aspect_ratio=increase,crop={w}:{h}:x='(iw-{w})*{crop_x:.4f}':y='(ih-{h})/2',"
    else:
        place = (f"split[a][b];[a]scale={w}:{h}:force_original_aspect_ratio=increase,crop={w}:{h},boxblur=24:2,eq=brightness=-0.08[bg];"
                 f"[b]scale={w}:{h}:force_original_aspect_ratio=decrease[fg];[bg][fg]overlay=(W-w)/2:(H-h)/2,")
    vf = f"{expo}{place}fps={FPS},{pad}{kb}eq=saturation=1.08:contrast=1.03,format=yuv420p"
    if fade_in:
        vf += f",fade=t=in:st=0:d={fade_in}"
    if fade_out:
        vf += f",fade=t=out:st={max(0.0, s['dur'] - fade_out):.3f}:d={fade_out}"
    proc.run(["ffmpeg", "-y", "-v", "error", "-ss", f"{s['start']:.3f}", "-i", src, "-t", f"{s['dur'] + tail + 0.5:.3f}",
              "-filter_complex", vf, "-frames:v", str(n), "-an", "-c:v", "libx264", "-preset", "veryfast", "-crf", "17",
              "-r", str(FPS), out], timeout=600, mem_limit_mb=3000)
    return n


def _audio(src, start, dur, sr=music.SR):
    raw = proc.run_bytes(["ffmpeg", "-v", "error", "-ss", f"{start:.3f}", "-i", src, "-t", f"{dur:.3f}", "-vn",
                          "-ac", "2", "-ar", str(sr), "-f", "f32le", "-"], timeout=300)
    a = np.frombuffer(raw, np.float32).reshape(-1, 2)
    n = int(round(dur * sr))
    if len(a) < n:
        a = np.vstack([a, np.zeros((n - len(a), 2), np.float32)])
    return a[:n]


def _rms_db(x):
    return 20 * np.log10(max(float(np.sqrt(np.mean(x ** 2))) if len(x) else 0.0, 1e-6))


def _ramp(n, sr, a=0.02):
    k = min(n // 2, int(a * sr))
    g = np.ones(n)
    if k:
        g[:k] = np.linspace(0, 1, k)
        g[-k:] = np.linspace(1, 0, k)
    return g


def normalize_loudness(mix, sr, work, target=LUFS_MUSIC, max_gain=NORM_MAX_GAIN_DB):
    """完成の音全体を、目標の統合ラウドネスにそろえる(BGM だけの動画は -21 LUFS 前後で、他の動画より小さく聞こえた)。
    ピークは書き出しのリミッターで抑える"""
    from .. import audio
    p = os.path.join(work, "mix_measure.wav")
    audio.write_wav(p, mix.astype(np.float32), sr)
    lufs, _ = audio.integrated_lufs(p)
    if lufs is None or not np.isfinite(lufs) or lufs <= -69.0:           # 無音(ebur128 は -70 を返す)
        return mix, {"lufs_before": lufs, "gain_db": 0.0}
    g = float(np.clip(target - lufs, -max_gain, max_gain))
    return (mix * 10 ** (g / 20)).astype(np.float32), {"lufs_before": round(lufs, 1), "gain_db": round(g, 1)}


PEAK_CEIL_DB = -3.0          # 書き出しの前に、標本のピークをここまでに抑える(AAC と標本の間のピークの余裕。リミッターはその後の保険)
LIMIT_BLOCK_SEC = 0.002      # 先読みリミッターの計算の単位
LIMIT_LOOKAHEAD_SEC = 0.006  # ピークの手前から下げ始める長さ
LIMIT_RELEASE_SEC = 0.15     # 下げた音量を戻す速さ(短いと音が揺れて聞こえる)


def limit_peaks(mix, sr, ceil_db=PEAK_CEIL_DB):
    """先読みのピークリミッター(ブロック単位)。シネマの静かな BGM を -16 LUFS まで持ち上げたとき、書き出しのリミッター
    (alimiter)だけでは True Peak が +0.9 dBTP まで出た(2026-12-12)。ピークの手前から下げ、ゆっくり戻す"""
    ceil = 10 ** (ceil_db / 20)
    n = len(mix)
    if n == 0:
        return mix
    blk = max(1, int(LIMIT_BLOCK_SEC * sr))
    nb = (n + blk - 1) // blk
    pk = np.abs(np.pad(mix, ((0, nb * blk - n), (0, 0)))).max(axis=1).reshape(nb, blk).max(axis=1)
    if pk.max() <= ceil:
        return mix
    need = np.minimum(1.0, ceil / np.maximum(pk, 1e-9))
    la = max(1, int(round(LIMIT_LOOKAHEAD_SEC / LIMIT_BLOCK_SEC)))
    padded = np.concatenate([need, np.ones(la)])
    g = np.min(np.stack([padded[i:i + nb] for i in range(la + 1)]), axis=0)       # 先読み: この先 la ブロックの最小
    g = np.minimum(g, np.concatenate([[1.0], g[:-1]]))                            # 前のブロックからも下げ始める
    rel = 1 - np.exp(-LIMIT_BLOCK_SEC / LIMIT_RELEASE_SEC)
    out = np.empty(nb)
    cur = 1.0
    for i in range(nb):
        cur = g[i] if g[i] < cur else cur + (min(1.0, g[i]) - cur) * rel
        out[i] = cur
    gs = np.interp(np.arange(n), np.arange(nb) * blk + blk / 2, out)
    gs = np.minimum(gs, np.repeat(out, blk)[:n])                                  # 補間でピークのブロックの下げが緩まないように
    return (mix * gs[:, None]).astype(np.float32)


TP_MAX_DB = -1.2             # 完成の True Peak の上限(書き出しの検査は -1 dBTP)。AAC にすると、標本のピークより 2 dB ほど上がることがある


def _keep_true_peak(mp4, wav, sr):
    """書き出した後の True Peak を測り、上限を超えていれば、音だけを下げて付け直す(映像はそのまま)。
    シネマの BGM では、-3 dBFS に抑えた音が AAC で -0.8 dBTP になった(2026-12-12)。戻り値: 下げた dB(0 は何もしない)"""
    from .. import audio
    _, tp = audio.integrated_lufs(mp4)
    if tp is None or not np.isfinite(tp) or tp <= TP_MAX_DB:
        return 0.0
    g = round(TP_MAX_DB - 0.3 - tp, 2)
    fix = mp4 + ".tp.mp4"
    proc.run(["ffmpeg", "-y", "-v", "error", "-i", mp4, "-f", "f32le", "-ar", str(sr), "-ac", "2", "-i", os.path.abspath(wav),
              "-map", "0:v", "-map", "1:a", "-c:v", "copy", "-af", f"volume={g}dB,alimiter=limit=0.75:level=false",
              "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-shortest", fix], timeout=1200, mem_limit_mb=3000)
    os.replace(fix, mp4)
    return g


# Q-24(2026-12-13): 会話の無い場面どうしのカットで、環境音が 20 ミリ秒で切り替わり、場面ごとに音が途切れて聞こえる。
# 前の場面の音をカットの後まで少し残し、次の場面の音をカットの少し前から始めて、重ねて入れ替える(J/L カット)。
# 会話の区間は文の頭・終わりで切っているので触らない。ディゾルブの境目は映像と同じ長さで既に重ねている
AMBIENT_OVERLAP_SEC = 0.25


def ambient_overlaps(segs, xf, by, d=AMBIENT_OVERLAP_SEC):
    """区間ごとに、カットの前に足す秒数(pre)と後に足す秒数(post)。元の動画にその分の音がある所だけ"""
    pre, post = [0.0] * len(segs), [0.0] * len(segs)
    for k in range(len(segs) - 1):
        a, b = segs[k], segs[k + 1]
        if a["speech"] or b["speech"] or xf[k]:
            continue
        ca, cb = by[a["clip"]], by[b["clip"]]
        if not (ca.get("has_audio") and cb.get("has_audio")):
            continue
        if a["start"] + a["dur"] + d <= ca.get("duration", 0.0) and b["start"] - d >= 0.0:
            post[k], pre[k + 1] = d, d
    return pre, post


def render(clips, edl, out, work, music_track=None, subtitles_on=True, short=1080, subtitle_style=DEFAULT_SUB_STYLE, title_on=True):
    """戻り値: dict(書き出しの情報)"""
    os.makedirs(work, exist_ok=True)
    by = {c["idx"]: c for c in clips}
    segs = edl["segments"]
    st = styles.get(edl.get("style"))
    xd = st["xfade"] or XFADE_SEC
    w, h = canvas_for(clips, segs, short, st["orientation"])
    parts, lst, t, timeline = [], [], 0.0, []
    seg_fr = [segment_frames(by[s["clip"]], s) for s in segs]
    expo = [exposure_gamma(fr) for fr in seg_fr]
    crops = [crop_center(by[s["clip"]], s, w, h) if st.get("fill") == "crop" else None for s in segs]
    match = match_gammas([shown_edges(fr, by[s["clip"]], w, h, cx, s["start"], s["end"])                 # Q-36
                          for fr, s, cx in zip(seg_fr, segs, crops)], expo)
    xf = dissolve_after(segs, st["dissolve"], xd)
    for i, s in enumerate(segs):
        p = os.path.join(work, f"seg{i:03d}.mp4")
        s["exposure_gamma"] = round(expo[i] * match[i], 3)
        s["match_gamma"] = match[i]
        s["ken_burns"] = wants_ken_burns(seg_fr[i], s["dur"])
        s["dissolve_out"] = xf[i]
        s["crop_x"] = crops[i]
        _segment(by[s["clip"]]["path"], s, w, h, p, fade_in=FIRST_FADE_IN_SEC if i == 0 else 0.0,
                 fade_out=LAST_FADE_OUT_SEC if i == len(segs) - 1 else 0.0, gamma=s["exposure_gamma"], ken_burns=s["ken_burns"],
                 tail=xd if xf[i] else 0.0, crop_x=s["crop_x"])
        parts.append(p)
        timeline.append((t, t + s["dur"]))
        t += s["dur"]
    total = t
    lst = [f"file '{os.path.abspath(p)}'" for p in join_with_dissolves(parts, [s["dur"] for s in segs], xf, os.path.join(work, "x"), xd)]
    with open(os.path.join(work, "concat.txt"), "w") as f:
        f.write("\n".join(lst) + "\n")
    video = os.path.join(work, "video.mp4")
    proc.run(["ffmpeg", "-y", "-v", "error", "-f", "concat", "-safe", "0", "-i", os.path.join(work, "concat.txt"),
              "-c", "copy", video], timeout=600)
    # 音: 元の音(会話は前に、その他は雰囲気として小さく)+ BGM(会話のときは下げる)
    sr = music.SR
    n = int(round(total * sr))
    orig = np.zeros((n, 2), np.float32)
    duck = np.ones(n)
    pre, post = ambient_overlaps(segs, xf, by)
    for k, ((a, b), s) in enumerate(zip(timeline, segs)):
        tail = xd if xf[k] else 0.0                     # 章の境目では、元の音も映像と同じ長さで重ねて入れ替える
        p0, p1 = pre[k], post[k]                        # 環境音どうしのカットでは、前後に少し重ねて入れ替える(J/L カット)
        x = _audio(by[s["clip"]]["path"], s["start"] - p0, p0 + s["dur"] + tail + p1) if by[s["clip"]]["has_audio"] \
            else np.zeros((int(round((p0 + s["dur"] + tail + p1) * sr)), 2))
        i0 = int(round((a - p0) * sr))
        j0 = int(round(p0 * sr))
        nd = int(round(s["dur"] * sr))
        level = _rms_db(x[j0:j0 + nd])
        x = x[:max(0, min(len(x), n - i0))]
        target = -20.0 if s["speech"] else -34.0               # 会話ははっきり、環境音は小さく残す
        g = 10 ** ((target - level) / 20) if level > -70 else 0.0
        g = min(g, 10.0)
        env = _ramp(len(x), sr)
        kk = min(len(x), int(xd * sr))
        if tail and kk:
            env[-kk:] = np.minimum(env[-kk:], np.linspace(1, 0, kk))
        if k and xf[k - 1] and kk:
            env[:kk] = np.minimum(env[:kk], np.linspace(0, 1, kk))
        if j0:
            env[:2 * j0] = np.minimum(env[:2 * j0], np.linspace(0, 1, min(len(env), 2 * j0)))
        q = int(round(p1 * sr))
        if q:
            env[-2 * q:] = np.minimum(env[-2 * q:], np.linspace(1, 0, min(len(env), 2 * q)))
        orig[i0:i0 + len(x)] += (x * g * env[:, None]).astype(np.float32)
        if s["speech"]:
            duck[i0:i0 + min(len(x), nd)] = 10 ** (-12 / 20)   # 会話の間は BGM を 12dB 下げる
    k = int(0.3 * sr)                                          # 下げ・戻しを滑らかに
    duck = np.convolve(duck, np.ones(k) / k, mode="same")
    if music_track is None:
        music_track, _, _, _ = music.generate(total + 1, edl.get("mood", "bright"))
    m = music_track[:n]
    if len(m) < n:
        m = np.vstack([m, np.zeros((n - len(m), 2), np.float32)])
    m = m * (10 ** ((-22.0 - _rms_db(m)) / 20))                # BGM の基準の大きさ
    fo = int(min(2.0, total / 4) * sr)
    m[-fo:] *= np.linspace(1, 0, fo)[:, None]                  # 終わりはフェードアウト
    mix = m * duck[:, None] + orig
    mix, norm = normalize_loudness(mix, sr, work)
    mix = limit_peaks(mix, sr)
    wav = os.path.join(work, "mix.f32")
    mix.astype(np.float32).tofile(wav)
    # 字幕: 採用した区間の会話だけ(元の動画の時刻 → 完成動画の時刻)
    ass = None
    sub_dropped, sub_skipped, sub_fast = 0, [], 0
    if subtitles_on:
        evs = []
        st_fs = subtitle_font_size(w, h)
        for (a, b), s in zip(timeline, segs):                  # 出力の区間ごとに作り、区間をまたいで字幕を出さない
            groups, dr = confident_words(by[s["clip"]], s["start"], s["end"])
            sub_dropped += dr
            fpath = subtitles.STYLES[subtitle_style]["font_path"] if subtitle_style else None
            for kept in groups:                                # 文ごとに別の字幕にする(複数の文を1つに詰め込まない)
                kept, why = captions.clean_words(dedupe_repeats(kept))   # 言い淀み・合図・撮影の確認を外す
                if kept is None:
                    sub_skipped.append(why)
                    continue
                kept = captions.arabic_numerals(kept)          # 日付・時刻・数量は算用数字(「2026年11月1日」)
                words = [dict(wd, s=wd["s"] - s["start"] + a, e=min(wd["e"] - s["start"] + a, b)) for wd in kept]
                for e in subtitles.build_events(words, lambda x: x, w, st_fs, 4, int(w * SUB_MARGIN_LR), font_path=fpath,
                                                max_line_chars=captions.LINE_CHARS) if words else []:
                    e["e"] = min(e["e"], b)
                    e["seg"], e["voice_s"] = (a, b), e.get("src_s", e["s"])
                    if e["e"] - e["s"] > 0.2:
                        evs.append(e)
        evs.sort(key=lambda e: e["s"])
        for e1, e2 in zip(evs, evs[1:]):                       # 字幕どうしを重ねない
            e1["e"] = min(e1["e"], e2["s"] - 0.02)
        evs = [e for e in evs if e["e"] - e["s"] > 0.2]
        sub_fast = captions.fit_reading_speed(evs)             # 1 秒 8 文字まで(空き時間に延ばす・隣から譲ってもらう)
        if evs:
            ass = os.path.join(work, "subs.ass")
            with open(ass, "w", encoding="utf-8") as f:
                f.write(subtitles.to_ass([dict(s=e["s"], e=e["e"], lines=e["lines"]) for e in evs], w, h, st_fs, 4,
                                         int(w * SUB_MARGIN_LR), int(h * subtitle_bottom(w, h)), style=subtitle_style))
    # 冒頭のタイトル(撮影日だけ。スタイルごとの見た目。撮影日がわからなければ出さない)
    tt = titles.plan_title(clips, segs, edl.get("style")) if title_on else None
    tass, tspan = titles.write(tt, w, h, total, work) if tt else (None, None)
    filt = ([f"ass={os.path.basename(ass)}"] if ass else []) + ([f"ass={tass}"] if tass else [])
    vf = ["-vf", ",".join(filt)] if filt else []
    tmp = os.path.abspath(out) + ".part.mp4"
    proc.run(["ffmpeg", "-y", "-v", "error", "-i", os.path.abspath(video), "-f", "f32le", "-ar", str(sr), "-ac", "2",
              "-i", os.path.abspath(wav), *vf, "-af", "alimiter=limit=0.75:level=false",
              "-c:v", "libx264", "-preset", "veryfast", "-crf", "19", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k",
              "-movflags", "+faststart", "-shortest", tmp], timeout=1200, mem_limit_mb=3000, cwd=work if filt else None)
    tp_fix = _keep_true_peak(tmp, wav, sr)
    os.replace(tmp, out)
    return {"size": [w, h], "duration": round(total, 3), "segments": len(segs), "subtitles": bool(ass), "loudness": norm, "true_peak_fix_db": tp_fix,
            "subtitle_sentences_dropped_low_confidence": sub_dropped, "subtitle_utterances_skipped": sub_skipped,
            "subtitle_events_too_fast": sub_fast, "title": dict(tt, span=tspan) if tt else None,
            "subtitle_events": [(round(e["s"], 2), round(e["e"], 2), "/".join(e["lines"])) for e in (evs if subtitles_on else [])]}

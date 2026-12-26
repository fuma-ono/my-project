"""テロップ生成 v2(P8〜P10 の改善。検証用)

1. 文の区切り: 「。」「？」「！」と半角「?」「!」で必ず区切る(P10)
2. 1回に表示する量: 最大2行。入りきらない文は意味の切れ目で複数回の表示に分ける(P9)
3. 改行位置: BudouX の文節境界を候補にし、読点の直後を優先。
   数字・年月日・時刻・英単語の内側では区切らない(P8)。ひらがなの語の内側(BudouX の誤り)は vae/rules/linebreak_rules.json の規則で避ける(Q-32)
   文節の境目が少ないとき(ひらがなだけの長い文)は、助詞の後 > 「て・で」の後 > 言い終わりの後 の順に好む(同じファイルの preferred_break_after、Q-33)
4. はみ出し: IPAゴシック(太字・縁取り込み)の実寸で1行の幅を測り、画面幅から左右余白を引いた幅に収める
5. 表示時間: 0.8秒未満の表示は隣とまとめるか、前後の空き時間に延ばす。次の表示と重ねない。
   短い空白(0.3秒未満)で表示が途切れてちらつかないよう、次の表示まで延ばす
"""
import json
import re
from pathlib import Path

import budoux

BUDOUX = budoux.load_default_japanese_parser()
FONT_PATH = "/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf"
SENT_END = ("。", "？", "！", "?", "!")
# 表示単位の終わりで消してから表示する句読点(「？」「！」は表示する)。幅・文字数はこれを消した後の文字で測る(Q-34)
UNIT_STRIP = "、。,，"
# 区切ってはいけない範囲: 数字(+単位)の連続、時刻・日付、英数字の語
PROTECT = re.compile(
    r"(?:[0-9０-９]+(?:[.,．][0-9０-９]+)?(?:年|月|日|時|分|秒|%|％|円|歳|個|回|人|倍|件|本|台|割|万|億)?)"
    r"(?:[0-9０-９]+(?:[.,．][0-9０-９]+)?(?:年|月|日|時|分|秒|半|%|％|円|歳|個|回|人|倍|件|本|台|割|万|億))*半?"
    r"|[A-Za-zＡ-Ｚａ-ｚ][A-Za-zＡ-Ｚａ-ｚ0-9０-９\-'’]*")


# 字幕の見た目(オーナーの指摘 2026-11-22「フォントも字幕のデザインも変」への対応。既定は legacy のまま、
# ハイライトは style で選ぶ。色は ASS の BGR 表記)。font_path は幅の測定に使い、font_name は描画(libass)に使う
NOTO_BOLD = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"
STYLES = {
    # 標準: 太めの端正なゴシック、白、細い黒の縁取りと影
    "clean": dict(font_name="Noto Sans CJK JP", font_path=NOTO_BOLD, bold=1, primary="&H00FFFFFF", outline_c="&H00101010",
                  back="&H80000000", border_style=1, outline_mult=0.075, shadow=2, margin_mult=1.0),
    # ポップ: 丸みのある極太、白、ピンクの太い縁取り
    "pop": dict(font_name="M PLUS 2 ExtraBold", font_path="/usr/share/fonts/opentype/mplus/Mplus2-ExtraBold.otf", bold=0,
                primary="&H00FFFFFF", outline_c="&H008A5AFF", back="&H80000000", border_style=1, outline_mult=0.14, shadow=3,
                margin_mult=1.0),
    # 帯: 半透明の黒い帯に白い文字(どんな背景でも読める)
    "box": dict(font_name="Noto Sans CJK JP", font_path=NOTO_BOLD, bold=1, primary="&H00FFFFFF", outline_c="&H99000000",
                back="&H99000000", border_style=3, outline_mult=0.22, shadow=0, margin_mult=1.0),
}


class Measurer:
    def __init__(self, font_size, outline, font_path=None):
        self.font = None
        try:
            from PIL import ImageFont
            self.font = ImageFont.truetype(font_path or FONT_PATH, font_size)
        except Exception:  # Pillow が無い環境では字数で概算
            pass
        self.fs, self.outline = font_size, outline

    def width(self, text):
        text = ass_text(text)                       # 実際に描画する文字(全角に置き換えた後)で測る
        if self.font:
            w = self.font.getlength(text)
        else:
            w = sum(self.fs * (0.55 if ord(c) < 0x2000 else 1.0) for c in text)
        return w * 1.04 + 2 * self.outline        # 太字表示の分の余裕 + 縁取り


def protected_spans(text):
    return [(m.start(), m.end()) for m in PROTECT.finditer(text) if m.end() - m.start() > 1]


HIRA = re.compile(r"[ぁ-ゖー]")
KATA_KANJI = re.compile(r"[ァ-ヺ一-龯々]")
LONG_PHRASE = 6        # BudouX の 1 文節がこの文字数以上なら、中にも区切りの候補を足す(Q-28)
POLITE_END = ("ました", "でした", "ません", "ます", "です")
# 丁寧・過去の言い終わりの後に続いても、まだ同じ文節のひらがな(ですね・ましたけど・ますか・ですので・ですから・ですし …)
POLITE_CONT = "かねよけがしのでとなら"
# 「て・で」の後に続いても、まだ同じ文節のひらがな(ている・てる・ておく・てあげる・てく・てきた・ても・ては・てほしい・てみる・
# てた・てしまう・です・でしょう・までに・でない・てから・てね・てよ・ての・てば・できる・まってて)
TE_CONT = "いるおあくきもはほみたしすさゃにながかねよやのばんてで"


def inner_breaks(ph):
    """BudouX が区切らなかった長い文節(ひらがなの多い文字起こし: 「おいしくてまたきたいと」「いってきましたてん内は」)の中の
    区切りの候補(文節の先頭からの位置)。分けた両側が 2 文字以上になる位置だけ(Q-28)
    1. 丁寧・過去の言い終わり(です・ます・ました・でした・ません)の後: 「すばらしかったです/ケーキも」
    2. ひらがなの「〜て・〜で」の後で、補助の言葉(いる・おく・くる・みる・しまう など)が続かない所: 「おいしくて/また」
    3. 引用の「と」の後に「おも・思」が続く所: 「いこうと/おもってます」
    4. 「を」の後: 「ごはんを/たべに」
    5. 「〜たり・〜だり」の後: 「いいなおしたり/すこし」"""
    out = []
    for p in range(2, len(ph) - 1):
        a, nxt = ph[:p], ph[p]
        prev = ph[p - 1]
        ok = False
        if a.endswith(POLITE_END) and (KATA_KANJI.match(nxt) or (HIRA.match(nxt) and nxt not in POLITE_CONT)):
            ok = True
        elif prev in "てで" and HIRA.match(ph[p - 2]) and HIRA.match(nxt) and nxt not in TE_CONT \
                and ph[p:p + 2] not in ("ます", "まし", "ませ"):         # 「おもって/ます」(=ています)は分けない
            ok = True
        elif a.endswith(("たり", "だり")) and HIRA.match(nxt):
            ok = True
        elif prev == "と" and (ph[p:p + 2] == "おも" or nxt == "思"):
            ok = True
        elif prev == "を":
            ok = True
        if ok:
            out.append(p)
    return out


# 分けてはいけない位置の規則(Q-32)。iOS 版と同じファイルを使う(ENGINE_PORTING_SPEC.md §9)
LINEBREAK_RULES = json.loads((Path(__file__).parent / "rules" / "linebreak_rules.json").read_text(encoding="utf-8"))
NO_LINE_START = set(LINEBREAK_RULES["no_line_start"])
SINGLE_ATTACH_PREV = set(LINEBREAK_RULES["single_kana_attach_previous"])
NO_BREAK_WORDS = [re.compile(w) for w in LINEBREAK_RULES["words"]]
# 改行の位置の好み(Q-33): 順に 助詞の後 > 「て・で」の後 > 言い終わりの後。各組は (前の正規表現, 後ろの正規表現) の並び
PREFERRED_AFTER = [[(re.compile(q["before"]), re.compile(q["after"])) for q in g["patterns"]]
                   for g in LINEBREAK_RULES["preferred_break_after"]]
PENALTY = LINEBREAK_RULES["break_penalty"]


GROUP_NAMES = [g["name"] for g in LINEBREAK_RULES["preferred_break_after"]]
UNIT_LIKE_COMMA = set(PENALTY.get("unit_like_comma", []))


def preferred_rank(text, p):
    """位置 p が preferred_break_after の何番目の組に当たるか(当たらなければ None)。
    前の正規表現は text[:p] の終わりに、後ろの正規表現は text[p:] の頭に当たること(Q-33)"""
    a, b = text[:p], text[p:]
    for r, pats in enumerate(PREFERRED_AFTER):
        if any(bx.search(a) and ax.match(b) for bx, ax in pats):
            return r
    return None


def no_break_spans(text):
    """分けてはいけない範囲(重なる範囲はまとめる)。この範囲の内側の区切りは範囲の頭へ寄せる(Q-32)
    1. `words` のひらがなの語・語幹(「あそび」「おしたり」「かんがえ」): BudouX が辞書無しで分ける「あ/そびに」「いいな/おしたり」
    2. `no_line_start` の文字(小さい仮名・ー・ん)の前: 行の頭に来ない(「じ/ゅんび」)"""
    spans = []
    for rx in NO_BREAK_WORDS:
        spans += [(m.start(), m.end()) for m in rx.finditer(text) if m.end() - m.start() > 1]
    spans += [(i - 1, i + 1) for i in range(1, len(text)) if text[i] in NO_LINE_START]
    merged = []
    for a, b in sorted(spans):
        if merged and a < merged[-1][1]:
            merged[-1] = (merged[-1][0], max(merged[-1][1], b))
        else:
            merged.append((a, b))
    return merged


def shift_out_of_words(p, spans):
    """区切り p が分けてはいけない範囲の内側なら、範囲の頭へ寄せる(頭が文の先頭なら None = 区切りを捨てる)"""
    for a, b in spans:
        if a < p < b:
            return a if a > 0 else None
    return p


def phrase_bounds(text):
    """文節の境目(BudouX)を、ひらがなの規則で直したもの(Q-32)
    1. ひらがな 1 文字だけの文節: 助詞(`single_kana_attach_previous`)なら前の文節に付ける(「反響音で/も/うまく」→「反響音でも/うまく」)。
       それ以外(または文の頭)で次の文節がひらがなで始まるなら次に付ける(「あ/そびに」→「あそびに」、「は/い/堂川」→「はい/堂川」)
    2. 分けてはいけない範囲の内側の境目は範囲の頭へ寄せる(「こうえんであ/そんで」→「こうえんで/あそんで」)"""
    phs = BUDOUX.parse(text)
    bounds, pos = [], 0
    for ph in phs[:-1]:
        pos += len(ph)
        bounds.append(pos)
    drop = set()
    for k, ph in enumerate(phs):
        if len(ph) != 1 or not HIRA.match(ph):
            continue
        prev_ok = k > 0 and phs[k - 1][-1] not in "、。,，?？!！"
        if ph in SINGLE_ATTACH_PREV and prev_ok:
            drop.add(k - 1)                       # 前の文節との境目を消す
        elif k < len(phs) - 1 and HIRA.match(phs[k + 1][0]):
            drop.add(k)                           # 次の文節との境目を消す
    spans = no_break_spans(text)
    out = []
    for k, p in enumerate(bounds):
        if k in drop:
            continue
        p = shift_out_of_words(p, spans)
        if p is not None and p not in out:
            out.append(p)
    return sorted(out), spans


def ranked_breaks(text):
    """改行・分割してよい位置と、読点直後かどうかと、その位置の重み(小さいほど良い。`break_penalty`、Q-33)と、位置の種類
    (`preferred_break_after` の組の名前、または boundary / inner / any)
    候補: ①文節の境目(`phrase_bounds`) ②6 文字以上の文節の中の Q-28 の候補(`inner_breaks`) ③6 文字以上の文節の中で
    `preferred_break_after` に当たる位置(分けた両側が 2 文字以上。分けてはいけない範囲・数字などの内側は除く、Q-33)。
    重み: `preferred_break_after` に当たれば その順の値、当たらない文節の境目は boundary、②だけは inner"""
    spans = protected_spans(text)
    inside = lambda p: any(a < p < b for a, b in spans)
    bounds, nb_spans = phrase_bounds(text)
    kind = {}                                                       # 位置 -> "boundary" / "inner"
    starts = [0] + bounds
    ends = bounds + [len(text)]
    for k, (s, e) in enumerate(zip(starts, ends)):
        ph = text[s:e]
        cand = []
        if len(ph) >= LONG_PHRASE:
            cand += [(s + q, "inner") for q in inner_breaks(ph)]
            cand += [(p, "inner") for p in range(s + 2, e - 1)
                     if preferred_rank(text, p) is not None and shift_out_of_words(p, nb_spans) == p]
        if k < len(ends) - 1:
            cand.append((e, "boundary"))
        for p, kd in cand:
            p = shift_out_of_words(p, nb_spans)
            if p is None:
                continue
            if text[p - 1] == "と" and text[p:p + 2] in ("いう", "いっ", "言う", "言っ") and p > 1:
                p -= 1                                   # 「かどうかと/いう」→「かどうか/という」(引用の「という」を分けない)
            if not inside(p) and (p not in kind or kd == "boundary"):
                kind[p] = kd
    if not kind:  # 文節境界が無い長い語などは、保護範囲の外の任意の位置(分けてはいけない範囲の内側も避ける)
        kind = {p: "any" for p in range(1, len(text)) if not inside(p) and shift_out_of_words(p, nb_spans) == p}
        if not kind:
            kind = {p: "any" for p in range(1, len(text)) if not inside(p)}
    out = []
    for p in sorted(kind):
        r = preferred_rank(text, p) if kind[p] != "any" else None
        pen = PENALTY["preferred"][r] if r is not None else PENALTY[kind[p]]
        out.append((p, text[p - 1] in "、,，", pen, GROUP_NAMES[r] if r is not None else kind[p]))
    return out


def allowed_breaks(text):
    """改行・分割してよい位置(文字の間の位置)と、読点直後かどうか"""
    return [(p, c) for p, c, _, _ in ranked_breaks(text)]


def split_lines(text, fits):
    """1回の表示を最大2行に。1行に収まればそのまま。戻り値: 行のリスト(収まらなければ None)"""
    if fits(text):
        return [text]
    best = None
    for p, comma, pen, _ in ranked_breaks(text):
        a, b = text[:p], text[p:]
        if fits(a) and fits(b):
            # 読点の直後は4文字分の優遇。それ以外は位置の重み(Q-33: 助詞の後 > て・での後 > 言い終わり > その他)を文字数の差に足す
            score = (abs(len(a) - len(b)) + (-4 if comma else pen),)
            if best is None or score < best[0]:
                best = (score, [a, b])
    return best[1] if best else None


def unit_fits(text, fits):
    """表示単位 text が 2 行に収まるか。単位の終わりの「。」「、」は消してから表示するので、消した後の文字で確かめる(Q-34)。
    「？」「！」と、1 行目の終わりや行の途中に残る「、」は表示するので幅に数える"""
    return split_lines(text.rstrip(UNIT_STRIP), fits) is not None


def split_units(text, fits2):
    """文を、2行に収まる表示単位に分ける(動的計画法)。
    優先順位: 表示回数が少ない > 読点直後で分ける > 最も長い単位の長さ + 分けた位置の重みの和(Q-33)が小さい。
    `unit_like_comma` の組(句読点の無い言い終わり「〜ました/」)は読点の直後と同じに数える(Q-33)"""
    if fits2(text):
        return [text]
    n = len(text)
    br = {p: (c or g in UNIT_LIKE_COMMA, pen) for p, c, pen, g in ranked_breaks(text)}
    pts = sorted(br) + [n]
    best = {n: (0, 0, 0, 0, [])}                   # 位置 -> (表示回数, 読点以外で分けた回数, 最大長, 重みの和, 分割)
    for i in reversed([0] + sorted(br)):
        for j in pts:
            if j <= i or j not in best or not fits2(text[i:j]):
                continue
            c, nc, mx, pw, rest = best[j]
            comma, pen = br.get(j, (True, 0))
            cand = (c + 1, nc + (0 if j == n or comma else 1), max(mx, j - i), pw + (0 if j == n or comma else pen),
                    [text[i:j]] + rest)
            key = lambda x: (x[0], x[1], x[2] + x[3])
            if i not in best or key(cand) < key(best[i]):
                best[i] = cand
    return best[0][4] if 0 in best else [text]   # 収まらない場合はそのまま(overflow として記録される)


def build_events(words, remap_snap, vw, font_size, outline, margin_lr, min_dur=0.8, gap=0.02, hold=0.3, font_path=None,
                 max_line_chars=None):
    """words: dict(s,e,w, drop) のリスト(drop=True の語は表示しない)。
    max_line_chars: 1 行の文字数の上限(None なら画面の幅だけで決める)。
    戻り値: dict(s, e, lines, src_s, src_e, overflow) のリスト(出力の時刻)"""
    meas = Measurer(font_size, outline, font_path)
    maxw = vw - 2 * margin_lr
    fits = lambda t: meas.width(t) <= maxw and (max_line_chars is None or len(t.rstrip(UNIT_STRIP)) <= max_line_chars)
    # 2 行に収まるかは、実際に表示する文字で確かめる(Q-34。前は表示しない単位の終わりの「。」の幅まで数え、1 文字分早く分けていた)
    fits2 = lambda t: unit_fits(t, fits)
    # 1) 文に分ける(言い淀みとして削除した語は除く)
    # 1つの語の途中に文末記号がある場合(例「か?以上」)は、文字数の比で時刻を配分して2語に分ける
    toks = []
    for w in words:
        if w.get("drop"):
            continue
        t = re.sub(r"\s", "", w["w"])
        parts = [p for p in re.split(r"(?<=[。？！?!])", t) if p]
        if len(parts) > 1:
            n, acc = len(t), 0
            for p in parts:
                s = w["s"] + (w["e"] - w["s"]) * acc / n
                acc += len(p)
                toks.append(dict(w, w=p, s=s, e=w["s"] + (w["e"] - w["s"]) * acc / n))
        elif t:
            toks.append(dict(w, w=t))
    sents, cur = [], []
    for w in toks:
        t = w["w"]
        cur.append(dict(w, w=t))
        if t.endswith(SENT_END):
            sents.append(cur); cur = []
    if cur:
        sents.append(cur)
    events = []
    for sent in sents:
        text = "".join(w["w"] for w in sent)
        # 文字位置 -> 語 の対応(表示単位の開始・終了時刻を語の時刻から決める)
        owner = []
        for i, w in enumerate(sent):
            owner += [i] * len(w["w"])
        pos = 0
        for unit in split_units(text, fits2):
            i0, i1 = owner[pos], owner[pos + len(unit) - 1]
            pos += len(unit)
            shown = unit.rstrip(UNIT_STRIP)
            lines = split_lines(shown, fits) or [shown]
            events.append(dict(s=remap_snap(sent[i0]["s"]), e=remap_snap(sent[i1]["e"]), lines=lines,
                               src_s=sent[i0]["s"], src_e=sent[i1]["e"], sentence_end=pos == len(text),
                               overflow=not all(fits(l) for l in lines)))
    # 2) 短すぎる表示を、同じ文の隣とまとめる(2行に収まる場合)
    merged = []
    for ev in events:
        if merged and (ev["e"] - ev["s"] < min_dur or merged[-1]["e"] - merged[-1]["s"] < min_dur) \
                and not merged[-1]["sentence_end"]:
            txt = "".join(merged[-1]["lines"]) + "".join(ev["lines"])
            lines = split_lines(txt, fits)
            if lines:
                merged[-1].update(e=ev["e"], lines=lines, src_e=ev["src_e"], sentence_end=ev["sentence_end"])
                continue
        merged.append(ev)
    # 3) 時刻の調整: 重なりを無くし、短い表示は空き時間に延ばし、短い空白は次まで延ばす
    for k, ev in enumerate(merged):
        nxt = merged[k + 1]["s"] if k + 1 < len(merged) else None
        prv = merged[k - 1]["e"] if k > 0 else 0.0
        ev["e"] = max(ev["e"] + 0.15, ev["s"] + 0.3)              # 語の終わりから少し残す
        if nxt is not None:
            if nxt - ev["e"] < hold:
                ev["e"] = nxt - gap
            ev["e"] = min(ev["e"], nxt - gap)
        if ev["e"] - ev["s"] < min_dur:                          # まだ短い: 後ろ → 前の順で空きを使う
            room_after = (nxt - gap if nxt is not None else ev["s"] + min_dur) - ev["e"]
            ev["e"] += max(0.0, min(room_after, min_dur - (ev["e"] - ev["s"])))
            if ev["e"] - ev["s"] < min_dur:
                ev["s"] = max(prv + gap, ev["e"] - min_dur)
        ev["short"] = ev["e"] - ev["s"] < min_dur - 1e-6
    # 4) それでも短い表示は、隣の文と同じ表示に2行で並べる(各行が1行に収まり、合計2行以内のとき)
    out = []
    k = 0
    while k < len(merged):
        ev = merged[k]
        if ev["short"]:
            nxt = merged[k + 1] if k + 1 < len(merged) else None
            if nxt and len(ev["lines"]) + len(nxt["lines"]) <= 2:
                nxt = dict(nxt, s=ev["s"], lines=ev["lines"] + nxt["lines"], src_s=ev["src_s"])
                nxt["short"] = nxt["e"] - nxt["s"] < min_dur - 1e-6
                merged[k + 1] = nxt
                k += 1
                continue
            if out and len(out[-1]["lines"]) + len(ev["lines"]) <= 2:
                out[-1] = dict(out[-1], e=ev["e"], lines=out[-1]["lines"] + ev["lines"], src_e=ev["src_e"])
                out[-1]["short"] = out[-1]["e"] - out[-1]["s"] < min_dur - 1e-6
                k += 1
                continue
        out.append(ev)
        k += 1
    return out


_ASS_ESCAPE = str.maketrans({"\\": "＼", "{": "｛", "}": "｝", "\n": "", "\r": ""})


def ass_text(line):
    """字幕の文言を ASS に安全に書く。バックスラッシュと { } は ASS の命令になるため全角に置き換える(文字の消失・巨大化を防ぐ)"""
    return line.translate(_ASS_ESCAPE)


def _style_line(font_size, outline, margin_lr, margin_v, style):
    if style is None:                                                          # 既定(製品のパイプライン): 従来どおり
        return (f"Style: Default,IPAGothic,{font_size},&H00FFFFFF,&H000000FF,&H00000000,&H64000000,1,0,0,0,100,100,0,0,1,"
                f"{outline},1,2,{margin_lr},{margin_lr},{margin_v},1")
    st = STYLES[style] if isinstance(style, str) else style
    ol = max(2, round(font_size * st["outline_mult"]))
    return (f"Style: Default,{st['font_name']},{font_size},{st['primary']},&H000000FF,{st['outline_c']},{st['back']},{st['bold']},0,0,0,"
            f"100,100,0,0,{st['border_style']},{ol},{st['shadow']},2,{margin_lr},{margin_lr},{margin_v},1")


def to_ass(events, vw, vh, font_size, outline, margin_lr, margin_v, style=None):
    def ts(x):
        x = max(0.0, x)
        return f"{int(x // 3600)}:{int(x % 3600 // 60):02d}:{x % 60:05.2f}"
    head = ["[Script Info]", "ScriptType: v4.00+", f"PlayResX: {vw}", f"PlayResY: {vh}", "WrapStyle: 2", "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            _style_line(font_size, outline, margin_lr, margin_v, style),
            "", "[Events]", "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"]
    body = [f"Dialogue: 0,{ts(e['s'])},{ts(e['e'])},Default,,0,0,0,," + "\\N".join(ass_text(l) for l in e["lines"][:2])
            for e in events]
    return "\n".join(head + body) + "\n"

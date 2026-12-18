"""ハイライトの字幕の仕上げ(ROADMAP 2-4)

1. 言い淀み・メモ的な発言を字幕から外す
   - 句読点で区切られた「句」が言い淀みだけ(えー・えっと・あの・うーん など)なら、その句を出さない
   - 発話の先頭の「はい、」「じゃあ、」「よし、」のような合図だけの句は出さない(後ろに続く言葉は出す)
   - 発話全体が合図・相づちだけ(「はい。」「うん。」)や、撮影の確認(「撮れてる？」「テスト、テスト」)なら、その発話ごと出さない
   句読点の無い言い淀みは、2 文字以上のもの(えっと・うーん、間や伸ばしのある「あの」「その」)だけを言い淀みの検出(fillers)で外す。
   語の途中(「あの動画」「はいる」)は句読点で区切られていないので外さない。文字単位の文字起こし(ReazonSpeech)でも、
   語単位(Whisper)でも同じに働くよう、語の区切りではなく句読点で判断する
2. 1 行は 16 文字まで(LINE_CHARS)。画面の幅に入っても、1 回に長い文を出すと読み切れないため、
   話した時刻に合わせて短い表示に分ける
3. 読む速さ: 1 回の表示は 1 秒あたり 8 文字まで(MAX_CPS)。速すぎる表示は、
   ① 後ろの空き時間に延ばす ② 前に少し(声の 0.3 秒前まで)早める ③ 隣の表示に余裕があれば、その分を譲ってもらう
   の順で長くする。それでも足りないのは、話す速さそのものが 8 字/秒を超えるとき(間が無い)。そのときは言葉を削らずに
   そのまま出し、数だけ記録する(要約すると話した内容と変わるため)
"""
import re

from .. import fillers

MAX_CPS = 8.0          # 1 秒あたりの文字数の上限(読む速さ)
LINE_CHARS = 16        # 1 行の文字数の上限(2 行で 32 文字まで。長い文は、話した時刻に合わせて複数回の表示に分ける)
LEAD_SEC = 0.3         # 声より前に出してよい長さ
LAG_SEC = 0.3          # 隣の表示に譲ってもらうとき、その表示を声より遅らせてよい長さ
MIN_DUR = 0.8
GAP = 0.02
_PUNCT = "、。,，.!?！？…"
_INTERJ = {fillers.canon(x)[0] for x in ("はい", "じゃあ", "じゃ", "では", "よし", "さて", "おっけー", "オッケー", "ok", "うん", "ええ",
                                         "おお", "わあ", "へえ", "ほう", "ほら", "あれ", "おー", "わー")}
_MEMO = re.compile(r"^(?:これ|今)?(?:撮れて(?:る|ます|いる)|回って(?:る|ます)|録画(?:開始|中|して(?:る|ます))?|録れて(?:る|ます)|"
                   r"テスト|てすと|マイクテスト)(?:か|かな|よね|よな|ね|な)?$")


def _plain(text):
    return re.sub(f"[{re.escape(_PUNCT)}\\s]", "", text)


def chars(lines):
    """読む文字数(空白・行の区切りを除く)"""
    return len(re.sub(r"\s", "", "".join(lines)))


def phrases(words):
    """句読点で終わる語までを 1 つの句にする。戻り値: [(最初の語の番号, 最後の語の番号)]"""
    out, i0 = [], 0
    for i, w in enumerate(words):
        if w["w"].strip()[-1:] in _PUNCT or i == len(words) - 1:
            out.append((i0, i))
            i0 = i + 1
    return out


def _is_filler(text):
    key, long_ = fillers.canon(text)
    return bool(key) and fillers.classify(key, long_) is not None


def _is_interjection(text):
    key, _ = fillers.canon(text)
    return bool(key) and (key in _INTERJ or _is_filler(text))


def is_memo(text):
    """撮影の確認など、見る人に向けていない発言か(句読点・空白を除いた全体で判断)"""
    t = _plain(text)
    parts = [p for p in re.split(r"(?<=[、,，])", re.sub(r"[。.!?！？…\s]", "", text)) if _plain(p)]
    return bool(t) and (_MEMO.match(t) is not None or (len(parts) > 1 and all(_MEMO.match(_plain(p)) for p in parts)))


def clean_words(words):
    """発話(語のリスト)から、字幕に出さない語に drop=True を付けた新しいリストを返す。
    発話ごと出さないときは None。戻り値: (語のリスト or None, 理由)"""
    ws = [dict(w) for w in words]
    _, cands = fillers.detect(ws)                    # 句読点の無い言い淀み(「えっと十四時…」)。2 文字以上の言い淀みだけ使う
    for cd in cands:                                 # (文字単位の文字起こしでは「え」「ま」が語の一部のことが多いため)
        if len(cd["key"]) >= 2 and (cd["decision"] == "削除" or (cd["kind"] == "always" and cd["i0"] == 0)):   # 発話の頭の「えっと」も外す
            for w in ws[cd["i0"]:cd["i1"] + 1]:
                w["drop"] = True
    ph = phrases(ws)
    leading = True
    for i0, i1 in ph:
        text = "".join(w["w"] for w in ws[i0:i1 + 1])
        if _is_filler(text) or (leading and _is_interjection(text) and i1 < len(ws) - 1):
            for w in ws[i0:i1 + 1]:
                w["drop"] = True
            continue
        leading = False
    rest = "".join(w["w"] for w in ws if not w.get("drop"))
    if not _plain(rest):
        return None, "言い淀みだけ"
    if all(_is_interjection("".join(w["w"] for w in ws[i0:i1 + 1])) for i0, i1 in ph if any(not w.get("drop") for w in ws[i0:i1 + 1])):
        return None, "合図・相づちだけ"
    if is_memo(rest):
        return None, "撮影の確認(メモ的な発言)"
    return ws, None


def fit_reading_speed(evs, max_cps=MAX_CPS, lead=LEAD_SEC, lag=LAG_SEC, min_dur=MIN_DUR, gap=GAP):
    """evs: 時刻順で重ならない表示 dict(s, e, lines, seg=(区間の始まり, 終わり), voice_s, voice_e)。その場で s・e を直す。
    区間(出力の 1 カット)の外には延ばさない。戻り値: 直した後も速すぎる表示の数"""
    need = lambda ev: max(min_dur, chars(ev["lines"]) / max_cps)
    for _ in range(2):                                           # 譲った側が速くならないよう、2 回まわす
        for k, ev in enumerate(evs):
            short = need(ev) - (ev["e"] - ev["s"])
            if short <= 1e-6:
                continue
            a, b = ev["seg"]
            nxt = evs[k + 1] if k + 1 < len(evs) else None
            prv = evs[k - 1] if k > 0 else None
            same_n = nxt is not None and nxt["seg"] == ev["seg"]
            same_p = prv is not None and prv["seg"] == ev["seg"]
            # ① 後ろの空き時間
            lim = min(b, nxt["s"] - gap) if nxt is not None else b
            d = min(short, max(0.0, lim - ev["e"]))
            ev["e"] += d
            short -= d
            # ② 声の少し前から出す
            lim = max(a, prv["e"] + gap if prv is not None else a, ev.get("voice_s", ev["s"]) - lead)
            d = min(short, max(0.0, ev["s"] - lim))
            ev["s"] -= d
            short -= d
            # ③ 次の表示に譲ってもらう(次の表示を少し遅らせる)
            if short > 1e-6 and same_n:
                room = min(nxt.get("voice_s", nxt["s"]) + lag - nxt["s"], (nxt["e"] - nxt["s"]) - need(nxt))
                d = min(short, max(0.0, room))
                if d > 0 and ev["e"] >= nxt["s"] - gap - 1e-3:
                    nxt["s"] += d
                    ev["e"] += d
                    short -= d
            # ④ 前の表示に譲ってもらう(前の表示を声の終わりより少し早く消す)
            if short > 1e-6 and same_p and ev["s"] <= prv["e"] + gap + 1e-3:
                room = (prv["e"] - prv["s"]) - need(prv)
                d = min(short, max(0.0, room), max(0.0, ev["s"] - (ev.get("voice_s", ev["s"]) - lead)))
                if d > 0:
                    prv["e"] -= d
                    ev["s"] -= d
                    short -= d
    return sum(1 for ev in evs if chars(ev["lines"]) / max(1e-3, ev["e"] - ev["s"]) > max_cps + 0.05)

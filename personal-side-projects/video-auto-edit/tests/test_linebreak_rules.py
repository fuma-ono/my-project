"""Q-32: BudouX が辞書無しで分けるひらがなの語(「あ/そびに」「いいな/おしたり」)を、共有の規則ファイルで分けないようにする。
例文はすべて作った文(Owner の動画の文字起こしは使わない)。BudouX の版で文節の分け方が変わるため、
実際の BudouX を通すテストは「語の内側に区切りが無い」ことだけを見て、規則そのものは BudouX の代わり(_Fake)で確かめる"""
import json
import re
from pathlib import Path

import pytest

from vae import subtitles as S

RULES = Path(S.__file__).parent / "rules" / "linebreak_rules.json"


class _Fake:
    def __init__(self, chunks):
        self.chunks = chunks

    def parse(self, text):
        assert "".join(self.chunks) == text
        return list(self.chunks)


def _cut(text, chunks=None, monkeypatch=None):
    if chunks is not None:
        monkeypatch.setattr(S, "BUDOUX", _Fake(chunks))
    b = [p for p, _ in S.allowed_breaks(text)]
    return "/".join(text[a:c] for a, c in zip([0] + b, b + [len(text)]))


def _inside(text, word):
    i = text.index(word)
    return {p for p, _ in S.allowed_breaks(text)} & set(range(i + 1, i + len(word)))


def test_rule_file_is_plain_data_both_sides_can_read():
    """iOS(NSRegularExpression)でも同じ意味になるよう、正規表現は文字クラス・選択・固定長の否定の後読みだけ"""
    data = json.loads(RULES.read_text(encoding="utf-8"))
    assert set(data) >= {"version", "no_line_start", "single_kana_attach_previous", "words"}
    for w in data["words"]:
        re.compile(w)
        assert not re.search(r"\(\?P|\\[dwsbB]|[*+{]|\(\?[=!]", w), w   # 名前付き・\d 等・繰り返し・先読みは使わない
    assert S.NO_BREAK_WORDS and "ゅ" in S.NO_LINE_START


@pytest.mark.parametrize("chunks, want", [
    (["あしたは", "あ", "そびに", "いきます"], "あしたは/あそびに/いきます"),                        # 「あ/そびに」
    (["やったり", "いいな", "おしたり", "すこし"], "やったり/いいなおしたり/すこし"),                # 「いいな/おしたり」
    (["すこしかんが", "えてたり"], "すこし/かんがえてたり"),                                          # 「かんが/えてたり」→ 語の頭へ
    (["こうえんであ", "そんでいる"], "こうえんで/あそんでいる"),
    (["かさを", "もってで", "かけました"], "かさを/もって/でかけました"),
    (["ぼくの", "ほうにと", "びついてきました"], "ぼくの/ほうに/とびついてきました"),
    (["いま", "じ", "ゅんびちゅう"], "いま/じゅんびちゅう"),                                         # 小さい仮名は行の頭に来ない
    (["まってくださいいまじ", "ゅんびです"], "まってください/いま/じゅんびです"),                  # 「ください/」は Q-33 の言い終わりの候補
    (["は", "い", "山田です。"], "はい/山田です。"),                                                    # 1 文字の文節は次に付ける
    (["公園で", "も", "あそんだ"], "公園でも/あそんだ"),                                               # 1 文字の助詞は前に付ける
    (["でもさい", "ごは", "たのしかった"], "でも/さいごは/たのしかった"),
    (["ください", "ごはんを"], "ください/ごはんを"),                                                   # 「さいご」と読まない
    (["ここで", "かけっこを", "した"], "ここで/かけっこを/した"),                                     # 「でかけ」と読まない
    (["わたし", "たちは", "いく"], "わたし/たちは/いく"),
])
def test_hiragana_words_are_not_split(monkeypatch, chunks, want):
    assert _cut("".join(chunks), chunks, monkeypatch) == want


def test_shifted_break_that_would_start_the_sentence_is_dropped(monkeypatch):
    assert _cut("あそびにきてくれて", ["あ", "そびに", "きてくれて"], monkeypatch) == "あそびに/きてくれて"
    assert _cut("ちょっとまって", ["ちょ", "っとまって"], monkeypatch).startswith("ちょっと")   # 「ちょ/っと」にしない


def test_polite_endings_are_not_split_even_without_phrase_bounds(monkeypatch):
    """文節の境目が無い短い断片は任意の位置で分けるが、「でしょう」「でした」の中は避ける"""
    assert all(x not in _cut("どうでしょう", ["どうでしょう"], monkeypatch) for x in ("で/し", "し/ょ", "しょ/う"))
    assert "で/し" not in _cut("いちいでした", ["いちいでした"], monkeypatch)


@pytest.mark.parametrize("text, word", [
    ("あしたまでにしゅくだいをおわらせてからあそびにいきます", "あそび"),
    ("いろいろなことばをやったりいいなおしたりすこしかんがえてたりはなしたり", "いいなおしたり"),
    ("いろいろなことばをやったりいいなおしたりすこしかんがえてたりはなしたり", "かんがえ"),
    ("こどもたちがこうえんであそんでいるところをとりました", "あそん"),
    ("ちょっとまってくださいいまじゅんびしています", "じゅんび"),
    ("みんなでおしたりひっぱったりしてたのしくあそびました", "あそび"),
    ("でもさいごはちゃんとすべれるようになってうれしかったです", "さいご"),
    ("きのうはともだちとうみにいってたのしかったです", "たのし"),
])
def test_real_budoux_does_not_split_inside_words(text, word):
    """実際の BudouX(版に依らない形で): 語の内側に区切りが無い"""
    assert not _inside(text, word), _cut(text)


# ---- Q-33: 文節の境目が少ないとき(ひらがなだけの長い文)の改行の位置の好み ----

class _Chunks:
    """BudouX の代わり: 文全体の文節を固定し、その一部(表示単位)には同じ境目を切り出して返す。
    chunks が None なら句読点の後だけを境目にする(端末の文字の種類の切り替わりで、ひらがなだけの文に境目が無い場合)"""
    def __init__(self, full, chunks):
        self.full = full
        if chunks is None:
            chunks = [c for c in re.split(r"(?<=[、。])", full) if c]
        assert "".join(chunks) == full
        self.bounds, pos = [], 0
        for c in chunks[:-1]:
            pos += len(c)
            self.bounds.append(pos)

    def parse(self, text):
        i = self.full.index(text)
        b = [p - i for p in self.bounds if i < p < i + len(text)]
        return [text[x:y] for x, y in zip([0] + b, b + [len(text)])]


def _show(text, monkeypatch, chunks=None):
    """文節の境目を固定して、1 行 16 文字で表示単位(|)と行(/)に分けた結果"""
    monkeypatch.setattr(S, "BUDOUX", _Chunks(text, chunks))
    fits = lambda t: len(t.rstrip("、。")) <= 16
    fits2 = lambda t: S.split_lines(t, fits) is not None
    return " | ".join(" / ".join(S.split_lines(u, fits) or [u]) for u in S.split_units(text, fits2))


def test_preferred_break_rules_are_plain_data_both_sides_can_read():
    """preferred_break_after: 順に並んだ組。各組の patterns は before(text[:p] の終わりに当たる、$ で終わる)と
    after(text[p:] の頭に当たる、^ で始まる)。NSRegularExpression でも同じ意味になる書き方だけ(\\d 等・名前付き・後読み・繰り返しは使わない)"""
    data = json.loads(RULES.read_text(encoding="utf-8"))
    assert data["version"] == 2
    groups = data["preferred_break_after"]
    assert [g["name"] for g in groups] == ["particle", "te", "sentence_end"]
    for g in groups:
        for q in g["patterns"]:
            assert q["before"].endswith("$") and q["after"].startswith("^"), q
            for rx in (q["before"], q["after"]):
                re.compile(rx)
                assert not re.search(r"\(\?P|\\[dwsbB]|[*+{]|\(\?<", rx), rx
    pen = data["break_penalty"]
    assert len(pen["preferred"]) == len(groups) and pen["preferred"] == sorted(pen["preferred"])
    assert pen["preferred"][-1] <= pen["boundary"] < pen["inner"] < pen["any"]


@pytest.mark.parametrize("marked, rank", [
    ("いぬが|はしって", 0), ("こうえんで|あそんで", 0), ("うみに|いって", 0), ("きょうは|あめ", 0),
    ("ここには|ねこが", 0), ("つめたかったけど|みんなで", 0), ("あとに|アイスを", 0),
    ("はしってきて|ぼくの", 1), ("つめたくて|びっくり", 1), ("いいなおしたり|すこし", 1),
    ("おいしかったです|また", 2), ("ください|いま", 2),
    # 分けない: 助詞でない「は」・続く助詞・同じ語の続き
    ("いぬがは|しって", None), ("ここに|はねこ", None), ("あそんで|いる", None), ("おもって|ます", None),
    ("いって|から", None), ("おべんと|うを", None), ("いちに|ち", None), ("そとにで|て", None),
    ("おふろには|いって", None), ("へたです|が", None), ("はなしたり|する", None), ("おいしかった|ので", None),
])
def test_preferred_rank(marked, rank):
    p = marked.index("|")
    assert S.preferred_rank(marked.replace("|", ""), p) == rank


@pytest.mark.parametrize("text, want", [
    # Q-33 の前は、候補が無く任意の位置で分けていた(「うみ/にいって」「こうえん/であそんで」「あ/りがとう」「き/れい」)
    ("きのうはともだちとうみにいってたのしかったです", "きのうはともだちとうみに / いってたのしかったです"),
    ("こどもたちがこうえんであそんでいるところをとりました", "こどもたちがこうえんで / あそんでいるところをとりました"),
    ("いぬがはしってきてぼくのほうにとびついてきました", "いぬがはしってきて / ぼくのほうにとびついてきました"),
    ("しゃしんをとってみたらとてもきれいにうつっていました", "しゃしんをとってみたらとても / きれいにうつっていました"),
    ("おみせのひとがとてもやさしくておしえてくれました", "おみせのひとがとても / やさしくておしえてくれました"),
    ("あそびにきてくれてありがとうございました", "あそびに / きてくれてありがとうございました"),
    ("まいにちすこしずつれんしゅうしてやっとひけるようになりました", "まいにちすこしずつれんしゅうして / やっとひけるようになりました"),
    ("わたしはまだまだへたですがこれからもがんばります", "わたしはまだまだへたですが / これからもがんばります"),
    ("ゆきがふってきたのでいそいでかえることにしました", "ゆきがふってきたので / いそいでかえることにしました"),
    ("おばあちゃんのいえでみんなでおもちをつきました", "おばあちゃんのいえで / みんなでおもちをつきました"),
    ("いっしょにあそんでくれてほんとうにありがとう", "いっしょにあそんでくれて / ほんとうにありがとう"),
    ("ちょっとまってくださいいまじゅんびしています", "ちょっとまってください / いまじゅんびしています"),
    # 規則を直すきっかけになった誤り(「よんでも/らう」「おふろには/いって」「そとにで/て」「いちに/ち」「おべんと/う」「うたいなが/ら」)
    ("ねるまえにえほんをよんでもらうのがだいすきです", "ねるまえにえほんを / よんでもらうのがだいすきです"),
    ("いまからおふろにはいってそれからねます", "いまからおふろにはいって / それからねます"),
    ("あめがやんだのでそとにでてみずたまりであそびました", "あめがやんだのでそとにでて / みずたまりであそびました"),
    ("きょうもいちにちおつかれさまでした", "きょうも / いちにちおつかれさまでした"),
    ("おひるはおかあさんがつくったおべんとうをこうえんでたべました", "おひるはおかあさんが | つくったおべんとうを / こうえんでたべました"),
    ("くるまのなかでうたをうたいながらやまのほうまでいきました", "くるまのなかでうたを | うたいながらやまの / ほうまでいきました"),
])
def test_long_hiragana_sentence_breaks_at_preferred_positions(monkeypatch, text, want):
    assert _show(text, monkeypatch) == want


@pytest.mark.parametrize("chunks, want", [
    # BudouX の境目があっても、助詞の後の候補を選ぶ(「のれ/る」「せんたく/もの」「おそくま/で」にしない)
    (["むすめが", "はじめて", "じてんしゃに", "のれ", "るように", "なりました"], "むすめがはじめてじてんしゃに / のれるようになりました"),
    (["てんきが", "よかったので", "せんたく", "ものを", "そとに", "ほしました"], "てんきがよかったので / せんたくものをそとにほしました"),
    (["あしたは", "あさがは", "やいので", "きょうは", "はやく", "ねます"], "あしたはあさがはやいので / きょうははやくねます"),
])
def test_preferred_positions_beat_odd_phrase_bounds(monkeypatch, chunks, want):
    assert _show("".join(chunks), monkeypatch, chunks) == want


def test_short_or_punctuated_text_keeps_old_behaviour(monkeypatch):
    """読点の直後は従来どおり優先し、1 行に収まる文は分けない"""
    assert _show("あしたはやすみなので、こうえんであそびます", monkeypatch) == "あしたはやすみなので、 / こうえんであそびます"
    assert _show("こうえんであそんだ", monkeypatch) == "こうえんであそんだ"


@pytest.mark.parametrize("text, bad", [
    ("むすめがはじめてじてんしゃにのれるようになりました", "のれ/る"),
    ("きのうのよるはともだちとおそくまではなしこんでしまいました", "おそくま/で"),
    ("あしたはあさがはやいのできょうははやくねます", "あさがは/やい"),
])
def test_real_budoux_lines_avoid_odd_breaks(text, bad):
    """実際の BudouX(版に依らない形で): 出る行の境目に、変な区切りが無い"""
    fits = lambda t: len(t.rstrip("、。")) <= 16
    fits2 = lambda t: S.split_lines(t, fits) is not None
    lines = [l for u in S.split_units(text, fits2) for l in (S.split_lines(u, fits) or [u])]
    joined = "/".join(lines)
    assert bad not in joined, joined

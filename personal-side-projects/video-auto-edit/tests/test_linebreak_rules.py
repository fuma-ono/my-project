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
    (["まってくださいいまじ", "ゅんびです"], "まってくださいいま/じゅんびです"),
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

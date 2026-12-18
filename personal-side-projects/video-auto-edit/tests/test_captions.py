"""ハイライトの字幕の仕上げ(ROADMAP 2-4、Q-25): 言い淀み・メモ的な発言を外す、1 行の長さ、読む速さ 8 字/秒"""
from vae import subtitles
from vae.highlight import captions as C


def _w(*parts, t0=0.0, d=0.1):
    out, t = [], t0
    for p in parts:
        out.append({"s": t, "e": t + d, "w": p, "p": 0.9})
        t += d
    return out


def _text(ws):
    return None if ws is None else "".join(w["w"] for w in ws if not w.get("drop"))


def test_filler_only_utterances_are_skipped():
    assert C.clean_words(_w("え", "っ", "と、")) == (None, "言い淀みだけ")
    assert C.clean_words(_w("うん、", "うん。"))[0] is None
    assert C.clean_words(_w("は", "い。"))[0] is None                          # 合図・相づちだけ


def test_memo_like_utterances_are_skipped():
    assert C.clean_words(_w("撮", "れ", "て", "る", "？"))[1] == "撮影の確認(メモ的な発言)"
    assert C.clean_words(_w("テ", "ス", "ト、", "テ", "ス", "ト"))[0] is None
    assert _text(C.clean_words(_w("テ", "ス", "ト", "の", "結", "果", "で", "す"))[0]) == "テストの結果です"   # 内容のある文は残す


def test_fillers_and_leading_cue_are_removed_but_content_words_stay():
    assert _text(C.clean_words(_w("あ", "の、", "今", "日"))[0]) == "今日"
    assert _text(C.clean_words(_w("あ", "の", "動", "画"))[0]) == "あの動画"        # 句読点の無い「あの」は指示語として残す
    assert _text(C.clean_words(_w("は", "い、", "二", "千", "年、"))[0]) == "二千年、"   # 頭の「はい、」は出さない
    assert _text(C.clean_words(_w("は", "い", "堂", "川", "で", "す。"))[0]) == "堂川です。"     # 区切りが無くても、漢字が続けば合図(Q-30)
    assert _text(C.clean_words(_w("う", "ー", "ん、", "そ", "う", "だ", "ね。"))[0]) == "そうだね。"
    assert _text(C.clean_words(_w("う", "ま", "く", "い", "っ", "た"))[0]) == "うまくいった"      # 1 文字の「う」「ま」は語の一部


def test_leading_eto_without_punctuation_is_removed():
    """実動画 IMG_4216: ReazonSpeech の「えっと十四時二十八分です」(1 文字ずつ、句読点なし、「と」を 0.44 秒伸ばす)"""
    ws = [{"s": 12.596, "e": 12.696, "w": "え", "p": 1.0}, {"s": 12.696, "e": 12.776, "w": "っ", "p": 1.0},
          {"s": 12.776, "e": 13.216, "w": "と", "p": 1.0}] + _w("十", "四", "時", "で", "す", t0=13.216, d=0.2)
    assert _text(C.clean_words(ws)[0]) == "十四時です"


def _ev(s, e, text, seg=(0.0, 20.0), voice=None):
    return {"s": s, "e": e, "lines": [text], "seg": seg, "voice_s": s if voice is None else voice}


def test_fast_subtitle_is_extended_into_free_time():
    evs = [_ev(1.0, 2.0, "あ" * 12), _ev(5.0, 6.0, "い" * 4)]           # 12 字を 1 秒 → 1.5 秒必要
    assert C.fit_reading_speed(evs) == 0
    assert abs(evs[0]["e"] - 2.5) < 1e-6 and evs[0]["s"] == 1.0               # 後ろの空きに延ばす(前は動かさない)


def test_fast_subtitle_does_not_cross_the_cut():
    evs = [_ev(1.0, 2.0, "あ" * 12, seg=(0.0, 2.1))]                          # カット(2.1 秒)の後には出さない
    C.fit_reading_speed(evs)
    assert evs[0]["e"] <= 2.1 + 1e-6 and abs(evs[0]["s"] - 0.7) < 1e-6       # 足りない分は声の 0.3 秒前から
    assert C.fit_reading_speed([_ev(1.0, 2.0, "あ" * 20, seg=(1.0, 2.0))]) == 1   # 間が無ければ速いまま(言葉は削らない)


def test_fast_subtitle_borrows_from_a_slow_neighbour():
    evs = [_ev(0.5, 2.48, "あ" * 20, seg=(0.0, 6.0)), _ev(2.5, 6.0, "い" * 8, seg=(0.0, 6.0))]   # 前は 10 字/秒、後ろは 2 字/秒
    assert C.fit_reading_speed(evs) == 0
    assert abs(evs[0]["e"] - evs[0]["s"] - 2.5) < 1e-3 and abs(evs[0]["s"] - 0.2) < 1e-6   # 声の 0.3 秒前から + 後ろから譲ってもらう
    assert 0 < evs[1]["s"] - 2.5 <= C.LAG_SEC + 1e-6 and evs[1]["e"] == 6.0   # 後ろの表示の遅れは 0.3 秒まで
    assert evs[0]["e"] < evs[1]["s"]                                          # 重ならない


def test_long_sentence_is_split_into_short_displays():
    """句読点の無い速い話し方(SYN-2): 1 回に 45 字(2 行)を出していた。1 行 16 字までにして、話した時刻に合わせて分ける"""
    text = "はいきょうは友達と一緒に駅前の新しいカフェにいってきましたてん内はとても明るくて"
    ws = [{"s": i * 0.11, "e": (i + 1) * 0.11, "w": ch} for i, ch in enumerate(text)]
    ev = subtitles.build_events(ws, lambda x: x, 1920, 54, 4, 115, max_line_chars=C.LINE_CHARS)
    assert len(ev) >= 2 and all(len(l) <= C.LINE_CHARS for e in ev for l in e["lines"])
    assert "".join("".join(e["lines"]) for e in ev) == text
    old = subtitles.build_events(ws, lambda x: x, 1920, 54, 4, 115)
    assert max(len(l) for e in old for l in e["lines"]) > C.LINE_CHARS        # 幅だけで決めると 1 行が長い


def _conv(t):
    return "".join(w["w"] for w in C.arabic_numerals([{"s": i, "e": i + 1, "w": c} for i, c in enumerate(t)]))


def test_dates_and_times_become_arabic_numerals():
    """実動画 IMG_4217 の文字起こし(ReazonSpeech は数を漢数字で書く)"""
    assert _conv("二千二十六年十一月一日日曜日の十四時半ごろです。") == "2026年11月1日日曜日の14時半ごろです。"
    assert _conv("十四時十分に二十四時間") == "14時10分に24時間"
    assert _conv("一万円と三千五百円、二〇二六年") == "1万円と3500円、2026年"


def test_words_that_only_look_like_numbers_stay():
    for t in ("一緒に", "一人で", "十分です", "万一の時", "七五三の日", "一日中", "五人で", "一時的に", "一時停止", "三日月",
              "五分五分", "二分する", "一月に"):
        assert _conv(t) == t


def test_numeral_across_word_tokens_keeps_timing():
    ws = C.arabic_numerals([{"s": 0.0, "e": 0.5, "w": "十"}, {"s": 0.5, "e": 1.0, "w": "四"}, {"s": 1.0, "e": 1.4, "w": "時半"}])
    assert [w["w"] for w in ws] == ["14", "", "時半"] and ws[0]["s"] == 0.0 and ws[0]["e"] == 1.0


def test_line_break_does_not_split_toiu():
    """REAL-4: 「反響音でもうまく編集ができるかどうかと/いうものを試しております」の改行(BudouX の区切りが「と」と「いう」の間)"""
    pos = [p for p, _ in subtitles.allowed_breaks("編集ができるかどうかというものを試しております")]
    t = "編集ができるかどうかというものを試しております"
    assert t.index("という") in pos and t.index("という") + 1 not in pos


def _pieces(t):
    ps, last = [], 0
    for p, _ in subtitles.allowed_breaks(t):
        ps.append(t[last:p]); last = p
    return ps + [t[last:]]


def test_inner_breaks_in_long_hiragana_phrases():
    """Q-28: ひらがなの多い文字起こしで BudouX が区切らない長い文節の中にも、区切りの候補を足す。
    BudouX の版で文節の分け方が少し変わる(CI では「また/きたいと」)ため、区切りの位置があるかだけを見る"""
    def has_break_after(t, *heads):
        pos = {p for p, _ in subtitles.allowed_breaks(t)}
        return all(t.index(h) + len(h) in pos for h in heads)
    assert has_break_after("ほんとにおいしくてまたきたいと思いました", "おいしくて")                 # 「〜て」の後
    assert has_break_after("駅前の新しいカフェにいってきましたてん内はとても明るくてまどからの景色もすばらしかったですケーキも",
                           "いってきました", "すばらしかったです", "明るくて")                    # 言い終わり・「〜て」の後
    assert has_break_after("えっとこれからみんなでごはんをたべにいこうとおもってます", "ごはんを", "いこうと")
    assert subtitles.inner_breaks("おいしくてまたきたいと") == [5]
    assert subtitles.inner_breaks("いこうとおもってます") == [4]                                # 「おもって/ます」は分けない
    # 補助の言葉は分けない(〜ている・〜てた・〜てて・〜でした・〜ですね)
    for t in ("おもっていました", "まってていいですか", "たのしかったですねまた", "そこでしたけど"):
        cut = "/".join(t[a:b] for a, b in zip([0] + subtitles.inner_breaks(t), subtitles.inner_breaks(t) + [len(t)]))
        assert all(x not in cut for x in ("て/い", "て/て", "で/し", "す/ね", "た/け")), cut


def test_bare_leading_hai_is_removed_only_before_a_new_phrase():
    """Q-30: ReazonSpeech は頭の「はい」に読点を付けないことが多い(SYN-2「はいきょうは」、IMG_4217「はい堂川さんです」)"""
    assert _text(C.clean_words(_w(*"はいきょうは友達と")) [0]) == "きょうは友達と"
    assert _text(C.clean_words(_w(*"はい今日は")) [0]) == "今日は"
    assert _text(C.clean_words(_w(*"はいってきました")) [0]) == "はいってきました"       # 動詞の「はいる」は残す
    assert _text(C.clean_words(_w(*"はいたつです")) [0]) == "はいたつです"
    assert _text(C.clean_words(_w("はい今日", "は")) [0]) == "はい今日は"                # 語の境目が合わなければ外さない
    assert _text(C.clean_words(_w(*"じゃあこれで")) [0]) == "これで"
    assert _text(C.clean_words(_w(*"はい。")) [0]) is None


# ───────── Q-31: 独立 QA の指摘(ad1e9be)の回帰テスト

def test_leading_eto_that_starts_a_real_word_stays():
    """E1: 発話の頭の「えと」を、言い淀みの検出が残すと判断しても外していた(「えとうさんが来た」→「うさんが来た」)"""
    for t in ("えとうさんが来た", "エトセトラだね", "エトワール", "えとは何"):
        assert _text(C.clean_words(_w(*t))[0]) == t
    assert _text(C.clean_words(_w(*"それはえとうさんが"))[0]) == "それはえとうさんが"     # 語の途中の「えと」+「う」も残す


def test_leading_eto_filler_is_still_removed():
    assert _text(C.clean_words(_w(*"えと、今日は"))[0]) == "今日は"                       # 句読点
    assert _text(C.clean_words(_w(*"えっと今日は"))[0]) == "今日は"                       # 「えっと」「ええと」「えーと」の書き方
    assert _text(C.clean_words(_w(*"ええとそうだね"))[0]) == "そうだね"
    assert _text(C.clean_words(_w(*"えーとそうだね"))[0]) == "そうだね"
    assert _text(C.clean_words(_w(*"えと今日は"))[0]) == "今日は"                         # すぐ後ろが漢字
    ws = _w("え", "と") + _w(*"そうだね", t0=0.35)                                          # 後ろに 0.15 秒の間
    assert _text(C.clean_words(ws)[0]) == "そうだね"
    ws = [{"s": 0.0, "e": 0.1, "w": "え"}, {"s": 0.1, "e": 0.5, "w": "と"}] + _w(*"そうだね", t0=0.5)   # 「と」を伸ばす
    assert _text(C.clean_words(ws)[0]) == "そうだね"


def test_every_numeral_in_one_word_token_is_converted():
    """E2: 1 つの語に数が複数あると、最後の数しか直らなかった(Whisper は語単位)"""
    ws = C.arabic_numerals([{"s": 0.0, "e": 2.0, "w": "二千二十六年十一月一日"}])
    assert [w["w"] for w in ws] == ["2026年11月1日"]
    ws = C.arabic_numerals([{"s": 0.0, "e": 1.0, "w": "十四時"}, {"s": 1.0, "e": 2.0, "w": "十分から十五時三十分"}])
    assert "".join(w["w"] for w in ws) == "14時10分から15時30分"


def test_idioms_and_fractions_are_not_numbers():
    """E3: 「十二分に(じゅうにぶん)」「十八番(おはこ)」「二十分の一」を変えていた"""
    assert _conv("十二分に楽しんだ") == "十二分に楽しんだ"
    assert _conv("私の十八番です") == "私の十八番です"
    assert _conv("二十分の一") == "二十分の一" and _conv("三分の二") == "三分の二"
    assert _conv("二十分の休憩") == "20分の休憩"                                           # 分数でなければ時間
    assert _conv("十時十二分に集合") == "10時12分に集合"                                   # 時刻の続きなら数
    assert _conv("十八番線のホーム") == "18番線のホーム"


def test_dates_and_times_use_one_style():
    """E4: 1 文字の数だけ漢字のまま残り、同じ文の中で書き方が混ざっていた(「三月三日」は漢字、「十二月二十五日」は数字)"""
    assert _conv("三月三日と十二月二十五日") == "3月3日と12月25日"
    assert _conv("三月十五日") == "3月15日"
    assert _conv("九時から十時まで") == "9時から10時まで"
    assert _conv("十一時から十二時まで") == "11時から12時まで"
    assert _conv("一月一日の午後一時半") == "1月1日の午後1時半"
    assert _conv("一時間から二時間") == "1時間から2時間"                                   # 「〜時間」は 1 でも揃える
    assert _conv("三分後に十分くらい") == "3分後に10分くらい"                             # 時間の長さを表す言葉が続く「分」
    assert _conv("十分です") == "十分です" and _conv("一時的に") == "一時的に"


def test_leading_words_with_meaning_stay():
    """E5: 頭の合図を外す規則で意味が変わっていた(「はい、チーズ！」→「チーズ！」、「あれ、取って。」→「取って。」)"""
    assert _text(C.clean_words(_w("は", "い、", "チ", "ー", "ズ", "！"))[0]) == "はい、チーズ！"
    assert _text(C.clean_words(_w("あ", "れ、", "取", "っ", "て。"))[0]) == "あれ、取って。"
    assert _text(C.clean_words(_w("は", "い、", "今", "日", "は"))[0]) == "今日は"            # ほかの「はい、」は今まで通り外す

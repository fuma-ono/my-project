"""Q-37(2026-12-26): 横の動画の字幕を短辺の 5%(1920×1080 で 54 画素)から 6.5%(70 画素、最小 46)に上げる。
スマホを縦に持ったまま写真のアプリで見ると、横の動画は上下に黒帯が付いて小さく映り、5% は約 12pt で読みにくかった。
1 行 16 文字・2 行まで・下端 8%・左右の余白 6% は同じ。値と文は iOS の LandscapeSubtitleTests と同じ"""
from vae import subtitles as S
from vae.highlight import captions
from vae.highlight import render as R


def _chars(t, step=0.12):
    return [dict(s=i * step, e=(i + 1) * step, w=ch, p=1.0) for i, ch in enumerate(t)]


def test_q37_landscape_size():
    assert R.SUB_FONT_RATIO == 0.065 and R.SUB_FONT_MIN == 46
    assert R.subtitle_font_size(1920, 1080) == 70
    assert R.subtitle_font_size(3840, 2160) == 140
    assert R.subtitle_font_size(1280, 720) == 46
    assert R.subtitle_font_size(640, 360) == 46                     # 小さい出力は最小 46
    assert R.subtitle_font_size(1080, 1080) == 70                   # 正方形は横と同じ
    assert R.subtitle_font_size(1080, 1920) == 75                   # 縦は 7% のまま
    assert R.subtitle_bottom(1920, 1080) == 0.08                    # 下端は同じ


def test_q37_on_a_phone_held_upright_the_text_is_about_16pt():
    """6.9 型(幅 440pt)を縦に持って横の動画を幅いっぱいに見ると、字は約 16pt(前は約 12pt)"""
    shown_h = 440 * 9 / 16
    assert 15.5 <= R.subtitle_font_size(1920, 1080) / 1080 * shown_h <= 17.0
    assert R.subtitle_font_size(1920, 1080) / 1080 > 1 / 16          # 放送の字幕(高さの約 1/15)に近い
    assert R.subtitle_font_size(1920, 1080) < R.subtitle_font_size(1080, 1920)   # 縦の方が大きいまま


def test_q37_sixteen_chars_still_fit_and_two_lines_max():
    """70 画素でも 16 文字の行は幅に収まる(1 行の長さは文字数の上限で決まり、幅では分けない)。1 回の表示は 2 行まで、文字は欠けない"""
    w, h = 1920, 1080
    fs, ml = R.subtitle_font_size(w, h), int(w * R.SUB_MARGIN_LR)
    fp = S.STYLES["clean"]["font_path"]
    meas = S.Measurer(fs, 4, fp)
    maxw = w - 2 * ml
    assert meas.width("あ" * 16) <= maxw
    assert meas.width("ここのケーキがすごくおいしいので") <= maxw
    texts = ["ここのケーキがすごくおいしいので、また来たいです", "きょうはともだちとこうえんにいってみんなであそびました",
             "このあと駅のほうも歩いてみようか", "12月23日の14時10分に集合ね",
             "今日は朝から天気が良かったので海まで足をのばしてみました"]
    for t in texts:
        for font_path in (None, fp):
            m = S.Measurer(fs, 4, font_path)
            evs = S.build_events(_chars(t), lambda x: x, w, fs, 4, ml, font_path=font_path, max_line_chars=captions.LINE_CHARS)
            assert evs, t
            shown = "".join("".join(e["lines"]) for e in evs)
            assert [c for c in shown if c not in "、。"] == [c for c in t if c not in "、。"], (t, [e["lines"] for e in evs])
            for e in evs:
                assert len(e["lines"]) <= 2, (t, e["lines"])
                for line in e["lines"]:
                    assert len(line.rstrip(S.UNIT_STRIP)) <= captions.LINE_CHARS and m.width(line) <= maxw, (t, line)


def test_q37_line_breaks_are_the_same_as_before_on_landscape():
    """横は文字数の上限で行が決まるので、字を大きくしても行の分け方は 54 画素のときと同じ"""
    w, ml = 1920, int(1920 * R.SUB_MARGIN_LR)
    fp = S.STYLES["clean"]["font_path"]
    for t in ["ここのケーキがすごくおいしいので、また来たいです", "きょうはともだちとこうえんにいってみんなであそびました",
              "今日は朝から天気が良かったので海まで足をのばしてみました"]:
        old = S.build_events(_chars(t), lambda x: x, w, 54, 4, ml, font_path=fp, max_line_chars=captions.LINE_CHARS)
        new = S.build_events(_chars(t), lambda x: x, w, 70, 4, ml, font_path=fp, max_line_chars=captions.LINE_CHARS)
        assert [e["lines"] for e in old] == [e["lines"] for e in new], t


def test_q37_ass_uses_the_new_size():
    ass = S.to_ass([dict(s=0, e=1, lines=["字幕"])], 1920, 1080, R.subtitle_font_size(1920, 1080), 4,
                   int(1920 * R.SUB_MARGIN_LR), int(1080 * R.subtitle_bottom(1920, 1080)), style="clean")
    style = [l for l in ass.splitlines() if l.startswith("Style:")][0].split(",")
    assert style[2] == "70" and style[-2] == str(int(1080 * 0.08))

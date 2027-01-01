"""ReazonSpeech の文字起こし(認識器は差し替え): 時刻の換算、文への振り分け、発話ごとの認識"""
import types

import numpy as np

from vae import transcribe as T


class FakeRec:
    """発話ごとに、決まった文字と時刻(足した無音を含む塊の先頭からの秒)を返す"""

    def __init__(self, outputs):
        self.outputs, self.calls = list(outputs), []

    def create_stream(self):
        rec = self

        class S:
            def accept_waveform(self, sr, x):
                rec.calls.append(len(x) / sr)

        return S()

    def decode_stream(self, st):
        toks, ts = self.outputs.pop(0)
        st.result = types.SimpleNamespace(tokens=list(toks), timestamps=list(ts))


def _tr(outputs):
    tr = object.__new__(T.ReazonTranscriber)
    tr.rec = FakeRec(outputs)
    return tr


def test_each_utterance_is_recognised_alone_with_silence_padding(monkeypatch):
    monkeypatch.setattr(T, "_speech_chunks", lambda a: [(1.0, 2.0, [(1.0, 2.0)]), (3.0, 4.5, [(3.0, 4.5)])])
    tr = _tr([("こんにちは", [0.5, 0.6, 0.7, 0.8, 0.9]), ("また", [0.5, 0.8])])
    r = tr(np.zeros(16000 * 5, np.float32))
    assert [round(x, 2) for x in tr.rec.calls] == [2.0, 2.5]          # 発話 + 前後 0.5 秒の無音
    assert [s["text"] for s in r.segments] == ["こんにちは、", "また。"]
    assert [round(w["s"], 2) for w in r.words] == [1.0, 1.1, 1.2, 1.3, 1.4, 3.0, 3.3]   # 足した無音の分を引いた、元の音声の時刻
    assert all(w["e"] > w["s"] for w in r.words) and r.language == "ja"


def test_last_character_stays_inside_its_sentence(monkeypatch):
    """文の最後の文字の時刻が発話の終わりを越えても、文の内側に入れる(以前は長さ 0 になり、字幕から『た』が落ちた)"""
    from vae.highlight import render as hr
    monkeypatch.setattr(T, "_speech_chunks", lambda a: [(1.0, 3.0, [(1.0, 3.0)])])
    r = _tr([("ました", [0.5, 1.5, 3.9])])(np.zeros(16000 * 4, np.float32))     # 『た』は元の時刻 3.4(発話の終わり 3.0 の後)
    clip = {"words": r.words, "tsegments": r.segments}
    groups, dropped = hr.confident_words(clip, 0.0, 3.0)
    assert ["".join(w["w"] for w in g) for g in groups] == ["ました。"] and dropped == 0


def test_characters_in_the_gap_go_to_the_nearer_utterance(monkeypatch):
    """1 つの塊に 2 つの文があるとき(長い発話を切った場合など)、すき間に落ちた文字も、近い方の文に入る"""
    monkeypatch.setattr(T, "_speech_chunks", lambda a: [(0.0, 6.0, [(0.0, 2.0), (3.0, 6.0)])])
    tr = _tr([("あいうえ", [0.6, 2.3, 3.3, 3.6])])                    # 元の時刻 0.1 / 1.8 / 2.8 / 3.1(境目は 2.5)
    r = tr(np.zeros(16000 * 6, np.float32))
    assert [s["text"] for s in r.segments] == ["あい、", "うえ、"]


def test_make_transcriber_picks_the_backend(monkeypatch):
    monkeypatch.setattr(T.ReazonTranscriber, "__init__", lambda self: None)
    assert isinstance(T.make_transcriber("reazon"), T.ReazonTranscriber)
    assert isinstance(T.make_transcriber("medium"), T.WhisperTranscriber)


def test_pipeline_uses_the_chosen_transcriber(monkeypatch):
    """R-05: アプリの書き出し(pipeline)でも --model reazon で ReazonSpeech を使う"""
    import inspect
    from vae import pipeline
    src = inspect.getsource(pipeline)
    assert "make_transcriber(s.model" in src and "WhisperTranscriber(" not in src


def test_sentence_marks_are_added_so_subtitles_do_not_run_sentences_together(monkeypatch):
    """Q-10: 「公園に出かけました桜の花が咲いていて」と、文がつながった字幕になった"""
    assert T.sentence_mark("公園に出かけました") == "。" and T.sentence_mark("咲いていて") == "、"
    assert T.sentence_mark("きれいですね") == "。" and T.sentence_mark("行きますか") == "。" and T.sentence_mark("はい。") == ""
    monkeypatch.setattr(T, "_speech_chunks", lambda a: [(0.0, 6.0, [(0.0, 2.0), (3.0, 6.0)])])
    r = _tr([("でましたさいて", [0.6, 1.0, 1.4, 1.8, 3.6, 4.0, 4.4])])(np.zeros(16000 * 6, np.float32))
    assert [s["text"] for s in r.segments] == ["でました。", "さいて、"]
    assert "".join(w["w"] for w in r.words) == "でました。さいて、" and len(r.words) == 7

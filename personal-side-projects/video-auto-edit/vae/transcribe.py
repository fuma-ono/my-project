"""文字起こし(faster-whisper、CPU、int8)。テストでは Transcriber を差し替える"""
from dataclasses import dataclass

_MODELS = {}


@dataclass
class Transcript:
    words: list          # dict(s, e, w, p)
    segments: list       # dict(s, e, text)
    language: str


class WhisperTranscriber:
    def __init__(self, model="medium", compute_type="int8", beam_size=5, deterministic=False):
        self.model_name, self.compute_type, self.beam_size = model, compute_type, beam_size
        self.deterministic = deterministic
        # deterministic: 毎回同じ結果にする(ランダムな再試行を切り、直前の文に引きずられず、無音を飛ばす)。ハイライト用

    def _model(self):
        key = (self.model_name, self.compute_type)
        if key not in _MODELS:                     # 1プロセスで使い回す(読み込みは初回のみ)
            from faster_whisper import WhisperModel
            _MODELS[key] = WhisperModel(self.model_name, device="cpu", compute_type=self.compute_type)
        return _MODELS[key]

    def __call__(self, audio16k) -> Transcript:
        extra = dict(temperature=0.0, condition_on_previous_text=False, vad_filter=True,
                     vad_parameters=dict(min_silence_duration_ms=500)) if self.deterministic else {}
        segs, info = self._model().transcribe(audio16k, language="ja", word_timestamps=True, beam_size=self.beam_size, **extra)
        segs = list(segs)
        words = [dict(s=float(w.start), e=float(w.end), w=w.word, p=round(float(w.probability), 3))
                 for s in segs for w in (s.words or [])]
        return Transcript(words=words, segments=[dict(s=float(s.start), e=float(s.end), text=s.text) for s in segs],
                          language=info.language)


REAZON_DIR = "~/.cache/vae/models/asr-reazonspeech-k2-v2"
REAZON_SOURCE = ("ReazonSpeech k2 v2(日本語、Apache-2.0)。k2-fsa(Next-gen Kaldi)が GitHub のリリースで配布する ONNX: "
                 "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-zipformer-ja-reazonspeech-2024-08-01.tar.bz2")


def _speech_chunks(audio16k, max_sec=25.0, min_silence=0.4):
    """会話の区間(VAD)ごとの塊。戻り値: [(開始秒, 終了秒, [文の区間])]。
    発話をつないで長い塊にすると、このモデルは後半を落とす(合成音声 15 秒で 3 文目が丸ごと消えた)ので、発話ごとに認識する"""
    from faster_whisper.vad import VadOptions, get_speech_timestamps
    ts = get_speech_timestamps(audio16k, VadOptions(threshold=0.5, min_silence_duration_ms=int(min_silence * 1000), speech_pad_ms=300))
    chunks = []
    for t in ts:
        a, b = t["start"] / 16000, t["end"] / 16000
        while b - a > max_sec:                       # 1 つの発話が長すぎる: 切る(まれ)
            chunks.append((a, a + max_sec, [(a, a + max_sec)]))
            a += max_sec
        chunks.append((a, b, [(a, b)]))
    return chunks


# 発話の終わりが、文の終わりの形か(ReazonSpeech は句読点を出さないので、発話の区切りに補う。Q-10)
SENT_FINAL = ("ます", "です", "ました", "でした", "ません", "ましょう", "でしょう", "た", "だ", "ね", "よ", "か", "わ", "ぞ")


def sentence_mark(text):
    """発話の終わりに付ける記号。文の終わりの形なら「。」、それ以外(「〜て」「〜が」など、言いかけの区切り)は「、」。
    字幕は「。」で文を区切り、表示の末尾の句読点は出さない(subtitles)。字幕で文がつながって見えるのを防ぐ"""
    t = text.rstrip()
    if not t or t[-1] in "。、？！?!":
        return ""
    return "。" if t.endswith(SENT_FINAL) else "、"


class ReazonTranscriber:
    """日本語の文字起こし(ReazonSpeech k2、sherpa-onnx、CPU)。huggingface.co に届かない環境で Whisper の代わりに使う。
    1 文字ずつの時刻が出る(words は 1 文字 = 1 語)。文(segments)は VAD の発話の区切り。句読点は出ない。
    既定は fp32: int8 版は発話の後半を落とすことがあった(合成音声の最後の文で 9 文字)。速さは 15 秒の音声で約 1 秒(CPU)"""

    PAD = 0.5

    def __init__(self, model_dir=REAZON_DIR, int8=False, threads=None):
        import os
        import sherpa_onnx
        d = os.path.expanduser(model_dir)
        sfx = ".int8.onnx" if int8 else ".onnx"
        self.rec = sherpa_onnx.OfflineRecognizer.from_transducer(
            encoder=os.path.join(d, "encoder-epoch-99-avg-1" + sfx), decoder=os.path.join(d, "decoder-epoch-99-avg-1" + sfx),
            joiner=os.path.join(d, "joiner-epoch-99-avg-1" + sfx), tokens=os.path.join(d, "tokens.txt"),
            num_threads=threads or max(1, (os.cpu_count() or 2) - 1), sample_rate=16000, feature_dim=80, decoding_method="greedy_search")

    def __call__(self, audio16k) -> Transcript:
        import numpy as np
        audio16k = np.asarray(audio16k, dtype=np.float32)
        words, segments = [], []
        for a, b, sents in _speech_chunks(audio16k):
            st = self.rec.create_stream()
            pad = np.zeros(int(self.PAD * 16000), np.float32)   # 前後に無音を足す。足さないと、発話の頭や途中の数語を落とすことがある(試験音声で 15 文字)
            st.accept_waveform(16000, np.concatenate([pad, audio16k[int(a * 16000):int(b * 16000)], pad]))
            self.rec.decode_stream(st)
            r = st.result
            toks = [(min(b - 0.05, max(a, a + float(t) - self.PAD)), tok) for t, tok in zip(r.timestamps, r.tokens)]   # 発話の内側に収める(端の文字が文から外れないように)
            base = len(words)
            for i, (t, tok) in enumerate(toks):
                e = toks[i + 1][0] if i + 1 < len(toks) else min(b, t + 0.25)
                words.append(dict(s=round(t, 3), e=round(max(e, t + 0.02), 3), w=tok, p=1.0))
            for j, (sa, sb) in enumerate(sents):         # 文字は時刻の近い発話に入れる(境目は発話の間の真ん中。すき間に落ちた文字も落とさない)
                lo = (sents[j - 1][1] + sa) / 2 if j else -1e9
                hi = (sb + sents[j + 1][0]) / 2 if j + 1 < len(sents) else 1e9
                idx = [i for i, (t, tok) in enumerate(toks) if lo <= t < hi]
                if idx:
                    text = "".join(toks[i][1] for i in idx)
                    mark = sentence_mark(text)                  # 句読点を補う(ReazonSpeech は出さない。Q-10)
                    words[base + idx[-1]]["w"] += mark
                    segments.append(dict(s=float(sa), e=float(sb), text=text + mark))
        return Transcript(words=words, segments=segments, language="ja")


def make_transcriber(model, deterministic=True):
    """model: Whisper のモデル名(medium など)、または "reazon"(ReazonSpeech)"""
    if model == "reazon":
        return ReazonTranscriber()
    return WhisperTranscriber(model, deterministic=deterministic)

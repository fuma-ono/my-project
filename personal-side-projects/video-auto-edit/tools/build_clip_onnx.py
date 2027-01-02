"""CLIP(OpenCLIP ViT-B/32 LAION-2B)の重みを、エンジンが読む ONNX 形式に変換する(開発用、1 回だけ)。

huggingface.co に届かない環境向け。重みは OpenCLIP の公式の配布(GitHub のリリース)から取る:
  https://github.com/mlfoundations/open_clip/releases/download/v0.2-weights/vit_b_32-laion2b_e16-af8dbd0c.pth
ファイル名の af8dbd0c は SHA-256 の先頭。変換には torch と open_clip_torch が要る(エンジンの実行には要らない)。

出力(vae/highlight/models.py が読む形): vision_model_quantized.onnx(入力 pixel_values、int8 に量子化)、
text_model.onnx(入力 input_ids、長さ 77、詰め物は 49407。量子化すると埋め込みが大きくずれる(余弦 0.88〜0.95)ので fp32 のまま。
文の埋め込みは決まった文を 1 回計算するだけなので、速さには効かない)、tokenizer.json、preprocessor_config.json、MODEL.txt

使い方: python tools/build_clip_onnx.py <重みの .pth> <出力先(既定 ~/.cache/vae/models/clip-vit-b32)>
"""
import gzip
import hashlib
import html
import json
import os
import sys

WEIGHTS_SHA_PREFIX = "af8dbd0c"
MODEL = "ViT-B-32"
SOURCE = "OpenCLIP ViT-B-32 laion2b_e16 (https://github.com/mlfoundations/open_clip releases v0.2-weights)"


def bytes_to_unicode():
    bs = list(range(ord("!"), ord("~") + 1)) + list(range(ord("¡"), ord("¬") + 1)) + list(range(ord("®"), ord("ÿ") + 1))
    cs = bs[:]
    n = 0
    for b in range(256):
        if b not in bs:
            bs.append(b)
            cs.append(256 + n)
            n += 1
    return dict(zip(bs, [chr(c) for c in cs]))


def build_tokenizer(bpe_gz, out):
    """OpenCLIP(= OpenAI CLIP)の BPE を、tokenizers の形式で書き出す"""
    from tokenizers import Regex, Tokenizer, decoders, models, normalizers, pre_tokenizers, processors
    merges = gzip.open(bpe_gz).read().decode("utf-8").split("\n")[1:49152 - 256 - 2 + 1]
    merges = [tuple(m.split()) for m in merges]
    vocab = list(bytes_to_unicode().values())
    vocab = vocab + [v + "</w>" for v in vocab]
    vocab += ["".join(m) for m in merges]
    vocab += ["<|startoftext|>", "<|endoftext|>"]
    ids = {v: i for i, v in enumerate(vocab)}
    tok = Tokenizer(models.BPE(vocab=ids, merges=merges, unk_token="<|endoftext|>", end_of_word_suffix="</w>", continuing_subword_prefix=""))
    tok.normalizer = normalizers.Sequence([normalizers.NFC(), normalizers.Replace(Regex(r"\s+"), " "), normalizers.Lowercase()])
    tok.pre_tokenizer = pre_tokenizers.Sequence([
        pre_tokenizers.Split(Regex(r"""<\|startoftext\|>|<\|endoftext\|>|'s|'t|'re|'ve|'m|'ll|'d|[\p{L}]+|[\p{N}]|[^\s\p{L}\p{N}]+"""),
                             behavior="removed", invert=True),
        pre_tokenizers.ByteLevel(add_prefix_space=False)])
    tok.post_processor = processors.TemplateProcessing(single="<|startoftext|> $A <|endoftext|>",
                                                      special_tokens=[("<|startoftext|>", 49406), ("<|endoftext|>", 49407)])
    tok.decoder = decoders.ByteLevel()
    tok.save(out)
    return tok


def main(argv):
    import numpy as np
    import onnxruntime as ort
    import open_clip
    import torch
    from onnxruntime.quantization import QuantType, quantize_dynamic

    weights = argv[0]
    out = os.path.expanduser(argv[1] if len(argv) > 1 else "~/.cache/vae/models/clip-vit-b32")
    sha = hashlib.sha256(open(weights, "rb").read()).hexdigest()
    if not sha.startswith(WEIGHTS_SHA_PREFIX):
        sys.exit(f"重みのハッシュが違う: {sha[:16]}")
    os.makedirs(out, exist_ok=True)
    model, _, _ = open_clip.create_model_and_transforms(MODEL, pretrained=weights)
    model.eval()

    model.requires_grad_(False)

    class V(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.m = model

        def forward(self, pixel_values):
            return self.m.encode_image(pixel_values)

    class T(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.m = model

        def forward(self, input_ids):
            return self.m.encode_text(input_ids)

    tmp_v, tmp_t = os.path.join(out, "vision_fp32.onnx"), os.path.join(out, "text_fp32.onnx")
    x = torch.randn(2, 3, 224, 224)
    ids = open_clip.tokenize(["a photo of a dog", "a beach"])
    torch.onnx.export(V(), (x,), tmp_v, input_names=["pixel_values"], output_names=["image_embeds"],
                      dynamic_axes={"pixel_values": {0: "n"}, "image_embeds": {0: "n"}}, opset_version=17, dynamo=False)
    torch.onnx.export(T(), (ids,), tmp_t, input_names=["input_ids"], output_names=["text_embeds"],
                      dynamic_axes={"input_ids": {0: "n"}, "text_embeds": {0: "n"}}, opset_version=17, dynamo=False)
    vq, tq = os.path.join(out, "vision_model_quantized.onnx"), os.path.join(out, "text_model.onnx")
    quantize_dynamic(tmp_v, vq, weight_type=QuantType.QUInt8)
    os.remove(tmp_v)
    os.replace(tmp_t, tq)

    tok = build_tokenizer(os.path.join(os.path.dirname(open_clip.__file__), "bpe_simple_vocab_16e6.txt.gz"),
                          os.path.join(out, "tokenizer.json"))
    json.dump({"crop_size": 224, "image_mean": [0.48145466, 0.4578275, 0.40821073], "image_std": [0.26862954, 0.26130258, 0.27577711]},
              open(os.path.join(out, "preprocessor_config.json"), "w"))

    # 確認 1: トークナイザーが OpenCLIP と同じ ID を出す(エンジンが使う文を含む)
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    from vae.highlight import analyze
    texts = ["a photo of a dog", "Hello, World! it's 2024", "people dancing at a wedding party"]
    texts += list(analyze.NEGATIVE) + list(analyze.APPEAL) + [t for _, ts in analyze.CATEGORIES.values() for t in ts]
    tok.enable_padding(length=77, pad_id=49407)
    tok.enable_truncation(77)
    mine = np.array([e.ids for e in tok.encode_batch(texts)])
    ref = open_clip.tokenize(texts).numpy()
    ref = np.where(ref == 0, 49407, ref)                 # OpenCLIP は 0 で詰める。エンジンは 49407(終わりの記号より後は結果に影響しない)
    assert (mine == ref).all(), "トークナイザーが OpenCLIP と一致しない"

    # 確認 2: ONNX(量子化後)と PyTorch の埋め込みが近い
    with torch.no_grad():
        rv = model.encode_image(x).numpy()
        rt = model.encode_text(torch.tensor(mine)).numpy()
    ov = ort.InferenceSession(vq).run(None, {"pixel_values": x.numpy()})[0]
    ot = ort.InferenceSession(tq).run(None, {"input_ids": mine.astype(np.int64)})[0]
    cos = lambda a, b: float(np.min(np.sum(a * b, 1) / np.linalg.norm(a, axis=1) / np.linalg.norm(b, axis=1)))
    cv, ct = cos(rv, ov), cos(rt, ot)
    assert cv > 0.98 and ct > 0.98, (cv, ct)
    open(os.path.join(out, "MODEL.txt"), "w").write(f"{SOURCE}\nweights_sha256={sha}\n"
                                                    f"onnx_vs_torch_min_cosine image={cv:.4f} text={ct:.4f}\ntokenizer_checked_texts={len(texts)}\n")
    print(f"完了: {out}  画像 {cv:.4f} / 文 {ct:.4f}(PyTorch との余弦の最小)、トークナイザー {len(texts)} 文一致")


if __name__ == "__main__":
    main(sys.argv[1:])

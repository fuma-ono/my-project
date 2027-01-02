# Python 版との判断の突き合わせ(Q-38)の黄金の入出力

`ParityTests` が読む。各ファイル = 1 つの素材の組: VAECore の `ClipAnalysis` と同じ形の解析の特徴量(`clips`)と、
Python 版(参照のエンジン)がそれを Vlog / SNS / cinema(ゆったり)で編集した判断(`expected`)。**動画・音声は含まない**。

作り方(エンジンのブランチ `claude/video-autoedit-q06-sports`):

```
cd personal-side-projects/video-auto-edit
python tools/parity_fixtures.py analyze --cache <ローカルのキャッシュ>     # 素材の解析(重い。素材は Git に入れない)
python tools/parity_fixtures.py export  --cache <同じ> --out <ここ>
```

| ファイル | 出どころ | 権利 |
|---|---|---|
| SYN-1・SYN-2 | `tools/quality_eval.py make-synthetic` で作った合成の動画(合成音声の文字起こしを含む) | 自作 |
| UGC-VLOG・UGC-VERT・UGC-SPORT・UGC-DAILY | YouTube UGC Dataset の公開動画(音声なし)の解析の数値だけ | CC BY 4.0(出典は `eval/ugc_ledger.md`) |
| EDGE-* | `parity_fixtures.py` の中で決まった乱数から作った特徴量(1 本・30 本・真っ暗・止まった画・長い会話・顔なし・縦だけ・混在) | 自作 |

REAL-4(Owner の撮影素材)は入れていない(`eval/sets.json` の権利: Git・公開・再配布禁止。公開のリポジトリなので、解析の数値も置かない)。

字幕は、端末と同じ文節の分け方(BudouX の代わりの文字の種類の切り替わり。`parity_fixtures.DevicePhraser` = `SubtitleLayout.phrases`)と
決まった幅の測り方(`SubtitleLayout.approxMeasure`)で Python が作ったもの(`subtitles`)と比べる。BudouX を使う Python 版そのものの字幕は
`subtitles_budoux` に参考で入れ、行の分け方の違いの数だけを表に出す。

特徴量を小さくするため、CLIP の埋め込み(512 次元)は素材の組ごとの主成分 24 次元に縮め、数値は小数 4 桁に丸めた。
Python の判断も、縮めて丸めた後の特徴量から計算しているので、比べる両側の入力は同じ。

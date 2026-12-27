# App Store のスクリーンショット(v1、2026-12-27)

作り方のスクリプトだけをここに置く。画像(1 枚 0.4〜0.8 MB、11 枚で約 5.6 MB)は Git に入れず、`/mnt/project-files/vae-eval/store-shots-v1/` に出した。
どの画像に何を書いたかは `../APP_STORE_LISTING.md` 9 章の表。

## 作り直し方
```
python3 -I docs/autonomous-hq/release/store-shots/src/make_store_shots.py \
  /mnt/project-files/vae-eval/screens-v4 /mnt/project-files/vae-eval/store-shots-v1
```
- 要るもの: Python 3 と Pillow、Noto Sans CJK JP(`/usr/share/fonts/opentype/noto/NotoSansCJK-{Bold,Regular}.ttc`)。
- 入力: screens-v4 の本物の画面(CI のシミュレーターのスクリーンショット)。縮小するだけで、UI を描き足さない。
- 出力: iPhone 6.9 インチ 1320×2868 を 6 枚、iPad 13 インチ 2064×2752 を 5 枚。PNG・RGB(透過なし)・sRGB のプロファイルを埋め込む。
- 文が幅に入らないとき、画面の下が 12% 以上切れるときは、止まって知らせる(黙って崩れない)。

## 決まり
- 1 枚 = 短い見出し(`[` `]` の中を柿色に)+ 補足の 1 行 + 必要なら注記 + 画面。見出しは今のビルドでできることだけ。他のアプリの名前・最上級の言い方は使わない。
- 色はデザイン v4: 地 #FAF7F2(生成り)、強調 #C8402A(柿色)、見出し #1C1917、補足 #6B6560。
- 文字は Noto Sans CJK JP。**この環境にヒラギノ角ゴが無いための代わり**。Mac で作るなら `FONT_BOLD`・`FONT_REG` をヒラギノ角ゴ(W6・W3 など)に替えてよい。
- 字幕が写る画面には「※画面の字幕は表示例です」(サンプルに会話が無く、見本の字幕のため)。字幕の見出しには使える条件(日本語・端末内の音声認識に対応した端末)を付ける。
- iPad の組には iPad の画面だけを使う。
- 画面を撮り直したら(新しい screens-v*)、スクリプトの入力を替えて作り直し、すべて開いて見る。

# App Store のスクリーンショット(v2、2027-01-01。v1 は 2026-12-27、2026-12-30 に原画の暗い色へ)

作り方のスクリプトだけをここに置く。画像(1 枚 1.0〜1.6 MB、15 枚で約 19 MB)は Git に入れず、`/mnt/project-files/vae-eval/store-shots-v2/` に出した(v1 は `store-shots-v1/` に残した)。
どの画像に何を書いたかは `../APP_STORE_LISTING.md` 9 章の表。

## 作り直し方
```
# 1) CI の画面を取る(orphan ブランチ claude/video-autoedit-ios-screens のいちばん新しいコミットの screens/。gh api の git trees / blobs)
# 2) 作る
python3 -I docs/autonomous-hq/release/store-shots/src/make_store_shots.py \
  <取った screens/ のフォルダ> /mnt/project-files/vae-eval/store-shots-v2
```
- v2 の入力: iOS f527e36 の CI の画像(`claude/video-autoedit-ios-screens` 44ac367、62 枚。git の blob の sha で確かめた)。
- 要るもの: Python 3 と Pillow、Noto Sans CJK JP(`/usr/share/fonts/opentype/noto/NotoSansCJK-{Bold,Regular}.ttc`)。
- 入力: CI の本物の画面(シミュレーターのスクリーンショット)。縮小するだけで、UI を描き足さない。
- 出力: iPhone 6.9 インチ 1320×2868 を 9 枚、iPad 13 インチ 2064×2752 を 6 枚(v2)。PNG・RGB(透過なし)・sRGB のプロファイルを埋め込む。
- 文が幅に入らないとき、画面の下が 12% 以上切れるときは、止まって知らせる(黙って崩れない)。

## 決まり
- 1 枚 = 短い見出し(`[` `]` の中を柿色に)+ 補足の 1 行 + 必要なら注記 + 画面。見出しは今のビルドでできることだけ。他のアプリの名前・最上級の言い方は使わない。
- 色はオーナーの画面の原画(2026-12-29)と同じ(2026-12-30 から。アプリの画面がすべて暗くなり、生成りの地だと別のアプリに見えたため): 地 #07080C、見出し 白、補足 #D2D2D3、強調 #FA7A0E、画面の縁 #1D1D22 と細い明るい線、画面のまわりに柿色の薄い光。
- 左上・右下に原画の板の角の光(`src/owner-glow/` = アプリの OwnerPreparePlate(sha256 cd7970a1…)の (0,0)-(300,360) と (512,1286)-(852,1846) の切り出し。写真の札・フィルムの無い滑らかな光だけ)を 1320/852 倍で置く。左上は 150 画素上にずらし 0.8 の濃さ(見出しが重なるため)。文を書く所のいちばん明るい地の上でも白・補足・柿色の文字が 4.5:1 以上かを毎回確かめ、足りなければ止まる(`check_text_ground`)
- 前の色(デザイン v4): 地 #FAF7F2(生成り)、強調 #C8402A(柿色)、見出し #1C1917、補足 #6B6560。
- 文字は Noto Sans CJK JP。**この環境にヒラギノ角ゴが無いための代わり**。Mac で作るなら `FONT_BOLD`・`FONT_REG` をヒラギノ角ゴ(W6・W3 など)に替えてよい。
- 字幕が写る画面には「※画面の字幕は表示例です」(サンプルに会話が無く、見本の字幕のため)。字幕の見出しには使える条件(日本語・端末内の音声認識に対応した端末)を付ける。
- iPad の組には iPad の画面だけを使う。
- **シェアするの画面(Instagram・TikTok・YouTube の印と名前が写る)は使わない**(各社の商標の決まり。`../REVIEW_CHECKLIST.md` 6 章)。
- 下の端に大事なボタンがある画面(動画を編集する・作る前の確認・ホーム)は fit にする(bleed だと「編集を完了する」が半分に切れる)。
- 画面を撮り直したら(新しい screens-v*)、スクリプトの入力を替えて作り直し、すべて開いて見る。

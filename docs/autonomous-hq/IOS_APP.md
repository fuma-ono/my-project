# iOS アプリ「AI動画自動編集」(マイルストーン1)

最終更新: 2026-12-18(iOS エンジニア担当)

iPhone / iPad 向けのネイティブアプリ(SwiftUI、iOS 17 以上、日本語 UI)。
**すべて端末の中で処理する**(動画を外部に送らない。有料 API・外部サービスは使わない)。

- 場所: `personal-side-projects/video-auto-edit/ios/`
- ブランチ: `claude/video-autoedit-ios-app`(`claude/video-autoedit-q06-sports` から分岐)
- CI: `.github/workflows/video-auto-edit-ios.yml`(GitHub Actions の macOS ランナー。Mac が手元になくてもビルドとテストができる)

## できること(マイルストーン1)

1. 写真ライブラリから動画を複数選ぶ(PhotosPicker)
2. 編集スタイルを選ぶ: **Vlog**(既定)/ **SNS**(縦 9:16、約15秒、1カット3秒以下、顔を中心に縦いっぱいに切り抜き)/ **シネマ**(長めの場面、ディゾルブ)
3. 分析: 1秒に2枚のフレームを取り出し(AVAssetImageGenerator)、鮮明さ・明るさ・彩度・動き・顔(Vision)・場面の種類(Vision の画像分類)・見栄え(iOS 18 以上の美しさスコア)を測る。真っ黒・暗すぎ・ぶれすぎの動画は Python 版の Q-03 と同じ基準で除外する
4. 構成: Python 版プランナーの Swift 移植(採点、良い区間の選択、スタイル別の長さ、ビートに合わせたカット長、章の境目のディゾルブ)。編集計画は Python 版と同じ項目名の JSON(`edit_plan.json`)で書き出す
5. 書き出し: AVMutableComposition + 独自の合成(Core Image)で、切り抜き・拡大縮小、ディゾルブ、静止した場面のゆっくりズーム(Ken Burns)、露出の補正、色の軽い調整。BGM はコードで合成(ダウンロードした音源は使わない)。音量は -16 LUFS にそろえ、ピークは -3 dBFS 以下に抑える。H.264 の MP4 で書き出す
6. 完成した動画をアプリ内で再生、写真に保存、共有シート。進み具合の表示、取り消し、日本語のエラー表示

## 構成

| 部分 | 中身 | 依存 |
|---|---|---|
| `VAECore/`(Swift パッケージ) | 判断ロジックだけ: 画像の指標、採点、場面の切れ目、プランナー、書き出し計画、BGM 合成、ラウドネス測定(BS.1770)、音のミックス | Foundation のみ(UIKit / AVFoundation なし)。macOS でも `swift test` できる |
| `App/` | SwiftUI の画面、EditorModel、`Pipeline/`(VideoAnalyzer・VAECompositor・VideoRenderer・EditPipeline・MediaIO・PickedMovie) | Apple の SDK のみ(AVFoundation, Vision, CoreImage, Photos, PhotosUI) |
| `AppTests/` | テストの中で AVAssetWriter で合成動画を作り、分析→構成→書き出しまで通す | XCTest |
| `project.yml` | XcodeGen の定義(`.xcodeproj` はコミットせず CI で生成) | — |

外部の Swift パッケージは使っていない。

### 処理の流れ(EditPipeline)

`VideoAnalyzer`(各動画を分析)→ `Planner.planWithMusic`(1回目で長さと雰囲気を決め、BGM のテンポからビート長を出して2回目の構成)→ `RenderPlanner.makeSpec`(画面サイズ、各場面の開始位置、露出補正、ディゾルブ、ズーム、切り抜き位置)→ `MusicSynth` + `AudioMix`(元の音と BGM のミックス、正規化、リミッター)→ `VideoRenderer`(2本の映像トラックを交互に使ってディゾルブ、音は1本のトラック、AVAssetExportSession で MP4)

## Python 版から移植したもの / 簡略化したもの

移植(数値も Python 版と同じ):
- 使えない映像の判定(Q-03)、フレームの採点(z スコア)、場面の切れ目、候補区間・トリミング、重複の除外、MMR による選択、目標の長さ、冒頭と最後の場面の選び方、章分け、ビートへの吸着、スタイル別の設定(Q-22/Q-23)
- 露出の補正(ガンマ)、隣の場面との明るさの差をやわらげる補正、静止した場面のゆっくりズーム(Q-19)、章の境目の 0.5 秒ディゾルブ(Q-21)
- BGM の合成(music.py のウェーブテーブル合成、雰囲気ごとのテンポ・和音)
- 音量: 環境音 -34 dB、会話 -20 dB、BGM -22 dB、会話中は BGM を 12 dB 下げる、J/L カットの 0.25 秒の重ね、-16 LUFS への正規化(上げ下げは ±12 dB まで)、先読みリミッター -3 dBFS(Q-20)

簡略化・未対応(マイルストーン2以降):
- **音声認識(会話の検出、文の切れ目でのカット)はなし**。会話のある区間は「会話」として扱えないため、元の音は環境音の音量で残る
- **CLIP はなし**。場面の似ている度合いは 8×8 の色の縮小画像で代用(重複除外・場面の切れ目のしきい値は未調整)。場面の種類は Vision の画像分類のキーワードから大まかに当てはめる
- 地面ばかりの映像の検出(Q-17)なし。タイトル画面の検出は iOS 18 の「実用的な画像」判定で代用(iOS 17 では効かない)
- テロップ(字幕・タイトル)なし
- 書き出し後のトゥルーピークの確認なし(サンプルのピークで -3 dBFS 以下に抑えている)
- ディゾルブの重ね部分が元の動画に足りないときは、Python 版のようにフレームを複製せず、その境目はディゾルブをやめて通常のカットにする

## ビルドとテストのしかた(Mac がある場合)

```sh
brew install xcodegen
cd personal-side-projects/video-auto-edit/ios
xcodegen generate                                  # AIVideoEdit.xcodeproj を作る
(cd VAECore && swift test)                         # 判断ロジックの単体テスト
xcodebuild -project AIVideoEdit.xcodeproj -scheme AIVideoEdit \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  CODE_SIGNING_ALLOWED=NO build test               # アプリのビルドと、合成動画での全体テスト
```

実機で動かすには、Xcode で署名のチームを設定する必要がある(下の「オーナーにしかできないこと」)。

## CI の状況

- ワークフロー: `video-auto-edit-ios`(push は `claude/video-autoedit-**` で iOS のファイルが変わったとき、PR、手動実行)。`permissions: contents: read`、秘密情報・署名・TestFlight は使わない
- CI の Xcode: 26.3(17C529)、iOS シミュレーター SDK 26.2
- 2026-12-18 の結果(コミット 3ea6ac2、run https://github.com/fuma-ono/my-project/actions/runs/50314303067 、両方とも成功。CI のログで確認):
  - VAECore: `swift test` **31 件実行、失敗 0**
  - App: `** BUILD SUCCEEDED **`、`** TEST SUCCEEDED **`、**6 件実行、失敗 0**(約 300 秒)
    - 分析: 合成動画を分析し、真っ黒な動画を除外する
    - 全体(Vlog): 3本の合成動画から H.264 の MP4(640×360、音あり、長さが計画どおり、ピーク -3 dBFS 以下)を作る
    - SNS: 縦 360×640 で書き出す
    - 縦持ちの動画の回転: 書き出した動画の上が赤・下が青になる
    - 回転の向きの判定、場面の種類のキーワード対応
- これまでの失敗と対処: テストの async の書き方(コンパイルエラー)、正規化テストの入力レベル(上げ幅の上限 12 dB を超えていた)、テスト用の合成動画の書き込みが止まる問題(映像と音を別キューで渡す方式に変更)

## 分かっている課題

- 実機(特に古い iPhone)での速さ・メモリは未確認。長い動画を多数選ぶと分析に時間がかかる(1秒2枚のフレームを順番に取り出している)
- しきい値(重複・場面の切れ目・見栄え)は合成動画でしか確かめていない。実際の動画で調整が必要
- 音は聴いて確かめていない(数値の確認のみ: ラウドネス、ピーク)。BGM の聴こえ方は人の耳での確認が必要
- アプリのアイコンなし、画面は最低限
- コンパイル時の警告が少し残る(シミュレーター向けの `usesCPUOnly` の非推奨など)。動作には影響しない

## マイルストーン2の候補

1. 端末内の音声認識(SFSpeechRecognizer の端末内モード)で会話を検出し、文の切れ目でカット、会話中は BGM を下げる
2. 場面の似ている度合いを Vision の特徴量(VNGenerateImageFeaturePrintRequest)か Core ML 版 CLIP に置き換え、しきい値を実際の動画で調整
3. テロップ(タイトル・字幕)
4. 実機での速さ・メモリの改善(フレーム取り出しの並列化、縮小サイズの調整)
5. トゥルーピークの確認、書き出し品質の設定
6. アプリのアイコン、画面の仕上げ、iPad のレイアウト

## オーナーにしかできないこと(リリースに必要)

- Apple Developer Program への登録(有料、年額)
- 署名のチームの設定と、バンドル ID の登録(今は仮の `jp.fuma.vae.aivideoedit`)
- 実機での動作確認、完成動画の音を聴いての確認
- App Store の掲載情報(アイコン、説明文、スクリーンショット、プライバシー表示)と提出・公開の判断

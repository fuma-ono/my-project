# PROJECT_STATE

最終確認: 2027-01-02(UTC)。12/27 より後のことは `ROADMAP.md` の「最新」の節

## 現在の状態
- **製品**: iOS アプリ「Clipwrap - 撮った動画をAIで1本に」(SwiftUI、iOS 17 以上、iPhone/iPad、日本語)。すべて端末内で処理。v1 は無料・課金なし・日本のみ(Owner 2026-12-19)
- **段階**: コードは完成(マイルストーン1〜4、画面の作り直し 12/23、Owner の原画の 8 画面 12/29〜1/2、その QA 1/1)。**実機では未確認**。Owner の Apple Developer の登録待ち
- **エンジン**: Python の参照実装は PR #21(Q-37 まで)。判断の規則と定数は iOS の `VAECore` に移植済み(`ENGINE_PORTING_SPEC.md`、PR #21)
- **公開の準備**: 文書は PR #22 の `release/`。ページ(プライバシーポリシー・サポート)は未公開
- **本番**: 未公開。VAE で main に入っているのは 2026-11-21 の PR #6・#16(Python のエンジンとローカルの Web 版)だけで、iOS・エンジンの改善・公開の準備はまだ main に無い

## テスト(最新)
| 種類 | 結果 | 証拠 |
|---|---|---|
| iOS VAECore `swift test` | 104 件、1 件スキップ(規則ファイルの照合。このブランチにエンジンの規則ファイルが無いため)、失敗 0 | run 51900250919(8995dce、push) |
| iOS App の build + test(シミュレーター) | 78 件、2 件スキップ(端末内の日本語音声認識・Vision の特徴量 = 実機だけ)、失敗 0 | 同上 |
| 実機向けビルド(署名なし)・Release に確認用の仕掛けが無いこと・strict concurrency | 成功 | 同上 |
| スクリーンショット(iPhone 6.9 インチ・iPad 13 インチ) | 6 件(iPhone 5・iPad 1)成功 | 同上。画像は `claude/video-autoedit-ios-screens`、共有フォルダ `vae-eval/screens-v4/` |
| エンジン `make test` | 370 件 成功 | PR #21 4f36c92、run 51879891661 |
| TestFlight の送信 | **一度も動かしていない**(秘密情報が無い) | — |
| 実機での確認 | **未実施** | `IOS_APP.md` のチェックリスト 35 項目 |
| 音を耳で聴く | **未実施**(数値の確認だけ: -16 LUFS・ピーク -3 dBFS 以下) | — |

## 実行環境の注意
- ビルド・テストは GitHub Actions の macOS(Mac は不要)。macOS のランナーが割り当てられず取り消されることが多い → 失敗したジョブだけ再実行(`HANDOVER.md` 3 章)
- gh は REST(`gh api`)だけを使う
- ディスクはセッションごと。`git fetch origin`(全ブランチ)は使わない(B-5)

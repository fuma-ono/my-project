# ROADMAP — 「Clipwrap - 撮った動画をAIで1本に」(iPhone/iPad)正式リリースまで

最終更新: 2027-01-02(PM)。下の 0〜7 章は 2026-12-27 の内容で、それより新しいことは「最新」に書く/ 基準: Owner「開発統括エージェント基本指示書」(2026-12-06)
状態の詳細: iOS は `IOS_APP.md`(iOS の正)、エンジンは PR #21 のブランチの `TASKS.md`・`ENGINE_PORTING_SPEC.md`・`QUALITY_REPORT_*`、公開の準備は PR #22 のブランチの `release/`。再開の手順は `HANDOVER.md`。

## 最新(2027-01-02、PM)
- 見た目は **Owner が描いた画面**(12/29〜1/1 に受け取った原画。デザイン v4 は置き換え済み)。アイコン・ホーム・作る前の確認・処理中・できあがり・動画を編集する・シェアする・AIに再編集を依頼の 8 つを原画どおりに作り、全部のボタンを本物の働きにつないだ(`IOS_APP.md` の上の節。重ねの比べは `/mnt/project-files/vae-eval/icon-owner/compare_*.png`)
- 文言は Owner の「文言を直して」(12/30・1/1)で 3 か所を直した(作る前の確認のサンプルの文、「シネマ風」→「ゆったり」、「BGMを追加する」→「BGMを選ぶ」)
- 4 つの新しい画面の実機の前の QA で 18 件を直した。ストアの画像 v2(15 枚、`/mnt/project-files/vae-eval/store-shots-v2/`)と審査・プライバシーの文書を新しい働きに合わせた(PR #22 3d3352a・a01a666)
- iOS の最新: PR #23 head 3f175b3(コード 856f863、CI 全部成功: VAECore 132 件・App 148 件・スクリーンショット・小さな iPhone の layout)
- 詳細設定の切り替えは Owner の「押せるようにして」で行の全体を押せるようにした(見た目は同じ。押せる所 55〜58pt、`IOS_APP.md`)。**Owner にまとめて聞くこと**(次の Owner へのお願いの時): シェアするの他社の印(`release/OWNER_ACTIONS.md` ②-5。Meta の規約への同意・TikTok の書面の許可・YouTube の決まり → TikTok・YouTube は文字だけの行にする案)、「カットやテキスト追加など」(文字を足す機能は無い)
- 変わらない一番の待ち: Owner の Apple Developer の登録と秘密情報 4 つ → TestFlight → 実機のチェックリスト(`IOS_APP.md`、45 項目)

## 0. 結論
- **現在地: Phase 3(iOS の MVP)はコードとしては完了。Phase 4(実機での検証)の手前で、Owner の Apple Developer の登録待ち**
- iOS アプリは作ってある。ビルドとテストは GitHub Actions の macOS ランナーで行う(**Mac・Xcode は不要**。前の B-7 は解決)
- コンセプト(Owner 了承 2026-12-20〜23): **撮りっぱなしの日常の動画を、選ぶだけでいい感じの 1 本にする**。すべて端末内で処理
- v1 の条件(Owner「全部OK」2026-12-19): **無料・アプリ内課金なし・広告なし・日本のみ**。名前「Clipwrap - 撮った動画をAIで1本に」(Owner「ClipwrapでOK」2026-12-23)
- 見た目はデザイン v4(Owner「デザインが微妙だね」「全体の雰囲気」2026-12-25 を受けて作り直し)。v4 への Owner の反応は未着
- Owner の方針(2026-12-18):「俺から指示をもらうのではなく、この中で完結させて 俺が欲しいのはそのできたアプリだけ」→ 品質の判断(A/B など)はチームの中で決める。Owner に聞くのは公開・有料・課金・外部送信・取り消せない削除と、Owner にしかできない作業だけ

## 1. できていること(証拠つき)
| 領域 | 状態 | 証拠 |
|---|---|---|
| 編集エンジン(Python 参照実装) | 複数の動画 → 1 本(使えない映像の除外・文の途中で切らない・スタイル Vlog/SNS/ゆったり・字幕の規則・BGM の合成・音量・明るさの段差の補正)。Q-01〜Q-37 | PR #21 `claude/video-autoedit-q06-sports`(head 4f36c92)、`make test` 370 件 成功(CI run 51879891661)、`QUALITY_REPORT_2026-12-06.md`・`TASKS.md` |
| 移植仕様 | Python の定数・関数・テストと Swift の対応表 | PR #21 の `ENGINE_PORTING_SPEC.md`(Q-36 まで。Q-37 は `TASKS.md` と `IOS_APP.md`) |
| iOS アプリ(SwiftUI、iOS 17 以上) | 動画を選ぶ → 端末内で解析・構成・書き出し → 再生・写真に保存・共有。字幕を直す・場面を外す・音楽なし・SNS用（縦）も作る。サンプル動画(アプリが描く)で試せる | PR #23 `claude/video-autoedit-ios-app`(head f5f6e8e、コード 8995dce)。CI run 51900250919: VAECore 104 件(1 件スキップ)・App 78 件(2 件スキップ = 実機だけ)・失敗 0、実機向けビルド・strict concurrency・スクリーンショット 成功 |
| デザイン v4 | 生成り #FAF7F2 + 柿色 #C8402A(ホーム・作る前の確認)、暗い舞台(処理中・できあがり)、道具の 2×2 タイル、新しいアイコン(重ねたコマ + 帯。再生の三角は使わない) | 仕様 `/mnt/project-files/vae-eval/design-v4/DESIGN_SPEC.md`、画像 `/mnt/project-files/vae-eval/screens-v4/`(README.md 付き)。QA で使い勝手は前と同じ以上。残りの 2 件(横の字幕 6.5%・iPad の縦のできあがり)も 12/26 に直した |
| TestFlight への送信 | ワークフローは準備済み。秘密情報が無いので一度も動かしていない | `.github/workflows/video-auto-edit-ios-testflight.yml`、`IOS_APP.md`「マイルストーン4 1.」 |
| 公開の準備(文書) | 掲載情報・審査の確認表・プライバシー(「データの収集なし」)・規約・サポートとプライバシーポリシーのページ(未公開) | PR #22 `claude/video-autoedit-release-prep`(head 98e4b56)の `release/` |
| 名前の確認 | 無料の簡易な確認(J-PlatPat・USPTO・WIPO・App Store)で同名なし。法的な判断ではない | PR #22 の `release/NAME_SEARCH_2026-12-20.md` |
| 実機での確認 | **未実施**(Apple Developer の登録待ち) | `IOS_APP.md`「実機でしか確かめられないこと」35 項目 |

## 2. 残っていること(重要な順)
1. **Owner: Apple Developer Program の登録(年 99 米ドル)ほか**(下の 4 章 ①)。これが無いと実機で動かせない
2. **TestFlight で実機の確認**(`IOS_APP.md` のチェックリスト 35 項目)。実機でしか分からないもの: 端末内の日本語音声認識の字幕、Vision の特徴量での重複の除外、HDR・Dolby Vision の色、30 本・1 分以上での速さ・メモリ・熱、裏に回ったとき・電話の中断、音(耳では誰も聴いていない)、iCloud にしか無い動画、VoiceOver、写真への保存
3. 実機の結果での直し(特にチェックリストの 4・7・12・13・14)
4. **公開の前の Owner の作業**(4 章 ②)
5. 提出用のスクリーンショットを新しいビルドで撮り直す(`release/APP_STORE_LISTING.md` 9 章)、プライバシーポリシーの URL を `AppInfo.privacyPolicyURL` に入れる(今は nil で行を出さない)
6. PR の扱い: PR #17・#20・#21・#22・#23 はどれも下書きで未マージ。PR #24 は不要(閉じるかは Owner)。main へのマージは Owner の判断

## 3. 次の優先順位
1. Owner の登録を待つ間: 実機に頼らずに確かめられる範囲で品質を続ける。デザイン v4 への Owner の反応が来たら反映
2. 秘密情報が入ったら、すぐに `claude/video-autoedit-ios-testflight` へ push して TestFlight に送る(手順は `HANDOVER.md` 4 章・`IOS_APP.md`)
3. Owner に TestFlight の招待とチェックリストの要点(「最後までできた / 止まった」「字幕が出た / 出なかった」「だいたい何秒か」)を渡し、結果で直す
4. 公開の前の Owner の作業をまとめて 1 回でお願いする → 審査に提出(Owner の最後の OK の後だけ)

## 4. Owner にしかできないこと
**① いま(実機で試せるようにする)**: Apple Developer Program に個人で登録(年 99 米ドル、販売元に本名が出る)→ バンドル ID `jp.fuma.vae.aivideoedit` を登録 → App Store Connect にアプリ「Clipwrap - 撮った動画をAIで1本に」(主言語 日本語、SKU `vae-ios-001`)を作る → App Store Connect API キーを作り、GitHub の Actions の秘密情報 4 つ `ASC_KEY_ID`・`ASC_ISSUER_ID`・`ASC_KEY_P8`・`APPLE_TEAM_ID` に入れる → iPhone に TestFlight を入れる。依頼文は PR #22 の `release/OWNER_ACTIONS.md` ①(2026-12-19 に依頼済み、返事待ち)
**② 公開の前**: 問い合わせ用のメールアドレス / プライバシーポリシーとサポートのページを無料の場所(別の公開リポジトリの GitHub Pages)に公開する OK / 著作権の表示名 / App Store Connect の持ち主だけの入力(EU の事業者の申告など。案はチームが用意) / 審査への提出と公開の最後の OK

## 5. Owner の決定の記録(要点)
| 日付 | 決定 |
|---|---|
| 2026-12-06 | 端末内で処理 / 使えない映像は除外 / 評価用の動画 / クラウド環境への OSS の導入 OK |
| 2026-12-07〜12 | 評価は 1〜5 点ではなく 2 本の比較。見た素材を使い回さない。A/B の選択: sports 後・Vlog 後・縦 B・q20 Vlog B・q23 SNS B(縦いっぱいの切り抜き・顔中心) |
| 2026-12-11 | 動画は追加しない(「自分で動画を探してきてください」) |
| 2026-12-18 | チームの中で完結させる(上の 0 章) |
| 2026-12-19 | v1 は無料・課金なし・日本のみ(「全部OK」) |
| 2026-12-20 | 先にコンセプトを決める → 撮りっぱなしの日常の動画を選ぶだけでいい感じの 1 本に。「映画にしたいわけでは無い」(スタイル「シネマ」の表示は「ゆったり」に) |
| 2026-12-23 | 名前「Clipwrap」(「ClipwrapでOK」)。実機の前に問題・使い勝手・コンセプトを確かめ、画面を見たい → 画面のレビューと作り直し |
| 2026-12-25 | 「デザインが微妙だね」「全体の雰囲気」→ デザイン v4 |

## 6. フェーズ
| フェーズ | 状態 |
|---|---|
| Phase 1 品質の評価環境 | 完了 |
| Phase 2 AI 編集エンジンの強化 | 主な項目は完了(Q-03〜Q-37、PR #21)。残り: ペット・日常のスタイル(保留)、ベストシーンの人のラベルでの校正(素材なし)、有料の LLM との比較(製品には入れない。承認待ちのまま) |
| Phase 3 iOS の MVP | **コードは完了**(マイルストーン1〜4、画面の作り直し、デザイン v4)。CI で確認。実機は未確認 |
| Phase 4 総合品質検証 | **Apple Developer の登録待ち**(TestFlight の実機で) |
| Phase 5 リリース準備 | 文書は用意済み(PR #22)。Owner の ② 待ち |
| Phase 6 正式リリース | Owner の明示的な OK の後だけ |

## 7. リスク
| リスク | 対策 |
|---|---|
| 実機でしか分からない問題(字幕の音声認識・速さ・熱・HDR) | TestFlight の最初のビルドでチェックリストの 4・7・12・13・14 を先に見る |
| macOS のランナーが割り当てられず CI のジョブが取り消される | 失敗したジョブだけ再実行(`HANDOVER.md` 3 章)。重複した PR の run は取り消す |
| App Store Connect で名前が使えない | 予備「Tidyclip - 撮りためた動画をAIで1本に」(`release/APP_STORE_LISTING.md` 1 章) |
| 音を耳で聴いていない | 数値(-16 LUFS・ピーク -3 dBFS 以下)のみ確認。TestFlight で Owner に一言だけ聞く(チェックリスト 14) |

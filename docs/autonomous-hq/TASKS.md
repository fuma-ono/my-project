# TASKS

## 完了
| ID | タスク | 担当 | 証拠 |
|---|---|---|---|
| T-01 | 現状調査(PROJECT_BASELINE) | HQ | docs/autonomous-hq/PROJECT_BASELINE.md |
| T-02 | HQ 基盤(CLAUDE.md・agents 10・skills 7・rules 5・hooks・状態ファイル) | HQ | フックの単体テスト 14/14 |
| T-03 | 製品パッケージ `vae`(media / proc / render / audio / transcribe / vad / fillers / subtitles / bgm / pipeline / jobs / plans / cli) | HQ(video / audio / subtitle の役割を兼務) | pytest 63 passed + slow 1 passed |
| T-04 | ローカル Web UI と API | ui-engineer(サブエージェント) | test_web 8 passed、ui_smoke PASS(HQ が再実行) |
| T-05 | UI 担当の指摘への対応(端末ごとの重複判定、起動時の復旧、begin_render) | HQ | tests/test_jobs.py 3件追加 |
| T-06 | 実動画3本の評価(製品エンジン、medium + VAD) | qa(HQ が実行) | QUALITY_GATES.md |
| T-07 | CI(パス限定) | release-manager の役割(HQ) | .github/workflows/video-auto-edit-ci.yml。run 44861310147 成功 |
| T-10 | 長尺の合成素材で全体の時間・メモリを計測(3分・5分) | HQ(performance の役割) | QUALITY_GATES の長尺の行 |
| T-08 | 独立レビュー(4回 + 追加確認。1〜3回目はマージ不可 → 全対応、4回目・追加確認でマージ可、blocker・major 0) | vae-independent-reviewer | AGENT_LOG |
| T-09 | CI の失敗(HOME の違い)を修正し、HEAD で成功 | HQ(release の役割) | f50bb54 で 2 runs 成功 |
| T-12 | PR #6 を main に squash マージ(f497d68)、main で DEV 確認 | HQ(release の役割) | main で速いテスト 82 passed・フック 66/66・ui_smoke PASS・CLI で実動画1本の検証合格 |
| T-16 | UI の書き出し失敗表示の自動テスト(ui_smoke: 状態の応答を書き換えて #render-fail-5・#render-fail-3 の表示と文言、失敗なしで消えることを確認)と N3 の回帰テスト | HQ(qa の役割) | **完了条件を変更**: 元は「両テストが CI で成功」。ui_smoke は CI に入れていない(Node と実ブラウザが必要で重いため)ので、「ui_smoke はローカルで PASS(12枚)、test_t16_n3 は CI で成功」に変えた。N3 は修正前の server.py で失敗を確認 |
| T-17 | フックの見逃し r5-1(-not・!・-o・-name '*' の find 削除)と、PR #16 の独立レビューの m1(ルートでの名前で絞った -o・! の後片付けを止める誤検知)・m2(**・?*・[!.]*・./*・-execdir の見逃し) | HQ(qa の役割) | フックのテスト 85/85。修正前のフックで新しいケースが失敗することを確認。再確認の r6-1(括弧の中の -o・括弧ごとの否定)と -exec /bin/rm も対応 |

## 進行中
| ID | タスク | 担当 | 完了条件 |
|---|---|---|---|
| — | (なし。未着手の上から順に進める) | | |

## 最優先: AI 編集エンジン(複数動画 → 最高の1本)の品質検証(2026-11-21 のコンセプト・開発方針。HIGHLIGHT_ENGINE.md)
| ID | タスク | 担当 | 状態 |
|---|---|---|---|
| T-30 | 技術構成の検討と無料・ローカルの PoC(CLIP・顔・画質・音声 → 規則による構成 → 拍に合わせた書き出し → 評価シート) | HQ | 完了(合成素材で機能を確認、単体テスト 7件) |
| T-31 | 実動画 20本前後での品質検証(人の評価) | HQ + オーナー | **BLOCKER: 実動画の素材が必要** |
| T-32 | LLM による構成判断・画像理解を加えた版との比較 | HQ | **承認待ち(有料 API)** |
| T-33 | BGM の音源の決定(PoC は自動生成) | オーナー | **判断待ち** |
| T-34 | 完成後の簡単な指示による再編集(もっとテンポよく・短く・音楽を変えて)を EDL の作り直しで実現 | HQ | 未着手(T-31 の後) |
| T-35 | 声の追加(録音 → BGM の自動調整 → 字幕) | HQ | 未着手(iOS 側の録音は B-7) |

## 料金仕様 v1(2026-11-21 受領)
| ID | タスク | 担当 | 状態 |
|---|---|---|---|
| T-20 | 処理原価の確認と設計(PRICING_DESIGN.md) | HQ | 完了 |
| T-21 | サーバー側の利用枠管理(SQLite、予約・消費・返却、冪等キー、原価) | HQ | 完了(テスト済み) |
| T-22 | エンジン側(解像度の上限、AI 再編集の版と文字起こし・音声の再利用、複数動画の結合、優先処理、キャンセル) | HQ | 完了(テスト済み) |
| T-23 | App Store 購読の検証(JWS・通知 V2・復元・解約・返金・二重登録防止) | 課金担当(general-purpose) | 完了(テスト用の証明書で 41 件) |
| T-24 | Web の画面(マイページ・事前案内・アップグレード・コンセプト・再編集・版・キャンセル・複数動画) | vae-ui-engineer | 進行中 |
| T-25 | 独立レビュー → 修正 → PR → CI → マージ(DEV まで) | independent-reviewer / release | 未着手 |
| T-26 | iOS アプリのプラン表示・StoreKit 2 の購入と復元・実機での検証 | (iOS) | **BLOCKER B-7・B-8** |

## 未着手(優先順)
| ID | タスク | 担当 | 完了条件 |
|---|---|---|---|
| T-14 | 音声処理を区間ごとに分けてメモリを一定にする(長尺対応) | audio-engineer | 1時間相当の合成素材で Python のメモリが 1GB 未満 |
| T-15 | 音声処理の高速化(ラウドネス計測の回数を減らす、BGM の事前生成) | performance-reviewer | 5分で音声処理 60秒未満 |
| T-11 | 文字起こしの誤りへの対策(初期プロンプトによる語の登録を UI から指定) | audio-engineer | 実動画で誤り箇所が減ることを確認 |
| T-13 | オーナーの試聴結果の反映(BGM の大きさ等の既定値) | HQ | オーナーの評価シート |


## 2026-11-22 品質評価(最優先: AI 編集品質の向上)
| ID | 内容 | 状態 | 証拠 |
|---|---|---|---|
| Q-01 | 評価環境(`vae/quality.py`、`tools/quality_eval.py`、`eval/`、`QUALITY_EVAL.md`) | ✅ | tests/test_quality.py 12 件、CI 成功 |
| Q-02 | 初回測定(SYN-1・REAL-1/2/3)、再現性の確認 | ✅ | QUALITY_REPORT_2026-11-22.md(解析からやり直した 2 回で、採用区間・字幕・スコア・出力の映像と音声のハッシュが一致) |
| Q-03 | **使えない素材の除外**(絶対的な使用可否) | ✅ 実装・単体テスト済み(2026-12-06、Owner 承認)。実動画での再測定は B-13 と素材待ち | 新しいテスト 3 件 |
| Q-04 | 文の途中のカットを直す(ASR の文の区切りに合わせる) | ✅ 実装・単体テスト済み(2026-12-06、`claude/video-autoedit-q04-sentence-cuts`)。実動画・SYN-1 での再測定は、この環境に依存パッケージと素材が入ってから | 修正前: SYN 2 / REAL-3 3。新しいテスト 4 件(修正前のコードで 2 件が失敗することを確認) |
| Q-05 | 暗い映像の露出補正 | ✅ 実装・テスト済み(2026-12-06、区間ごとのガンマ補正)。画が荒れないかの目視は実動画待ち | 新しいテスト 2 件(合成の暗い映像で平均の明るさが上がる) |
| Q-06 | 良好な実動画の追加(利用許諾の確認が前提) | ⏳ Owner(Coverr の回答待ち等) | 良好な実動画が 1 本 |
| Q-07 | 人の評価(rating_sheet)の記入 | ⏳ Owner | QUALITY_REPORT §7 |

## 2026-12-06 Owner の基本指示書(開発統括 HQ)を受領
全体計画は `ROADMAP.md`。Owner の判断事項は ROADMAP §7。
| ID | 内容 | 状態 |
|---|---|---|
| R-01 | 処理場所の決定 | ✅ 端末内(Owner、2026-12-06) |
| R-02 | クラウド開発環境への依存パッケージの導入 | ✅ 導入済み・速いテスト通過。モデルの取得は B-13 で止まっている |
| R-03 | 目的別の編集スタイル(Vlog / SNS / シネマ / ペット・日常) | 未着手(Phase 2-5) |
| R-04 | 役割の追加: ios-engineer・rights-reviewer | 未着手 |

## 2026-12-06 追加
- [~] Q-06 場面の分類に「スポーツ・イベント」を足す(ゴルフ・モトクロスが「室内」に、パラグライダーが選ばれない。UGC-SPORT)
  → 実装済み(QUALITY_REPORT §Q-06)。公式の物差しでは悪化に見えるため、Owner が前後の動画を見て判断するまで main に入れない
- [ ] Q-07 評価の物差し quality.is_unusable の「動きが大きい = 使えない」を見直す(人の評価と照らしてから)。
  Q-06 の判断の前提。参考の再採点(動き大かつぼやけ、を使えないとする)は QUALITY_REPORT §Q-06
- [ ] R-05 アプリの書き出し(pipeline・highlight_poc)でも `reazon` を選べるようにする(今は quality_eval だけ)

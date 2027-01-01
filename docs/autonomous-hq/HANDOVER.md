# HANDOVER — 次のセッションはここから

最終更新: 2027-01-02(PM)。2026-12-27 より後のことは `ROADMAP.md` の「最新」の節

**いまの状態(1 行)**: iOS アプリ「Clipwrap - 撮った動画をAIで1本に」はコードとして完成し、GitHub の macOS の CI ですべて成功(見た目は Owner が描いた原画。デザイン v4 は置き換え済み)。**Owner の Apple Developer の登録と秘密情報 4 つの登録を待っている**。登録されたら TestFlight に送って実機で確かめる。全体の計画は `ROADMAP.md`、iOS の詳細は `IOS_APP.md`(iOS の正)。

## 1. 最初にやること
1. このファイル → `ROADMAP.md` → `IOS_APP.md` の最初の 20 行と「実機でしか確かめられないこと」「オーナーにしかできないこと」を読む
2. 作業の場所を確かめる: `git status -sb` / `git log --oneline -5`。**`git fetch origin`(全ブランチ)は使わない**(前にディスクが一杯になった。B-5)。要るブランチだけ `git fetch origin <ブランチ名>`
3. エンジン(Python)を動かすとき: `cd personal-side-projects/video-auto-edit && make setup && make test`(Python の環境 `/tmp/vedit-poc/.venv` はコンテナが変わると消える)
4. 役割のエージェント(`.claude/agents/`)を名前で呼べるか試す。呼べなければ general-purpose に役割ファイルを読ませる

## 2. ブランチ・PR・作業の場所
| PR | ブランチ | 中身 | base | head |
|---|---|---|---|---|
| #23 | `claude/video-autoedit-ios-app` | **iOS アプリ**(`personal-side-projects/video-auto-edit/ios/`)と CI。HQ の文書の最新はここ | main | 3f175b3 |
| #21 | `claude/video-autoedit-q06-sports` | エンジン(Python)の最新(Q-25〜Q-37)。`TASKS.md`・`ENGINE_PORTING_SPEC.md`・`QUALITY_REPORT_*` の最新はここ | #20 | 4f36c92 |
| #20 | `claude/video-autoedit-q04-sentence-cuts` | Q-03〜Q-05 | #17 | — |
| #17 | `claude/video-autoedit-pricing-v1` | サーバー側の料金・利用枠(v1 は無料なので製品では使わない) | main | — |
| #22 | `claude/video-autoedit-release-prep` | 公開の準備の文書 `docs/autonomous-hq/release/`(掲載情報・審査・プライバシー・規約・`OWNER_ACTIONS.md`・ページの本文 `pages/`) | main | a01a666 |
| #24 | `claude/video-autoedit-ios-testflight-dispatch` | 不要(TestFlight は push で動くようにした)。閉じるかは Owner | main | — |

- すべて下書き・未マージ。**main へのマージはしない**(Owner の判断)
- iOS のブランチはエンジンの Q-24(daf08f6)の時点から分かれた。それより後のエンジンの変更(Q-25〜Q-37)は PR #21 にあり、iOS には Swift で同じ値を移植してある(`IOS_APP.md`)。そのため iOS のブランチの `TASKS.md` は Q-24 までで古い。エンジンの課題は PR #21 の `TASKS.md` を見る
- 専用のブランチ: `claude/video-autoedit-ios-testflight`(push すると TestFlight に送る。まだ無い)、`claude/video-autoedit-ios-screens`(CI がスクリーンショットだけを置く。毎回 1 コミットに置き換え。コードは無い)
- このセッションの作業の場所(コンテナが変わると無い): `/home/claude/wt-ios`(#23)、`/home/claude/my-project`(#21)、`/home/claude/wt-release`(#22)。無ければ `git worktree add` で作り直す

## 3. CI(GitHub Actions)と注意
| ワークフロー | 動くとき | 中身 |
|---|---|---|
| `video-auto-edit-ios` | `claude/video-autoedit-**` への push で iOS のファイルが変わったとき(testflight・screens のブランチは除く)、PR、手動 | macos-15、Xcode 26.3・XcodeGen 2.49.1 に固定。ジョブ: VAECore `swift test` / App の build + test・実機向けビルド・strict concurrency / screenshots(push のときだけ。画像を `claude/video-autoedit-ios-screens` に置く) |
| `video-auto-edit-ci` | VAE のパスが変わったとき | エンジンの速いテスト(Linux) |
| `video-auto-edit-ios-testflight` | `claude/video-autoedit-ios-testflight` への push だけ(PR では動かない) | 秘密情報 4 つを確かめ、無ければ止まる → Release で archive・署名 → App Store Connect に送る |

- **gh は REST(`gh api`)だけが使える**(`gh pr`・`gh run` などは動かないものとして扱う)。例:
  - run の一覧: `gh api "repos/fuma-ono/my-project/actions/runs?branch=claude/video-autoedit-ios-app&per_page=5" --jq '.workflow_runs[] | "\(.id) \(.name) \(.event) \(.head_sha[0:7]) \(.status) \(.conclusion)"'`
  - 取り消し: `gh api -X POST repos/fuma-ono/my-project/actions/runs/<id>/cancel`
  - 失敗・取り消しのジョブだけやり直す: `gh api -X POST repos/fuma-ono/my-project/actions/runs/<id>/rerun-failed-jobs`
  - ログ: `gh api repos/fuma-ono/my-project/actions/runs/<id>/jobs` → `gh api repos/fuma-ono/my-project/actions/jobs/<job_id>/logs`
- **macOS のランナーがよく割り当てられない**: 待っている間に約 15 分でジョブが取り消される(他の事業の macOS のジョブと取り合う)。取り消しは失敗ではない → `rerun-failed-jobs` で再実行(数回かかることがある)
- **push と PR の 2 つの run が重なる**: PR は iOS のファイルを含むので、文書だけの push でも PR の run(`video-auto-edit-ios`・`video-auto-edit-ci`)が動く。文書だけのときは PR の run を取り消す。コードのときも PR の run を取り消し、push の run を先に通す
- 遅いランナーでは App のテストが 1 テスト 4 分の上限に近い(8995dce で速くした。`IOS_APP.md`「遅い App のテストを速く」)。落ちたら同じコミットで再実行し、時間を見る
- スクリーンショットの取り出し(成果物はこの環境から開けない): `gh api "repos/fuma-ono/my-project/git/trees/claude/video-autoedit-ios-screens?recursive=1"` → `gh api repos/fuma-ono/my-project/git/blobs/<sha>`(base64)。画面の確認用の画像は共有フォルダ `/mnt/project-files/vae-eval/screens-v4/`(README.md 付き、37 枚)

## 4. Owner の作業の待ち(ここに無いことはチームで進める)
**① いま**: Apple Developer Program の登録(年 99 米ドル)、バンドル ID `jp.fuma.vae.aivideoedit`、App Store Connect のアプリ「Clipwrap - 撮った動画をAIで1本に」、App Store Connect API キー → GitHub の秘密情報 `ASC_KEY_ID`・`ASC_ISSUER_ID`・`ASC_KEY_P8`・`APPLE_TEAM_ID`。依頼文は PR #22 の `release/OWNER_ACTIONS.md` ①(2026-12-19 に依頼、返事待ち)
- 登録されたら: 名前だけ確かめる `gh api repos/fuma-ono/my-project/actions/secrets --jq '.secrets[].name'`(403 なら Owner の返事と TestFlight の最初の確認の結果で判断)→ `git push origin claude/video-autoedit-ios-app:claude/video-autoedit-ios-testflight` → run を見る → TestFlight で Owner を内部テスターに入れ、チェックリストを渡す。詳しくは `IOS_APP.md`「秘密情報が登録されたら PM がすること」
**② 公開の前**: 問い合わせ用のメールアドレス、プライバシーポリシーとサポートのページの公開の OK、著作権の表示名、App Store Connect の持ち主だけの入力、提出と公開の最後の OK
- デザイン v4 への Owner の反応(2026-12-25 に画面を送った)は未着。急ぎではない

## 5. 守ること(リポジトリの CLAUDE.md と Owner の決定から)
- **人間の承認が要るのは 3 つだけ**: 本番への公開・リリース / 課金が発生する操作 / 有料サービス・有料 API。直前で止め、費用・影響・必要性・無料の代わりを報告する。外部への送信・取り消せない削除も Owner に聞く
- VAE 以外の事業のファイルを変えない(bgm-pipeline は読むだけ)
- **リポジトリは公開**。ユーザーの動画・音声、秘密情報(.p8・鍵・個人のメールアドレス)を Git に入れない・チャットに貼らない。ユーザーの動画素材を消さない
- 実行していないテストを成功と書かない。聴いていない音を「問題なし」と書かない。実機で動かしていないものは「未確認」と書く
- main・master に強制 push しない。`claude/video-autoedit-ios-testflight` だけは送信の合図のブランチなので、断られたら `--force` 可
- v1 は無料・課金なし・日本のみ。StoreKit・有料・Pro を思わせる言葉は入れない(テストで確認している)
- 有料 API・外部サービスは製品に入れない(すべて端末内)。動画を外部に送らない
- この環境のネットワークは huggingface.co・Dropbox のダウンロード・Wikimedia・YouTube などを拒否する(B-13)。Owner の環境の設定にネットワークの項目は無いので、設定の変更を提案しない。モデルは GitHub の公式配布から

## 6. 重要な場所
- 製品: `personal-side-projects/video-auto-edit/`(CLAUDE.md・Makefile)、iOS は `ios/`(`project.yml`、`.xcodeproj` は CI で生成)
- 確認用の出力(Git の対象外): `video-eval-output/`、`/home/claude/evalout/`(コンテナが変わると消える)
- デザイン v4 の仕様: `/mnt/project-files/vae-eval/design-v4/DESIGN_SPEC.md`(見本・アイコンの原図も同じフォルダ)

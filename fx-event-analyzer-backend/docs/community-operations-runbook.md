# 『みんなの分析』運営の手順書(日次の確認・通報・停止・保全・事故・バックアップ)

タスク O1。既定の前提つき(`phase1_implementation_plan.txt` の O1 行): A1 = 代行者 1 人を置く(オーナー決定 2026-12-02)、A2 = 招待制ベータ 20 → 50 → 100 人・確認 15〜60 分/日、K6 = 通報の自動制限のしきい値 3 人。A1・A2・K6 が変わったら、本書の該当の数値を差し替える。

関連文書(重複させない。本書はこれらを参照する)
- `docs/community-admin-runbook.md`(B11): 代行者のトークンの発行・失効、`ADMIN_API_KEY_OWNER` のローテーション、漏えい時の最小手順、監査ログの仕組み。
- `docs/community-ops-queries.sql`: 日次・週次の確認に使う読み取り専用の SQL(本書では「クエリ N」と書く)。
- `docs/community-ops-checklists.md`: ベータ 1〜2 週目の開始チェックリスト・拡大の基準・承認の関門(G1〜G4)の注意書き。

出典の記法: 「設計 B.5」= `design_v2_data.txt` の B.5、「E.2b」= 同 E.2b、「admin_design 6.5」= `admin_design.txt` の 6.5、「A1A2 1.5」= `operations_A1_A2.txt` の 1.5。数値は出典のあるものだけを書く。出典がないものは「(未定)」とし、オーナーが決める。

本書は運営の手順であり、法的な結論は書かない。法的な判断は弁護士(連絡先の節)。

## 0 前提・道具・やってはいけないこと

- 道具(無料。設計 E.3): ① Supabase の SQL Editor(**オーナーだけ**)で `community-ops-queries.sql` の SELECT を実行する、② `/admin/community/*` を curl で呼ぶ(オーナーと代行者)。
- 認証ヘッダー(B11): オーナー = `X-Admin-Api-Key: <ADMIN_API_KEY_OWNER>`、代行者 = `X-Community-Admin-Token: cadm_...`(`Authorization` は使わない)。両方を一緒に送らない(オーナーのヘッダーがあればそれだけで判定される)。
- 以降の curl の例は、`$API` = API のベース URL、`$KEY` = オーナーの秘密(代行者は `-H "X-Community-Admin-Token: $TOKEN"` に置き換える)とする。秘密はシェルの履歴・チャット・ログに残さない(環境変数に入れて使い、使い終わったら unset する)。
- 代行者に渡さない(admin_design 0 章・3.3): Supabase の Developer ロール、service_role / secret key、個人アクセストークン(PAT)、`ADMIN_API_KEY_OWNER` / `_NEXT`、`ADMIN_TOKEN_PEPPER`。代行者は SQL Editor を使わない。代行者が見るのは `GET /admin/community/reports`・`/held`・`/audit-log` の応答だけ。
- 物理削除の経路はない。対応は状態の変更(非表示・削除扱い(`removed`)・復元)で、すべて `moderation_actions` に残る(追記専用)。
- 判断に迷う投稿は、削除でなく**一時非表示(`hide`。復元できる)**にして、オーナーの判断を待つ(A1A2 1.5)。
- 本文には個人情報(本文中の氏名・連絡先など)がありうる。画面共有・スクリーンショット・転記をしない。守秘の取り決め(委託・守秘)は法務の未確認事項(admin_design 3.3・9 章)。

### 0.1 操作の API(`/admin/community/*`。B5・B11 で実装済み。経路と本文は `src/routes/communityAdmin.ts` で確認した)

| 目的 | 経路 | 備考 |
| --- | --- | --- |
| open の通報の一覧(対象の本文・投稿者の履歴つき) | `GET /admin/community/reports?limit=&offset=` | 代行者が読むと `admin_access_log` に 1 行残る |
| 保留中の投稿・コメントの一覧 | `GET /admin/community/held` | 同上 |
| 対応(hide / remove / restore / approve / dismiss_report / warn / mute / suspend / ban) | `POST /admin/community/actions` | 本文は 0.2 |
| キルスイッチの確認・変更 | `GET` / `POST /admin/community/kill-switch` `{"write_mode": "..."}` | 停止は代行者も可。再開(`open`)はオーナーだけ |
| トークンの発行・一覧・失効(オーナーだけ) | `POST` / `GET /admin/community/tokens`、`DELETE /admin/community/tokens/:id` | 詳細は `community-admin-runbook.md` |
| 監査ログ | `GET /admin/community/audit-log` | オーナー = 全部、代行者 = 自分の分だけ |
| 許可リスト(GET / POST / DELETE) | `/admin/community/allowlist`(設計 A1A2 1.2・1.4 の名称) | **オーナーだけ**(オーナー鍵。代行者のトークンでは使えない=401。2026-12-03 のオーナー決定)。経路は W6(B10b)で入る。それまでは未実装 |

### 0.2 `POST /admin/community/actions` の本文(`src/schemas/communityModeration.ts`)

```json
{ "action": "hide", "target_type": "post", "target_id": "<uuid>", "report_id": "<uuid(任意)>",
  "duration_days": 7, "reason_code": "spam", "note": "<任意。300 字以内。個人情報を書かない>" }
```

- `action`: `hide` / `remove` / `restore` / `approve` / `dismiss_report` / `warn` / `mute` / `suspend` / `ban`。`target_type`: `post` / `comment` / `user`(`dismiss_report` は `report_id` を使う)。
- `reason_code`(`spam` / `harassment` / `solicitation_fraud` / `personal_info` / `inappropriate` / `other`)は、`hide` / `remove` / `warn` / `mute` / `suspend` / `ban` で必須(なければ 422 `REASON_REQUIRED`)。`restore` / `approve` は不要。
- `duration_days`: `mute` / `suspend` だけ。代行者は 1〜7 が必須(なければ 422、8 以上は 422)。オーナーは省略できる(期限なし)。
- 不可能な状態の遷移は 409 `INVALID_TRANSITION`、対象が不明なら 404。権限のない操作は 403。代行者の一時制限は 10 回/時(超えると 429)。
- 応答の `notice_sent` が `false` のとき、対応は成功しているが投稿者へのお知らせの作成に失敗している(B5)。ログで確認し、オーナーに連絡する。

## 1 日次の確認(1 日 1〜2 回、各 15〜30 分。計 15〜60 分/日。設計 E.2a)

計画値の根拠: 計算値は平常 約 2〜8 分/日、立ち上げ期(最初の 1〜2 週)約 4〜47 分/日。これにツールを開く・調べる・記録する 5 分程度(1 回)を足したもの(E.2a)。立ち上げ期の通報は平常の 3〜10 倍(E.1)。

実行する人: オーナー。オーナーが 24 時間以上確認できない見込みのとき(目安の数値は設計になく、UX の仮案。オーナーが決める。A1A2 1.1)は代行者に引き継ぐ。

順序(優先順位は A1A2 1.5 に従う): ① 重大案件 → ② 自動で「通報確認中」(`restricted`)になった投稿 → ③ 保留 → ④ 新着の抜き打ち。

| # | 確認する項目 | 方法 | 見るもの・対応 |
| --- | --- | --- | --- |
| 1 | 書き込みの状態 | クエリ 7(または `GET /admin/community/kill-switch`) | `write_mode` が `open` か。意図しない `paused_*` なら理由を確認(2 章・4.3 章) |
| 2 | 通報のキュー(未処理) | クエリ 2・`GET /admin/community/reports` | 古い順に処理(2 章)。重大な理由(`personal_info`・`solicitation_fraud`)は最初に |
| 3 | 保留中の投稿・コメント | クエリ 3・`GET /admin/community/held` | 保留はフィルタ該当のみ(B5。新規の最初の N 件の一律保留はない)。承認(`approve`)か非表示(`hide`)。最長の待ち時間を確認 |
| 4 | 制限中の利用者・期限 | クエリ 5 | 今日期限が切れる者の確認。`muted` / `suspended` の期限は読み取り時に自動で解除される(B11)。期限なし(`restricted_until` が空)はオーナーが付けたもの |
| 5 | お知らせの滞留 | クエリ 6 | 未読の `moderation_notices`(投稿者への定型のお知らせ)の件数・古さ。作成失敗(応答の `notice_sent: false`)はログと突き合わせる |
| 6 | レート制限・濫用の兆候 | クエリ 10 | 通報の上限(1 日 20 件)に近い通報者、短時間の連投、フィルタの保留・自動制限の急増 |
| 7 | 新着の抜き打ち | 新着の投稿・コメントを最大 24 件(設計 E.2 の式)読む | 判断に迷えば `hide`。ルール違反は 2 章へ |
| 8 | 許可リストの変更の依頼 | 問い合わせの窓口・アプリ内の「ユーザー ID」の連絡 | 5 章 |
| 9 | 問い合わせ・異議(appeal) | サポートの窓口(既存) | 14 日以内に回答(設計 B.5)。復元した場合は `restore` を実行(記録が残る) |
| 10 | 自分の記録 | 確認時間・件数・重大案件の有無を、運営の記録(下)に 1 行 | 拡大の判断の根拠(`community-ops-checklists.md` 2 章) |

運営の記録(日次 1 行。型だけ。保存場所はオーナーが決める): 日付 / 確認者(OWNER・DELEGATE) / 所要分 / 未処理の通報の件数・最古の経過 / 保留の件数・最古の経過 / 重大案件(有・無) / 事故(有・無) / 引き継ぎのメモ。

引き継ぎのノート(A1A2 1.5。代行者に渡すとき・受け取るとき毎回): 未処理の通報の件数、保留の件数、許可リストの変更、既知のスパムのパターン、直近の重大案件、対応した投稿の記録の場所。

### 1.1 目標時間(SLA)の扱い(設計 B.5)

- 通報の確認の**目標**は 24 時間(重大な理由は優先)。**利用者には約束しない**。公表の表現は「できる限り速やかに」。Apple の要件は「適時の対応」で、数値の規定はない(A1A2 1.1)。一人運営では約束しすぎない。
- 異議の申し立ては、サポートの窓口で受け付け、14 日以内に回答する(設計 B.5)。
- 通報者への結果の通知はしない(UI の「通報の結果は個別にはお知らせしません」と一致。設計 B.5)。
- 文面・画面に時間を書かない(K6)。「24 時間」は内部の目標であり、文言に出さない。

### 1.2 設計と実装の差(要注意)

設計 B.5 は「『個人情報の掲載』『投資の勧誘・詐欺の疑い』は 1 人の通報で保留(運営がすぐ見る)」としているが、B5 の実装は、すべての理由で「異なる通報者 3 人」(`AUTO_RESTRICT_THRESHOLD = 3`。K6)で自動制限する(`src/domain/communityModeration.ts`)。したがって重大な理由は、**1 件でも日次の確認で最初に読み、必要なら手動で `hide` する**(クエリ 2 は重大な理由を先に並べる)。この差の扱い(実装を設計に合わせるか)はオーナーの決定事項(O1 報告)。

## 2 通報の確認の手順

1. `GET /admin/community/reports`(または クエリ 2)で、open の通報を古い順・重大な理由を先に並べる。応答には対象の本文・投稿者の仮名の ID・表示名・過去の対応の件数(`author_prior_actions`)が入る。メール・認証の識別子・IP は返らない。
2. 対象の本文とガイドラインを照らして判断する。判断に迷えば `hide`(一時非表示)にしてオーナーの判断を待つ。
3. 結果ごとの操作:
   - 問題なし: `dismiss_report`(`report_id` を指定)。
   - 違反あり(投稿・コメント): `hide`(`reason_code` 必須。復元できる)。重大・悪質は、オーナーが `remove`(代行者は 403)。
   - 利用者への警告: `warn`(定型のお知らせ。`reason_code` 必須)。
   - 繰り返し違反: 警告 → 7 日の一時制限 → 停止 → 永久停止の順で段階を上げる。「90 日間に 3 回の対応で段階を上げる」「重大(個人情報・詐欺・脅迫)は即停止」(設計 B.5)。代行者は一時制限(最長 7 日)まで。永久停止はオーナーだけ。
4. 対応後、投稿者に定型のお知らせが出る(B5。自動制限・復帰・通報者へは出ない)。応答の `notice_sent` を確認する。
5. 重大案件(個人情報の掲載・詐欺・脅迫。1 件 10〜30 分。設計 E.1)は、先に `hide` して、オーナーに連絡する(代行者の場合)。権利侵害の申告・開示請求・削除請求の形で来たものは 6 章。
6. 通報が自動制限(`restricted` = 画面上「通報確認中」)になっていた場合も、同じく確認して `restore`(戻す)または `hide` / `remove` にする。

## 3 非表示・復元・停止・停止解除の手順

3.1 投稿・コメントの非表示 / 復元

```bash
# 非表示(代行者もできる)
curl -sS -X POST "$API/admin/community/actions" -H "X-Admin-Api-Key: $KEY" -H "Content-Type: application/json" \
  -d '{"action":"hide","target_type":"post","target_id":"<post uuid>","report_id":"<report uuid>","reason_code":"spam"}'
# 復元(hidden / restricted / removed -> published。代行者は removed の復元は不可)
curl -sS -X POST "$API/admin/community/actions" -H "X-Admin-Api-Key: $KEY" -H "Content-Type: application/json" \
  -d '{"action":"restore","target_type":"post","target_id":"<post uuid>"}'
```

- 状態の遷移(B5 の SQL): `hide`: published / held / restricted → hidden。`restore`: hidden / restricted / removed → published。`approve`: held → published。`remove`: published / held / restricted / hidden → removed(オーナーだけ)。
- 復元・異議への対応も記録が残る。復元したら、必要なら投稿者に連絡(サポートの窓口)。

3.2 利用者の一時制限(suspend / mute)と解除

```bash
curl -sS -X POST "$API/admin/community/actions" -H "X-Admin-Api-Key: $KEY" -H "Content-Type: application/json" \
  -d '{"action":"suspend","target_type":"user","target_id":"<community_authors.id>","duration_days":7,"reason_code":"harassment"}'
# 解除(利用者の復帰。お知らせは出ない)
curl -sS -X POST "$API/admin/community/actions" -H "X-Admin-Api-Key: $KEY" -H "Content-Type: application/json" \
  -d '{"action":"restore","target_type":"user","target_id":"<community_authors.id>"}'
```

- `target_id` は `community_authors.id`(仮名の ID。`profiles.id` ではない)。一時制限は 1〜7 日(代行者)。期限が過ぎれば読み取り時に自動で解除され、記録が残る(B11)。代行者は永久停止(`ban`)・期限なし・8 日以上の制限ができない(SQL 側でも拒否)。
- 一時制限中の書き込みは 403(`details.reason = ACCOUNT_RESTRICTED`。admin_design 6.2)。閲覧・通報・ブロックは使える。
- `ban`(永久停止)はオーナーだけ。重大(個人情報・詐欺・脅迫)の即停止は、代行者は 7 日以内の一時制限で止めてオーナーに連絡する(admin_design 5 章 案 A)。

3.3 キルスイッチ(書き込みの全体停止)

- 値: `open` / `paused_posts` / `paused_comments` / `paused_all`。止まるのは `post.create` / `post.edit` / `comment.create` だけ。閲覧・いいね・保存・削除・通報・ブロック・`/admin` は止まらない(B5)。反映は他のインスタンスで最長 5 秒(キャッシュ。B5 K-8)。
- **停止(代行者もできる)**:

```bash
curl -sS -X POST "$API/admin/community/kill-switch" -H "X-Community-Admin-Token: $TOKEN" -H "Content-Type: application/json" \
  -d '{"write_mode":"paused_all"}'
```

- **再開(`open` に戻す)はオーナーだけ**(代行者は 403)。再開前に、止めた理由(事故・スパムの波・秘密の漏えいの疑い)が解消したかを確認し、4 章の記録を書く。

```bash
curl -sS -X POST "$API/admin/community/kill-switch" -H "X-Admin-Api-Key: $KEY" -H "Content-Type: application/json" \
  -d '{"write_mode":"open"}'
```

- 停止・再開は `moderation_actions` に `kill_switch`(誰が・前後の値)で残る。確認はクエリ 7・9。
- **停止・再開のたびに、運営の記録に次を書く(必須。2026-12-07 のオーナー判断で B11 項目 8 は A=キルスイッチに理由コードを持たせないため、「なぜ」はこの記録でだけ残る)**: 日時、操作者(オーナー / 代行者)、前後の `write_mode`、理由(事故・スパムの波・秘密の漏えいの疑い・試験など。自由文。個人情報は書かない)、クエリ 7 の該当行(`moderation_actions` の `kill_switch` の行の `request_id` など)。代行者が止めたときは、同日中にオーナーへ連絡する。
- `COMMUNITY_WRITE_ENABLED=false` で止めたときは DB に記録が残らない。日時、理由、変更した人を運営の記録に必ず書く。
- 最後の手段: Render の環境変数 `COMMUNITY_WRITE_ENABLED=false`(再起動が必要。DB の値に関わらず `paused_all` になる)。DB が使えないときだけ。
- 停止中の利用者への案内文は【仮・法務確認中】(A1A2 1.6): 「投稿・コメントは、現在、お休みしています。閲覧・投票・いいね・保存はご利用いただけます。」再開の約束を含めない。

## 4 事故(インシデント)への対応

4.1 種類と最初の動き

| 事象 | 最初の動き |
| --- | --- |
| 個人情報の誤公開・重大案件(脅迫・詐欺) | 対象を `hide` → 証拠の保全(6 章)→ オーナー → 必要なら弁護士(admin_design 6.4)。範囲が広いならキルスイッチで停止 |
| スパムの波 | キルスイッチ(`paused_posts` / `paused_all`)→ 該当の投稿を `hide` → NG ワードを追加(代行者は追加のみ可。経路は設計 2 章。B11 にはない)→ 再開はオーナー |
| 管理用の秘密の漏えいの疑い | 4.2 |
| サービスの障害 | HQ(技術)へ(A1A2 1.5) |

4.2 管理用の秘密の漏えいが疑われるとき(admin_design 6.5。詳細な操作は `community-admin-runbook.md` 3・4 章)

1. キルスイッチで書き込みを止める(`paused_all`)。
2. 原因を先に直す(ログ・環境変数・チャット・リポジトリに秘密が残っていないか)。ローテーションより先(公式の注意)。
3. オーナー用の秘密を `ADMIN_API_KEY_OWNER_NEXT` で差し替える(切り替え中は旧・新の両方が有効)。
4. 代行者のトークンを失効する(`DELETE /admin/community/tokens/:id`、または全件失効の SQL(`community-admin-runbook.md` 4 章))。必要な人にだけ再発行(同時に有効なのは 1 件)。
5. 監査ログ(クエリ 9。最後に正常と分かっている時点以降)と `admin_access_log` を確認。不審な操作は復元して記録を残す。
6. Supabase の secret key の漏えいが疑われるとき: 新しい key を作成 → サーバーの環境変数を差し替え → 旧 key を削除(取り消せない)。旧 service_role を廃止すると anon と service_role の両方が無効になるので、影響範囲(アプリ・CI・ジョブ)を先に確認する(admin_design 6.5)。
7. 個人情報の漏えいが疑われる場合の通知・報告の要否は、弁護士に相談する(法的な判断はしない)。
8. 再開はオーナーだけ。インシデントのメモ(4.3)を書く。

4.3 インシデントのメモ(admin_design 6.3): 発生日時 / 検知の経路 / 影響(投稿・利用者の範囲)/ 対応(停止・非表示・通知)/ 原因 / 再発防止。記録は `moderation_actions` にも残る(個人情報をメモに書かない)。

## 5 許可リストの運用(招待制ベータ。方式 c)

- 許可リスト = `community_beta_members`(`user_id` = `profiles.id`、`added_by`、`note`、`created_at`)。許可リストは**書き込みだけ**を制御し、閲覧は制限しない。退会すると消える(設計 B1)。
- 追加・削除は `/admin/community/allowlist`(GET / POST / DELETE。**1 件ずつ**。一括取り込みなし)で行う。この経路は W6(B10b)で入る。**オーナーだけが使える**(オーナー鍵。代行者のトークンでは 401。2026-12-03 のオーナー決定)。履歴は `moderation_actions`(`target_type = 'beta_member'`、`action` は `allowlist_add` / `allowlist_remove`)で読む。経路が入るまでは、オーナーが決めた手順で行う(未定)。
- `note` に氏名・メールを書かない(例: 「招待 #12」)。
- **Apple の「メールを隠す」の利用者**: メールアドレスでは特定できない。アプリ内に表示される「ユーザー ID」を連絡してもらい、そのユーザー ID(= `profiles.id`)で登録する(設計 E.4 方式 c。A1A2 1.2)。依頼を受けたら、連絡してきた人と ID が同じ本人かを、別の経路(招待時にこちらから案内した連絡先)で確認してから登録する(確認方法の詳細は未定)。
- 人数の段階: 20 → 50 → 100(拡大の基準は `community-ops-checklists.md` 2 章)。人数の確認はクエリ 8。拡大を止める・戻す場合は、許可リストから外して戻す(A1A2 2.3)。
- 代行者は追加・削除ができない(オーナー専用。2026-12-03 のオーナー決定 A 案)。スコープ `allowlist:edit` の定義は B11 のコードに残るが、許可リストの route はこのスコープを使わない。代行者が必要なときは、オーナーに依頼する。

## 6 法的請求・権利侵害の申告の保全(運営の部分だけ。法的な結論は書かない)

対象: 削除請求・著作権・名誉毀損の申告・開示請求など(設計 B.5「削除請求・開示請求の証跡」)。

1. 受付: サポートの窓口(既存)。受付の日時・申告者の連絡先・対象(投稿・コメントの ID)・申告の内容を、運営の記録に残す。投稿の本文を、申告の書面の中の引用以上に転記しない。
2. 先に弁護士へ(エスカレーション。A1A2 1.5・admin_design 6.4)。代行者は、受け付けた事実と対象 ID をオーナーに連絡するだけで、判断・返答をしない。
3. **保全する物**(設計 B.5): 運営の対応の記録(`moderation_actions`)と、対応した投稿の写し(本文・ハッシュ・時刻)。クエリ 12 が、1 つの対象について、本文・編集履歴・通報・運営の対応・SHA-256 ハッシュを出す。結果を、アクセスを絞った保管場所に書き出す(保管場所はオーナーが決める。Box など。個人情報を含むので共有範囲を絞る)。
4. **保持の期間**: 通報・運営の対応の記録・対応した投稿の写しは 12 か月(設計 B.5・J 章。法務の確認前の案。保持期間の確定は C-2 の弁護士への質問)。**法的請求に関係する記録は個別に保全する**(12 か月に限らない。期間は弁護士の指示による。未定)。
5. 注意(技術): `moderation_actions` と `admin_access_log` は 12 か月を過ぎると、システムの定期処理 `community_purge_old_audit_log()` で削除されうる(B11)。**法的請求に関係する記録は、削除される前に書き出して DB の外に保全する**。この関数を呼ぶ定期ジョブがこの worktree にあるかは未確認(コードには見当たらない)。
6. 退会した利用者・削除された投稿の記録の扱いは設計 A 章(退会)と法務の回答に従う(本書は決めない)。
7. 保全した事実を、運営の記録に書く(いつ・誰が・どこに書き出したか。個人情報を書かない)。

## 7 バックアップ(Supabase Free プラン)

事実(supabase_ops_access_research (5)。公式の原文。取得 2026-12-01): Free には自動の日次バックアップも PITR もない。公式の推奨は「Supabase CLI の `db dump` で定期的にエクスポートし、オフサイトのバックアップを持つ」。Storage のオブジェクトはバックアップに含まれない。プロジェクトを削除すると、バックアップを含めて完全に消える。

- 実行する人: **オーナー**(代行者には DB の接続情報を渡さない)。
- 頻度: 設計に数値の指定はない(未定。オーナーが決める。「ベータ開始前に決める」A1A2 1.4b)。決めるまでは、ベータ開始の前日と、migration や大きな操作の前に取る。
- 方法(例。オーナーの PC で。接続文字列はパスワードを含むので履歴・チャットに残さない):

```bash
supabase db dump --db-url "$DB_URL" -f schema.sql
supabase db dump --db-url "$DB_URL" --data-only -f data.sql
```

  (コマンドの引数は、使用中の CLI のバージョンの `supabase db dump --help` で確認する。この文書の作成時は実行していない。)
- 保管場所: DB・Render とは別の場所(オフサイト)。アクセスを絞る。ダンプにはメール(`auth` のデータを含める場合)・投稿の本文などの個人データが入るので、共有・同期の範囲を絞る(法務の委託管理は未確認)。ダンプのファイル名に日付を入れ、世代の数と保管期間はオーナーが決める(未定)。
- **復元のテスト**(復旧手順の訓練が前提。supabase_ops_access_research (5)): 本番とは別の空の Postgres(ローカルまたは使い捨ての別プロジェクト)に `schema.sql` → `data.sql` の順で流し、主要なテーブルの行数が本番と合うことを確認する。ベータ開始前に 1 回、その後はオーナーが決めた頻度で行う。本番に直接は流さない。手順と結果を運営の記録に書く。
- 誤削除・不正操作の復旧は自前のダンプが前提。`moderation_actions` は追記専用だが、ダンプはその外側の保険。

## 8 連絡先と、いつ誰に連絡するか(個人情報は書かない。プレースホルダー)

| 役割 | 連絡先(値は運営の記録に。ここには書かない) | 連絡する場面 | 備考 |
| --- | --- | --- | --- |
| オーナー(第一) | `<OWNER_CONTACT>` | 重大案件、永久停止、キルスイッチの再開、トークンの発行・失効、設定の変更、すべてのエスカレーション | 連絡手段・応答時間はオーナーが決める(A1A2 1.5) |
| 代行者 | `<DELEGATE_CONTACT>`(ラベル = あだ名だけ) | オーナーの不在の時の確認・停止(権限の範囲内) | 同時に有効なトークンは 1 件(B11) |
| 弁護士 | `<LAWYER_CONTACT>` | 権利侵害の申告・開示請求・削除請求・脅迫・個人情報の流出 | 法的な判断はここだけ |
| サポートの窓口(利用者向け) | `<SUPPORT_CONTACT>`(既存の問い合わせ) | 利用者の問い合わせ・異議(14 日以内に回答。設計 B.5) | アプリの設定の「お問い合わせ」 |
| HQ(技術) | `<HQ_CONTACT>` | 障害・不具合・migration・デプロイ | 送付・デプロイはオーナーの承認(G1〜G4) |

## 9 エスカレーションの表

| 状況 | 一次 | エスカレーション先 | 代行者が自分でできること |
| --- | --- | --- | --- |
| 通常の通報・保留 | オーナー(不在時は代行者) | — | 非表示・復元・承認・却下・警告・一時制限(最長 7 日) |
| 重大案件(個人情報・詐欺・脅迫) | 先に `hide` | オーナー → 必要なら弁護士 | `hide`・一時制限・停止(キルスイッチ)。永久停止はできない |
| 異議・サポートの問い合わせ | オーナー | — | 受付まで(判断はオーナー) |
| 法的な案件(権利侵害・開示請求・削除請求) | 受付と記録 | 弁護士(オーナー経由) | 保全の連絡だけ。回答・判断をしない |
| 秘密の漏えいの疑い | オーナー | HQ | キルスイッチの停止 |
| 障害 | HQ | — | キルスイッチの停止(影響を止めるため) |
| 判断に迷う | 一時非表示にして待つ | オーナー | `hide` |

## 10 週次・月次の作業

週次(オーナー。時間は計画値の外に別枠。A1A2 1.2 の「別枠」):
1. 週次の数字(クエリ 1・11): 投稿・コメント・通報の件数、通報率(0.5〜2% の仮定との比較。E.2b)、確認時間の合計。拡大の基準(`community-ops-checklists.md` 2 章)に照らす。
2. 上位の通報の対象の投稿者(クエリ 4)。繰り返し違反の段階(90 日 3 回。設計 B.5)を確認。
3. 制限の期限(クエリ 5)、許可リストの人数(クエリ 8)。
4. NG ワードの見直し(「NG ワードの更新の運用(週次)」は公開の列。設計 E.3。ベータでは、スパムの傾向があれば追加)。
5. バックアップの確認(7 章。頻度が決まっていれば実施)。

月次(オーナー):
1. **代行者の操作の確認**(admin_design 4.4): クエリ 9(`actor_kind = 'DELEGATE'`)と `admin_access_log`。
2. トークンの期限(30 日。既定)・更新(クエリ 13)。オーナー用の秘密のローテーションは 90 日ごと(admin_design 6.6。提案値。`community-admin-runbook.md` 3 章)。
3. 12 か月に近い記録の確認(クエリ 14)。法的請求に関係するものは書き出して保全(6 章)。

## 11 数値の出典の一覧

| 数値 | 値 | 出典 |
| --- | --- | --- |
| 確認の時間 | 1 日 1〜2 回 × 15〜30 分 = 15〜60 分/日 | 設計 E.2a |
| 一人運営の現実的な上限 | 1〜2 時間/日(週 7〜14 時間) | 設計 E.2【推定】 |
| 自動制限のしきい値 | 異なる通報者 3 人(K6) | 設計 B.5・B5 実装 |
| 確認の目標 | 24 時間(約束しない) | 設計 B.5 |
| 異議への回答 | 14 日以内 | 設計 B.5 |
| 繰り返し違反 | 90 日に 3 回で段階を上げる | 設計 B.5 |
| 通報の上限 | 1 人 1 日 20 件(24 時間) | B5 実装(`REPORT_DAILY_LIMIT`) |
| 代行者の一時制限 | 最長 7 日・10 回/時 | admin_design 2・3.2、B11 |
| 代行者のトークン | 30 日(最長 90 日)・60 リクエスト/分 | admin_design 3.2、B11 |
| オーナーの秘密のローテーション | 90 日ごと(提案) | admin_design 6.6 |
| 記録の保持 | 12 か月(法務確認前の案) | 設計 B.5、legal_final C2-Q3 |
| 重大案件 | 0〜1 件/日・1 件 10〜30 分(E.1)・計算では 20 分 | 設計 E.2・E.1 |

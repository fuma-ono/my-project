# 『みんなの分析』運営の手順書(代行者のトークン・ローテーション・漏えい時)

設計: admin_design.txt(2・3・4・6 章)。この手順書は B11 の DoD 8 の「手順書に明記」にあたる。

## 1 代行者に渡すもの・渡さないもの

- 渡すのは **代行者用のトークン(`cadm_...`)1 つだけ**。ヘッダー `X-Community-Admin-Token` で `/admin/community/*` に送る。
- 渡さない: **Supabase の Developer ロール、service_role、secret key、個人アクセストークン(PAT)**、オーナー用の秘密(`ADMIN_API_KEY_OWNER` / `_NEXT`)、`ADMIN_TOKEN_PEPPER`。
- トークンの配布は暗号化された経路(平文のメール・チャットは不可)。ラベル(`label`)にはあだ名だけを書く(氏名・メールは不可)。
- 代行者ができること: 通報・保留の閲覧、投稿・コメントの非表示と復元、保留の承認、通報の却下、利用者の一時制限(1〜7 日)と復帰、定型のお知らせ(警告)、キルスイッチの**停止**、自分の操作の監査ログの閲覧。
- 代行者ができないこと(403): 永久停止、`remove`、キルスイッチの**再開**、トークンの発行・失効・一覧、設定の変更。削除の経路はそもそも無い。

## 2 トークンの発行・失効(オーナーだけ)

- 環境変数 `ADMIN_TOKEN_PEPPER`(32 文字以上のランダム。Render の Environment にのみ設定。ソース・ログに出さない)が必要。変えると発行済みのトークンはすべて無効になる。
- 発行: `POST /admin/community/tokens` `{ "label": "helper-1", "expires_in_days": 30 }`(既定 30 日・最長 90 日)。応答の `token` は**この 1 回だけ**表示される。DB にはハッシュだけ。有効なトークンが既にあれば 409(`ACTIVE_TOKEN_EXISTS`)。更新は旧トークンを失効してから。
- 失効: `DELETE /admin/community/tokens/{id}`(`revoked_at` を設定。即時に 401。行は残る)。
- 一覧: `GET /admin/community/tokens`(ハッシュ・トークンは返らない)。

## 3 オーナー用の秘密のローテーション(90 日ごと)

1. `ADMIN_API_KEY_OWNER_NEXT` に新しい値(32 文字以上)を設定して再起動。この間、旧・新の両方が有効。
2. 運営の呼び出しを新しい値に切り替える。
3. `ADMIN_API_KEY_OWNER` を新しい値にし、`_NEXT` を削除して再起動。代行者のトークンは影響を受けない。

## 4 管理用の秘密の漏えいが疑われるとき

1. キルスイッチで書き込みを止める(`POST /admin/community/kill-switch` `{ "write_mode": "paused_all" }`)。
2. 原因を先に直す(ログ・環境変数・チャット・リポジトリに秘密が残っていないか)。
3. オーナー用の秘密を差し替える(3 章)。
4. 代行者のトークンを失効する(2 章)。全件を一度に失効する SQL(オーナーが Supabase の SQL Editor で): `update community_admin_tokens set revoked_at = now() where revoked_at is null;`。必要な人にだけ再発行。
5. 監査ログ(`GET /admin/community/audit-log`。`moderation_actions` の `actor_kind` / `actor_ref` / `before_status` / `after_status`)を、最後に正常と分かっている時点以降について確認。不審な操作は復元して記録を残す。
6. 代行者の読み取り記録(`admin_access_log`)も確認する。
7. キルスイッチを再開できるのはオーナーだけ。

## 5 監査ログ

- `moderation_actions` は追記専用(UPDATE・DELETE・TRUNCATE は trigger が拒否)。保持は 12 か月。期間経過後の削除は `community_purge_old_audit_log()`(システムの定期ジョブ。管理 API からは呼べない)だけ。
- `admin_access_log`: 代行者が通報・保留の本文を読んだ事実(トークン ID・経路・時刻)。IP は保存しない。
- 月次で、オーナーが代行者の操作を確認する。

## 6 ベータ許可リストの編集(オーナー専用)

- `/admin/community/allowlist`(GET/POST/DELETE)は **オーナー鍵(`X-Admin-Api-Key`)だけ** で操作できる。代行者トークンでは 401 になる(`allowlist:edit` スコープは定義だけが残り、この route には配線していない)。
- 履歴は `moderation_actions` の `target_type = 'beta_member'`(`action` は `allowlist_add` / `allowlist_remove`、`actor` は `owner`、`target_id` は対象の user id、`request_id` で API 呼び出しと突き合わせる)で読む。

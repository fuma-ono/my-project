-- 『みんなの分析』運営の確認用クエリ(O1)。読み取り専用の SELECT だけ。
--
-- 使い方
--   * 実行する人: オーナーだけ(Supabase の SQL Editor。代行者には SQL Editor・DB の権限を渡さない。admin_design 0 章)。
--   * 1 つずつ選択して実行する。これらのクエリは作成しただけで、実行して確認していない(O1 報告)。DB に適用していない。
--   * ビューは作らない(migration を作らない)。必要になりそうなものは末尾に「後の migration への提案」(コメント)として置いた。
--   * 出力には投稿の本文・仮名の表示名が入る。画面共有・スクリーンショットをしない。メール・auth.users は 1 つも使っていない。
--   * 時刻は日本時間('Asia/Tokyo')で日付を切る。
--   * 列名は migration 20261202000001(B1)・…0005(B5)・…0006(B11)で確認した。…0002(B2)は関数だけで表の追加はない。
--
-- クエリ一覧(docs/community-operations-runbook.md の「クエリ N」に対応)
--   1 日次の件数  2 未処理の通報(経過別)  3 保留中  4 通報の多い投稿者  5 制限の期限
--   6 お知らせの滞留  7 書き込みの状態  8 許可リストの人数・一覧  9 監査ログ(操作者別)
--   10 レート制限・濫用の兆候  11 週次の通報率  12 法的請求の保全(対象 1 件)  13 代行者のトークン
--   14 12 か月に近い記録

-- =====================================================================================================
-- 1 日次の件数(直近 14 日。日本時間)
--   投稿・コメント・通報・運営の操作。設計 E.2 の想定(投稿 2〜6/日、コメント 5〜18/日 @ 20〜50 人)と比べる。
-- =====================================================================================================
with days as (
  select d::date as day
  from generate_series(
    (now() at time zone 'Asia/Tokyo')::date - 13,
    (now() at time zone 'Asia/Tokyo')::date,
    interval '1 day'
  ) as d
)
select
  days.day,
  (select count(*) from posts p
     where (p.created_at at time zone 'Asia/Tokyo')::date = days.day) as posts_created,
  (select count(*) from comments c
     where (c.created_at at time zone 'Asia/Tokyo')::date = days.day) as comments_created,
  (select count(*) from reports r
     where (r.created_at at time zone 'Asia/Tokyo')::date = days.day) as reports_created,
  (select count(*) from moderation_actions m
     where (m.created_at at time zone 'Asia/Tokyo')::date = days.day
       and m.actor_kind in ('OWNER', 'DELEGATE')) as manual_actions,
  (select count(*) from moderation_actions m
     where (m.created_at at time zone 'Asia/Tokyo')::date = days.day
       and m.action in ('hold', 'auto_restrict')) as auto_holds_and_restricts
from days
order by days.day desc;

-- =====================================================================================================
-- 2 未処理(open)の通報(経過の長い順。重大な理由を先に)
--   通報の確認の目標は 24 時間(設計 B.5。利用者には約束しない)。age_hours > 24 は優先して処理する。
-- =====================================================================================================
select
  r.id as report_id,
  r.reason,
  r.target_type,
  r.target_id,
  r.created_at as reported_at,
  round(extract(epoch from (now() - r.created_at)) / 3600.0, 1) as age_hours,
  case
    when extract(epoch from (now() - r.created_at)) < 24 * 3600 then '0-24h'
    when extract(epoch from (now() - r.created_at)) < 48 * 3600 then '24-48h'
    else '48h+'
  end as age_bucket,
  (r.reason in ('PERSONAL_INFO', 'SOLICITATION_FRAUD')) as is_serious_reason
from reports r
where r.status = 'open'
order by is_serious_reason desc, r.created_at asc;

-- 2b 件数の要約(経過のバケット × 理由)
select
  case
    when extract(epoch from (now() - r.created_at)) < 24 * 3600 then '0-24h'
    when extract(epoch from (now() - r.created_at)) < 48 * 3600 then '24-48h'
    else '48h+'
  end as age_bucket,
  r.reason,
  count(*) as open_reports
from reports r
where r.status = 'open'
group by 1, 2
order by 1, 2;

-- 2c 運営用ビュー(B5 の community_open_reports。対象の本文・投稿者の履歴つき。service_role / postgres だけ)
select report_id, reason, reported_at, target_type, target_id, open_report_count,
       target_status, author_id, author_display_name, author_status, author_prior_actions,
       left(target_body, 120) as target_body_head
from community_open_reports
order by reported_at asc;

-- =====================================================================================================
-- 3 保留中(held)の投稿・コメント(古い順)
--   保留はフィルタ(NG ワード・断定表現)に該当したものだけ(B5。K3 / DC-8)。
-- =====================================================================================================
select 'post' as target_type, p.id as target_id, p.author_id, a.display_name, a.status as author_status,
       p.created_at, round(extract(epoch from (now() - p.created_at)) / 3600.0, 1) as age_hours,
       p.title, left(p.body, 120) as body_head
from posts p
join community_authors a on a.id = p.author_id
where p.status = 'held'
union all
select 'comment', c.id, c.author_id, a.display_name, a.status,
       c.created_at, round(extract(epoch from (now() - c.created_at)) / 3600.0, 1),
       null, left(c.body, 120)
from comments c
join community_authors a on a.id = c.author_id
where c.status = 'held'
order by created_at asc;

-- 3b 自動で「通報確認中」(restricted)になっている投稿・コメント(異なる通報者 3 人。K6)
select 'post' as target_type, p.id as target_id, p.author_id, p.created_at, left(p.body, 120) as body_head
from posts p where p.status = 'restricted'
union all
select 'comment', c.id, c.author_id, c.created_at, left(c.body, 120)
from comments c where c.status = 'restricted'
order by created_at asc;

-- =====================================================================================================
-- 4 通報の多い投稿者(直近 30 日。投稿・コメント・利用者への通報を、投稿者(community_authors.id)にまとめる)
-- =====================================================================================================
with reported as (
  select r.id as report_id, r.status, r.reason, r.created_at,
         coalesce(p.author_id, c.author_id, case when r.target_type = 'user' then r.target_id end) as author_id
  from reports r
  left join posts p on r.target_type = 'post' and p.id = r.target_id
  left join comments c on r.target_type = 'comment' and c.id = r.target_id
  where r.created_at >= now() - interval '30 days'
)
select
  a.id as author_id,
  a.display_name,
  a.status as author_status,
  count(*) as reports_30d,
  count(*) filter (where rp.status = 'open') as open_reports,
  count(*) filter (where rp.reason in ('PERSONAL_INFO', 'SOLICITATION_FRAUD')) as serious_reason_reports,
  -- 繰り返し違反の段階(90 日に 3 回の対応で段階を上げる。設計 B.5)の目安: 直近 90 日の運営の対応(自動を除く)の件数
  (select count(*) from moderation_actions m
     where m.created_at >= now() - interval '90 days'
       and m.action in ('hide', 'remove', 'warn', 'mute', 'suspend', 'ban')
       and (
         (m.target_type = 'user' and m.target_id = a.id)
         or (m.target_type = 'post' and m.target_id in (select pp.id from posts pp where pp.author_id = a.id))
         or (m.target_type = 'comment' and m.target_id in (select cc.id from comments cc where cc.author_id = a.id))
       )) as actions_90d
from reported rp
join community_authors a on a.id = rp.author_id
group by a.id, a.display_name, a.status
order by reports_30d desc, open_reports desc
limit 20;

-- =====================================================================================================
-- 5 制限の期限(一時制限・停止中の利用者)
--   restricted_until が空 = 期限なし(オーナーが付けたもの)。banned は永久停止。期限切れは、その利用者が次に
--   アクセスしたときに自動で解除される(B11)ので、期限を過ぎていても status が残っている行がありうる。
-- =====================================================================================================
select
  a.id as author_id,
  a.display_name,
  a.status,
  a.restricted_until,
  round(extract(epoch from (a.restricted_until - now())) / 3600.0, 1) as hours_until_expiry,
  (a.restricted_until is not null and a.restricted_until <= now()) as expired_not_yet_lifted,
  (select max(m.created_at) from moderation_actions m
     where m.target_type = 'user' and m.target_id = a.id and m.action in ('mute', 'suspend', 'ban')) as last_restricted_at
from community_authors a
where a.status in ('muted', 'suspended', 'banned')
order by a.status = 'banned', a.restricted_until asc nulls last;

-- =====================================================================================================
-- 6 お知らせの滞留(投稿者への定型のお知らせ moderation_notices。未読)
--   本文は持たず、定型文のキーだけ。user_id は profiles.id(個人の識別子なので、一覧を共有しない)。
-- =====================================================================================================
select
  n.notice_key,
  count(*) as unread,
  min(n.created_at) as oldest,
  round(max(extract(epoch from (now() - n.created_at))) / 3600.0, 1) as oldest_age_hours
from moderation_notices n
where n.read_at is null
group by n.notice_key
order by oldest asc;

-- 6b お知らせの作成と対応の突き合わせ(直近 7 日。対応(warn / hide / remove / mute / suspend / ban)に対し、お知らせが少なければ
--    作成の失敗(応答の notice_sent = false)の疑い。自動制限・復帰・コメントの保留は対象外のため、完全には一致しない)
select
  (select count(*) from moderation_actions m
     where m.created_at >= now() - interval '7 days'
       and m.action in ('warn', 'hide', 'remove', 'mute', 'suspend', 'ban')) as manual_actions_7d,
  (select count(*) from moderation_notices n where n.created_at >= now() - interval '7 days') as notices_7d;

-- =====================================================================================================
-- 7 書き込みの状態(キルスイッチ)
--   write_mode = open / paused_posts / paused_comments / paused_all。環境変数 COMMUNITY_WRITE_ENABLED=false は
--   DB に出ない(Render の環境変数で確認する)。
-- =====================================================================================================
select key, value as write_mode, updated_by, updated_at
from community_settings
where key = 'write_mode';

-- 7b 直近の停止・再開(誰が・前後の値)
select m.created_at, m.actor_kind, m.actor_ref, m.before_status, m.after_status, m.reason, m.request_id
from moderation_actions m
where m.action = 'kill_switch'
order by m.created_at desc
limit 20;

-- =====================================================================================================
-- 8 許可リスト(招待制ベータ。community_beta_members)
--   人数の段階: 20 → 50 → 100(設計 E.2b / A1A2 2.3)。user_id は profiles.id。note には氏名・メールを書かない運用。
-- =====================================================================================================
select count(*) as allowlist_members from community_beta_members;

select
  b.user_id,
  b.added_by,
  b.note,
  b.created_at as added_at,
  a.id as author_id,
  a.display_name,
  a.status as author_status,
  a.created_at as author_created_at
from community_beta_members b
left join community_authors a on a.user_id = b.user_id
order by b.created_at desc;

-- 8b 許可リストにいるが、まだ投稿者(community_authors)になっていない人数 / 投稿者だが許可リストにいない(書き込めない)人数
select
  (select count(*) from community_beta_members b
     where not exists (select 1 from community_authors a where a.user_id = b.user_id)) as members_without_author,
  (select count(*) from community_authors a
     where a.user_id is not null
       and not exists (select 1 from community_beta_members b where b.user_id = a.user_id)) as authors_not_in_allowlist;

-- =====================================================================================================
-- 9 監査ログ(moderation_actions。追記専用)の直近の操作 / 操作者別
-- =====================================================================================================
-- 9a 直近 100 件
select m.created_at, m.actor_kind, m.actor_ref, m.action, m.target_type, m.target_id, m.report_id,
       m.before_status, m.after_status, m.reason, m.request_id
from moderation_actions m
order by m.created_at desc
limit 100;

-- 9b 直近 7 日の操作者別の件数(OWNER / DELEGATE / SYSTEM。月次で代行者の操作を確認する。admin_design 4.4)
select m.actor_kind, m.actor_ref, m.action, count(*) as n, min(m.created_at) as first_at, max(m.created_at) as last_at
from moderation_actions m
where m.created_at >= now() - interval '7 days'
group by m.actor_kind, m.actor_ref, m.action
order by m.actor_kind, m.actor_ref, n desc;

-- 9c 代行者の読み取りの記録(admin_access_log。代行者が通報・保留の本文を読んだ事実。IP は保存しない)
select l.token_id, l.route, count(*) as reads, min(l.created_at) as first_at, max(l.created_at) as last_at
from admin_access_log l
where l.created_at >= now() - interval '30 days'
group by l.token_id, l.route
order by last_at desc;

-- =====================================================================================================
-- 10 レート制限・濫用の兆候
--   注: API のレート制限(429)の発生回数は DB に残らない(代行者 60/分・オーナー 120/分・一時制限 10/時はプロセス内。
--   B11)。429 の回数は Render のログで確認する。ここでは DB から見える兆候だけ。
--   閾値の数値は設計にない(通報の上限 1 日 20 件だけが実装にある)。下の件数は並べて見るためのもので、基準はオーナーが決める。
-- =====================================================================================================
-- 10a 通報の上限(1 人 24 時間 20 件。B5 REPORT_DAILY_LIMIT)に近い通報者(reporter_id = profiles.id。個人の識別子)
select r.reporter_id, count(*) as reports_24h
from reports r
where r.created_at >= now() - interval '24 hours'
group by r.reporter_id
having count(*) >= 10
order by reports_24h desc;

-- 10b 直近 24 時間の投稿・コメントが多い投稿者(連投・スパムの兆候。上位 10)
select * from (
  select a.id as author_id, a.display_name, a.status,
         (select count(*) from posts p where p.author_id = a.id and p.created_at >= now() - interval '24 hours') as posts_24h,
         (select count(*) from comments c where c.author_id = a.id and c.created_at >= now() - interval '24 hours') as comments_24h
  from community_authors a
) t
order by posts_24h + comments_24h desc
limit 10;

-- 10c フィルタによる保留・自動制限の件数(日別。直近 7 日。急増はスパムの波の兆候)
select (m.created_at at time zone 'Asia/Tokyo')::date as day,
       count(*) filter (where m.action = 'hold') as filter_holds,
       count(*) filter (where m.action = 'auto_restrict') as auto_restricts
from moderation_actions m
where m.created_at >= now() - interval '7 days'
  and m.action in ('hold', 'auto_restrict')
group by 1
order by 1 desc;

-- 10d 同じ対象に通報が集中している(open の通報が 3 件以上 = 自動制限のしきい値(K6)。異なる通報者の数)
select r.target_type, r.target_id, count(distinct r.reporter_id) as distinct_reporters, count(*) as open_reports
from reports r
where r.status = 'open'
group by r.target_type, r.target_id
having count(distinct r.reporter_id) >= 3
order by distinct_reporters desc;

-- =====================================================================================================
-- 11 週次の通報率(直近 7 日)
--   設計の仮定: 通報 = (投稿 + コメント)× 0.5〜2%(平常)、立ち上げ(最初の 1〜2 週)は 3〜10 倍(E.2b)。
--   実測が仮定を大きく外れたら、拡大を止める(A1A2 2.3)。
-- =====================================================================================================
with w as (
  select
    (select count(*) from posts where created_at >= now() - interval '7 days') as posts_7d,
    (select count(*) from comments where created_at >= now() - interval '7 days') as comments_7d,
    (select count(*) from reports where created_at >= now() - interval '7 days') as reports_7d,
    (select count(distinct a.id) from community_authors a
       where exists (select 1 from posts p where p.author_id = a.id and p.created_at >= now() - interval '7 days')
          or exists (select 1 from comments c where c.author_id = a.id and c.created_at >= now() - interval '7 days')
    ) as posting_authors_7d
)
select posts_7d, comments_7d, reports_7d, posting_authors_7d,
       round(100.0 * reports_7d / nullif(posts_7d + comments_7d, 0), 2) as report_rate_percent
from w;

-- =====================================================================================================
-- 12 法的請求の保全(対象 1 件。結果を保管場所に書き出す。法的な判断はしない)
--   ':post_id' を対象の投稿の UUID に置き換えて実行する(SQL Editor は変数を使えないので文字列を直接置換する)。
--   ハッシュは本文の UTF-8 の SHA-256(Postgres の sha256(bytea))。投稿の本文は編集で変わりうるので、編集履歴も出す。
-- =====================================================================================================
-- 12a 投稿の写し(現在の本文・ハッシュ・時刻・状態)
select p.id, p.author_id, p.kind, p.status, p.created_at, p.edited_at, p.deleted_at, p.title, p.body,
       encode(sha256(convert_to(p.title || E'\n' || p.body, 'UTF8')), 'hex') as sha256_title_body,
       now() as captured_at
from posts p
where p.id = ':post_id'::uuid;

-- 12b 編集履歴(編集前の本文)
select r.id, r.post_id, r.edited_at, r.title, r.body,
       encode(sha256(convert_to(r.title || E'\n' || r.body, 'UTF8')), 'hex') as sha256_title_body
from post_revisions r
where r.post_id = ':post_id'::uuid
order by r.edited_at;

-- 12c 通報(reporter_id は profiles.id。通報者を相手に開示しない)
select r.id, r.reason, r.note, r.status, r.created_at, r.updated_at
from reports r
where r.target_type = 'post' and r.target_id = ':post_id'::uuid
order by r.created_at;

-- 12d 運営の対応の記録(追記専用)
select m.id, m.created_at, m.actor_kind, m.actor_ref, m.action, m.before_status, m.after_status, m.reason, m.report_id, m.request_id
from moderation_actions m
where m.target_type = 'post' and m.target_id = ':post_id'::uuid
order by m.created_at;

-- 12e コメント 1 件の場合: 上の posts を comments に置き換える
--   select c.id, c.post_id, c.author_id, c.status, c.created_at, c.deleted_at, c.body,
--          encode(sha256(convert_to(c.body, 'UTF8')), 'hex') as sha256_body, now() as captured_at
--   from comments c where c.id = ':comment_id'::uuid;

-- =====================================================================================================
-- 13 代行者のトークン(ハッシュは出さない。同時に有効なのは 1 件)
-- =====================================================================================================
select t.id, t.label, t.scopes, t.created_by, t.created_at, t.expires_at, t.revoked_at, t.last_used_at,
       (t.revoked_at is null and t.expires_at > now()) as is_active,
       round(extract(epoch from (t.expires_at - now())) / 86400.0, 1) as days_until_expiry
from community_admin_tokens t
order by t.created_at desc;

-- =====================================================================================================
-- 14 12 か月に近い記録(保持の期限。期限を過ぎた行は定期処理 community_purge_old_audit_log() の対象。B11)
--   法的請求に関係する記録は、削除される前に書き出して DB の外に保全する(runbook 6 章)。
-- =====================================================================================================
select 'moderation_actions' as source, count(*) filter (where created_at < now() - interval '11 months') as older_than_11_months,
       count(*) filter (where created_at < now() - interval '12 months') as older_than_12_months,
       min(created_at) as oldest
from moderation_actions
union all
select 'admin_access_log', count(*) filter (where created_at < now() - interval '11 months'),
       count(*) filter (where created_at < now() - interval '12 months'), min(created_at)
from admin_access_log;

-- =====================================================================================================
-- 後の migration への提案(コメント。この文書では作らない。実行しない)
--   運営の確認を毎回同じ形で行うために、クエリ 2・3・5 をビューにする案。
--   B5 の community_open_reports(通報 + 本文 + 投稿者の履歴)が既にあるので、新しいビューは次の 2 つだけでよい。
--   ビューは service_role だけに権限を付ける(B5 と同じ型。anon / authenticated には付けない)。
--
--   -- proposal: community_held_content (クエリ 3 の union)
--   -- create or replace view community_held_content as
--   --   select 'post' as target_type, p.id as target_id, p.author_id, p.created_at, p.title, left(p.body, 120) as body_head
--   --   from posts p where p.status = 'held'
--   --   union all
--   --   select 'comment', c.id, c.author_id, c.created_at, null, left(c.body, 120) from comments c where c.status = 'held';
--   -- revoke all on table community_held_content from public, anon, authenticated;
--   -- grant select on table community_held_content to service_role;
--
--   -- proposal: community_open_reports_by_age (クエリ 2b)
--   -- create or replace view community_open_reports_by_age as
--   --   select case when extract(epoch from (now() - created_at)) < 86400 then '0-24h'
--   --               when extract(epoch from (now() - created_at)) < 172800 then '24-48h' else '48h+' end as age_bucket,
--   --          reason, count(*) as open_reports
--   --   from reports where status = 'open' group by 1, 2;
--   -- revoke all on table community_open_reports_by_age from public, anon, authenticated;
--   -- grant select on table community_open_reports_by_age to service_role;
-- =====================================================================================================

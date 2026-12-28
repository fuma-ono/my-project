#!/usr/bin/env node
// community の migration(20261202000001〜07)の down 用 SQL を、CI の使い捨てのローカル Supabase(supabase db reset の直後 = 全 migration 適用済み = S7)
// で段階的に検証する(g2_dev_migration_plan.txt 11.3 の案 D1。HQ 指示 2026-12-05「down は D1 方式で、CI の使い捨て DB 上で検証する」)。DEV・本番には接続しない。
//
//   node scripts/ci-verify-down.mjs <postgres の接続文字列>      (接続文字列は環境変数 DB_URL でも渡せる)
//
// Node 標準のみ。psql を spawn する(依存の追加なし・一時ファイルなし。SQL は psql の標準入力に渡す)。
//
// 何をするか(すべて 1 つの begin … rollback の中。終わると DB は S7 のまま = 後の処理に影響しない):
//   A. 段階的な down: S7 -> S6(0007 を down) -> S5(0006) -> S3(0005) -> S2(0003) -> S1(0002) -> S0(0001 = community の表が全て無くなる)。
//      各段階で ST(段階の判定。g2_dev_migration_plan.txt 3 章の SQL)が期待値と一致し、既存オブジェクトの指紋 SNAP(2.4)が始める前と同一であること。
//   B. 往復: S0 から 0001 … 0007 を順に再適用し(\i)、各段階で ST が期待値と一致すること。
//      さらに「down で戻した状態」と「up で作った状態」の community オブジェクトの定義(列・制約・索引・trigger・関数の本体と権限・view)を各段階で比較する。
//      これで、HQ の補足の部分(0003 の set not null、0005・0006・0007 の check の戻し、0005 の関数の再実行)の戻し先が、前方の migration と同じであることを確かめる。
//   C. 全撤去(5.4.7)を別の begin … rollback で流し、ST が S0・SNAP が同一・community の名前の残りが 0 であること。
//   D. A〜C の後に、別の接続で DB が S7・SNAP 同一のままであること(rollback できていること)。
//   A が途中で失敗したら、まだ流していない段階は「全撤去 + 前方の再適用」で状態を作って 1 段階ずつ単独で検証する(失敗を段階ごとに切り分ける)。
//
// 出力: 進行は標準出力、結果は ::notice / ::error の注釈(公開 API の check-runs/{id}/annotations で読める。1 step あたり 10 件以内)。
// 失敗(1 つでも NG)なら exit 1。この step は G1 の必須テストとは別の workflow・別の job で動かす(down 検証の失敗を G1 の判定に混ぜない)。
//
// テスト用の差し替え(CI では使わない): PSQL_BIN(既定 psql)、PSQL_PRE_ARGS(JSON 配列。psql の前に付ける引数)、MIGRATIONS_DIR。

import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const migDir = process.env.MIGRATIONS_DIR || resolve(here, '..', 'supabase', 'migrations');
const psqlBin = process.env.PSQL_BIN || 'psql';
const psqlPre = process.env.PSQL_PRE_ARGS ? JSON.parse(process.env.PSQL_PRE_ARGS) : [];
const db = process.argv[2] || process.env.DB_URL || '';

const MIG = {
  '0001': '20261202000001_community_core.sql',
  '0002': '20261202000002_community_posts_api.sql',
  '0003': '20261202000003_community_erase_structure.sql',
  '0005': '20261202000005_community_moderation.sql',
  '0006': '20261202000006_community_admin_roles.sql',
  '0007': '20261202000007_community_allowlist_admin.sql',
};

// ---------------------------------------------------------------------------
// 注釈(::notice / ::error)。1 step あたり 10 件以内にする。
// ---------------------------------------------------------------------------
const MAX_ANNOTATIONS = 10;
const annotations = [];
let failed = false;
const esc = (s) => String(s).replace(/%/g, '%25').replace(/\r/g, '%0D').replace(/\n/g, '%0A');
const escTitle = (s) => esc(s).replace(/:/g, '%3A').replace(/,/g, '%2C');
function note(level, title, message) {
  if (level === 'error') failed = true;
  annotations.push({ level, title, message: String(message).slice(0, 900) });
}
function flushAnnotations() {
  // 10 件を超えたら、超えた分を最後の 1 件にまとめる(件数の上限を守る)。
  let list = annotations;
  if (list.length > MAX_ANNOTATIONS) {
    const head = list.slice(0, MAX_ANNOTATIONS - 1);
    const rest = list.slice(MAX_ANNOTATIONS - 1);
    const level = rest.some((a) => a.level === 'error') ? 'error' : 'notice';
    head.push({
      level,
      title: 'more results',
      message: rest
        .map((a) => `[${a.title}] ${a.message}`)
        .join(' | ')
        .slice(0, 900),
    });
    list = head;
  }
  for (const a of list) console.log(`::${a.level} title=${escTitle(a.title)}::${esc(a.message)}`);
}

// ---------------------------------------------------------------------------
// SQL の部品
// ---------------------------------------------------------------------------
// 段階の判定 ST(g2_dev_migration_plan.txt 3 章の「ST」。そのまま)。
const ST = String.raw`with n as (
  select unnest(array[
    'community_authors','posts','post_predictions','post_revisions','comments','likes','saves',
    'polls','poll_options','poll_votes','reports','blocks','moderation_actions','moderation_notices',
    'community_filter_terms','community_beta_members','terms_versions','community_settings',
    'community_admin_tokens','admin_access_log'
  ]) as name
)
select 1 as no, 'community 表の数(20 名のうち存在)' as item,
       (select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and c.relname in (select name from n))::text as actual
union all select 2, 'public の表の総数(community 外の後続の表 policy_rates・prediction_gradings・user_follows・user_follow_log・comment_likes・comment_replies・post_focus_bands は数えない)', (select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and c.relname not in ('policy_rates', 'prediction_gradings', 'user_follows', 'user_follow_log', 'comment_likes', 'comment_replies', 'post_focus_bands'))::text
union all select 3, 'RLS 有効の community 表', (select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and c.relrowsecurity and c.relname in (select name from n))::text
union all select 4, 'community 表の policy 数', (select count(*) from pg_policies where schemaname = 'public' and tablename in (select name from n))::text
union all select 5, 'community_ の関数の数', (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'community\_%')::text
union all select 6, 'community 表の trigger 数(内部を除く)', (select count(*) from pg_trigger t join pg_class c on c.oid = t.tgrelid where not t.tgisinternal and c.relnamespace = 'public'::regnamespace and c.relname in (select name from n))::text
union all select 7, '索引(名前が idx_ / uq_)', (select count(*) from pg_indexes where schemaname = 'public' and tablename in (select name from n) and (indexname like 'idx\_%' or indexname like 'uq\_%'))::text
union all select 8, 'view community_open_reports', (select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'v' and c.relname = 'community_open_reports')::text
union all select 9, 'moderation_actions の列数', (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'moderation_actions')::text
union all select 10, 'community_authors の列数', (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'community_authors')::text
union all select 11, 'moderation_actions.action の check の値の数',
       (select count(*) from pg_constraint k, regexp_matches(pg_get_constraintdef(k.oid), '''[a-z_]+''::text', 'g') where k.conrelid = to_regclass('public.moderation_actions') and k.conname = 'moderation_actions_action_check')::text
union all select 12, 'moderation_actions.target_type の check の値の数',
       (select count(*) from pg_constraint k, regexp_matches(pg_get_constraintdef(k.oid), '''[a-z_]+''::text', 'g') where k.conrelid = to_regclass('public.moderation_actions') and k.conname = 'moderation_actions_target_type_check')::text`;

// ST の期待値(3 章の表。no 1〜12 の順)。
const EXPECT = {
  S0: [0, 27, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  S1: [18, 45, 18, 0, 9, 6, 17, 0, 7, 11, 9, 4],
  S2: [18, 45, 18, 0, 11, 6, 17, 0, 7, 11, 9, 4],
  S3: [18, 45, 18, 0, 14, 6, 17, 0, 7, 11, 9, 4],
  S5: [18, 45, 18, 0, 19, 6, 17, 1, 8, 11, 12, 5],
  S6: [20, 47, 20, 0, 26, 11, 19, 1, 13, 12, 14, 6],
  S7: [20, 47, 20, 0, 28, 11, 19, 1, 13, 12, 16, 7],
};

// 既存オブジェクトの指紋 SNAP(2.4。そのまま)。community 以外の表・制約・trigger・関数が変わっていないことの証拠。
const SNAP = String.raw`with n as (
  select unnest(array[
    'community_authors','posts','post_predictions','post_revisions','comments','likes','saves',
    'polls','poll_options','poll_votes','reports','blocks','moderation_actions','moderation_notices',
    'community_filter_terms','community_beta_members','terms_versions','community_settings',
    'community_admin_tokens','admin_access_log'
  ]) as name
)
select 'tables+columns' as part, count(*) as n,
       md5(coalesce(string_agg(c.relname || '.' || a.attname || ':' || format_type(a.atttypid, a.atttypmod) || ':' || a.attnotnull::text, ',' order by c.relname, a.attnum), '')) as fp
  from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
  where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and c.relname not in (select name from n) and c.relname not in ('prediction_gradings', 'comment_likes', 'comment_replies', 'post_focus_bands')
union all
select 'constraints', count(*),
       md5(coalesce(string_agg(c.relname || '.' || k.conname || ':' || pg_get_constraintdef(k.oid), ',' order by c.relname, k.conname), ''))
  from pg_constraint k join pg_class c on c.oid = k.conrelid
  where c.relnamespace = 'public'::regnamespace and c.relname not in (select name from n) and c.relname not in ('prediction_gradings', 'comment_likes', 'comment_replies', 'post_focus_bands')
union all
select 'triggers', count(*),
       md5(coalesce(string_agg(c.relname || '.' || t.tgname, ',' order by c.relname, t.tgname), ''))
  from pg_trigger t join pg_class c on c.oid = t.tgrelid
  where not t.tgisinternal and c.relnamespace = 'public'::regnamespace and c.relname not in (select name from n) and c.relname not in ('prediction_gradings', 'comment_likes', 'comment_replies', 'post_focus_bands')
union all
select 'functions (non-community)', count(*),
       md5(coalesce(string_agg(p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)), ',' order by p.oid::regprocedure::text), ''))
  from pg_proc p
  where p.pronamespace = 'public'::regnamespace and p.proname not like 'community\_%' and p.prokind in ('f', 'p')`;

// community の名前の残り(2.2 の PRE-2 の最初の 7 行。0 件が期待値)。最後の履歴の表の行は、CI のローカル Supabase には在るので使わない。
const PRE2 = String.raw`with n as (
  select unnest(array[
    'community_authors','posts','post_predictions','post_revisions','comments','likes','saves',
    'polls','poll_options','poll_votes','reports','blocks','moderation_actions','moderation_notices',
    'community_filter_terms','community_beta_members','terms_versions','community_settings',
    'community_admin_tokens','admin_access_log','community_open_reports',
    'community_allowlist_audit'
  ]) as name
),
i as (
  select unnest(array[
    'idx_posts_created_at_id','idx_posts_fx_pair_created_at_id','idx_posts_event_created_at_id','idx_posts_author_created_at',
    'idx_post_revisions_post_id_edited_at','idx_comments_post_id_created_at_id','idx_comments_author_created_at',
    'idx_likes_user_id_created_at','idx_saves_user_id_created_at','idx_polls_status_closes_at','idx_poll_votes_poll_id_option_id',
    'idx_reports_status_created_at','idx_reports_target','idx_blocks_blocked_id','idx_moderation_actions_target',
    'idx_moderation_actions_report_id','idx_moderation_notices_user_id_created_at',
    'post_predictions_author_event_pair_window_key','poll_votes_poll_voter_key','reports_reporter_target_key',
    'uq_community_admin_tokens_one_unrevoked','idx_admin_access_log_token_created'
  ]) as name
)
select 'public の同名の関係(表・view・索引・sequence)' as item, count(*)::text as actual
  from pg_class c where c.relnamespace = 'public'::regnamespace
    and (c.relname in (select name from n) or c.relname in (select name from i) or c.relname like 'community\_%')
union all select 'どのスキーマでも community_ で始まる関数', count(*)::text from pg_proc p where p.proname like 'community\_%'
union all select 'community 系の trigger(内部を除く)', count(*)::text
  from pg_trigger t join pg_class c on c.oid = t.tgrelid
  where not t.tgisinternal and c.relnamespace = 'public'::regnamespace and c.relname in (select name from n)
union all select 'community 系の policy', count(*)::text from pg_policies where schemaname = 'public' and tablename in (select name from n)
union all select 'trg_ で始まる community 名の trigger(全表)', count(*)::text
  from pg_trigger t where not t.tgisinternal and (t.tgname like 'trg\_community\_%' or t.tgname like 'trg\_post\_%' or t.tgname like 'trg\_poll\_%' or t.tgname like 'trg\_moderation\_%' or t.tgname like 'trg\_admin\_access\_%' or t.tgname like 'trg\_reports\_%')
union all select 'community 系の型(composite 以外)', count(*)::text from pg_type ty where ty.typnamespace = 'public'::regnamespace and ty.typname like 'community\_%' and ty.typtype <> 'c'`;

// community オブジェクトの定義の一覧(HQ 追加。down で戻した状態と、前方の migration で作った状態の比較用。列・制約・索引・trigger・関数の本体と権限・表と view の権限・view の定義)。
const NAMES = String.raw`('community_authors','posts','post_predictions','post_revisions','comments','likes','saves','polls','poll_options','poll_votes','reports','blocks','moderation_actions','moderation_notices','community_filter_terms','community_beta_members','terms_versions','community_settings','community_admin_tokens','admin_access_log','community_open_reports')`;
const FPQ = String.raw`select 'column'::text as kind, (c.relname || '.' || a.attname)::text as name,
       (format_type(a.atttypid, a.atttypmod) || ' notnull=' || a.attnotnull::text || ' default=' || coalesce(pg_get_expr(d.adbin, d.adrelid), ''))::text as def
  from pg_class c
  join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
  left join pg_attrdef d on d.adrelid = c.oid and d.adnum = a.attnum
  where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p', 'v') and c.relname in ${NAMES}
union all
select 'constraint', (c.relname || '.' || k.conname)::text, pg_get_constraintdef(k.oid)::text
  from pg_constraint k join pg_class c on c.oid = k.conrelid
  where c.relnamespace = 'public'::regnamespace and c.relname in ${NAMES}
union all
select 'index', i.indexname::text, i.indexdef::text from pg_indexes i where i.schemaname = 'public' and i.tablename in ${NAMES}
union all
select 'trigger', (c.relname || '.' || t.tgname)::text, pg_get_triggerdef(t.oid)::text
  from pg_trigger t join pg_class c on c.oid = t.tgrelid
  where not t.tgisinternal and c.relnamespace = 'public'::regnamespace and c.relname in ${NAMES}
union all
select 'function', p.oid::regprocedure::text, (md5(pg_get_functiondef(p.oid)) || ' acl=' || coalesce(p.proacl::text, ''))::text
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'community\_%' and p.prokind in ('f', 'p')
union all
select 'relation', c.relname::text, (c.relkind::text || ' rls=' || c.relrowsecurity::text || ' acl=' || coalesce(c.relacl::text, ''))::text
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relname in ${NAMES}
union all
select 'view', c.relname::text, md5(pg_get_viewdef(c.oid))::text
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'v' and c.relname in ${NAMES}`;

// ---------------------------------------------------------------------------
// down 用 SQL(g2_dev_migration_plan.txt 5.4。各 migration ファイル末尾のコメントの down 用 SQL + HQ の補足)。begin / commit は含めない(この script が rollback する)。
// ---------------------------------------------------------------------------
const CHECK_ACTION_B1 = String.raw`check (action in ('hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report'))`;
const CHECK_TARGET_B1 = String.raw`check (target_type in ('post', 'comment', 'user', 'poll'))`;
const CHECK_ACTION_B5 = String.raw`check (action in ('hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report', 'approve', 'auto_restrict', 'kill_switch'))`;
const CHECK_TARGET_B5 = String.raw`check (target_type in ('post', 'comment', 'user', 'poll', 'setting'))`;
const CHECK_ACTION_B11 = String.raw`check (action in ('hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report', 'approve', 'auto_restrict', 'kill_switch', 'token_create', 'token_revoke'))`;
const CHECK_TARGET_B11 = String.raw`check (target_type in ('post', 'comment', 'user', 'poll', 'setting', 'token'))`;

// 5.4.6 0007 の down: 関数 2 つ + (HQ の補足)check を 0006 の 14 値・6 値に戻す。
const DOWN_0007 = String.raw`drop function if exists community_allowlist_remove(uuid, text, text);
drop function if exists community_allowlist_add(uuid, text, text, text);
alter table moderation_actions drop constraint if exists moderation_actions_action_check;
alter table moderation_actions drop constraint if exists moderation_actions_target_type_check;
alter table moderation_actions add constraint moderation_actions_action_check
  ${CHECK_ACTION_B11};
alter table moderation_actions add constraint moderation_actions_target_type_check
  ${CHECK_TARGET_B11};`;

// 5.4.5a 0006 の down(実行形)。末尾の B5 の関数の再実行は、0005 のファイルから抜き出して付ける(b5Reapply)。
const DOWN_0006_HEAD = String.raw`drop trigger if exists trg_moderation_actions_actor_defaults on moderation_actions;
drop trigger if exists trg_moderation_actions_append_only on moderation_actions;
drop trigger if exists trg_moderation_actions_no_truncate on moderation_actions;
drop function if exists community_purge_old_audit_log();
drop function if exists community_revoke_admin_token(uuid, text, text);
drop function if exists community_create_admin_token(text, text, text[], timestamptz, text, text);
drop function if exists community_lift_expired_restriction(uuid);
drop function if exists community_set_write_mode(text, text, text);
drop function if exists community_dismiss_report(uuid, text, text, text);
drop function if exists community_apply_user_action(text, uuid, text, text, uuid, text, boolean, int);
drop function if exists community_apply_content_action(text, text, uuid, text, text, uuid, text, boolean);
drop table if exists admin_access_log;
drop table if exists community_admin_tokens;
drop function if exists community_admin_access_log_append_only();
drop function if exists community_moderation_actions_append_only();
drop function if exists community_moderation_actor_defaults();
alter table community_authors drop constraint if exists community_authors_restricted_until_check;
alter table community_authors drop column if exists restricted_until;
alter table moderation_actions drop constraint if exists moderation_actions_actor_kind_check;
alter table moderation_actions drop column if exists actor_kind, drop column if exists actor_ref, drop column if exists before_status, drop column if exists after_status, drop column if exists request_id;
alter table moderation_actions drop constraint if exists moderation_actions_action_check;
alter table moderation_actions drop constraint if exists moderation_actions_target_type_check;
alter table moderation_actions add constraint moderation_actions_action_check
  ${CHECK_ACTION_B5};
alter table moderation_actions add constraint moderation_actions_target_type_check
  ${CHECK_TARGET_B5};`;

// 5.4.4 0005 の down + (HQ の補足)check の戻し。
const DOWN_0005 = String.raw`drop view if exists community_open_reports;
drop function if exists community_set_write_mode(text, text);
drop function if exists community_dismiss_report(uuid, text, text);
drop function if exists community_apply_user_action(text, uuid, text, text, uuid);
drop function if exists community_auto_restrict_if_threshold(text, uuid, int);
drop function if exists community_apply_content_action(text, text, uuid, text, text, uuid);
alter table moderation_actions drop column if exists actor;
alter table moderation_actions drop constraint if exists moderation_actions_target_id_check;
alter table moderation_actions drop constraint if exists moderation_actions_action_check;
alter table moderation_actions drop constraint if exists moderation_actions_target_type_check;
alter table moderation_actions alter column target_id set not null;
alter table moderation_actions add constraint moderation_actions_action_check
  ${CHECK_ACTION_B1};
alter table moderation_actions add constraint moderation_actions_target_type_check
  ${CHECK_TARGET_B1};`;

// 5.4.3 0003 の down + (HQ の補足)voter_id の set not null。
const DOWN_0003 = String.raw`drop trigger trg_poll_votes_immutable on poll_votes;
drop trigger trg_post_predictions_immutable on post_predictions;
create trigger trg_post_predictions_immutable before update or delete on post_predictions
  for each row execute function community_reject_mutation();
create trigger trg_poll_votes_immutable before update or delete on poll_votes
  for each row execute function community_reject_mutation();
drop function if exists community_erase_user(uuid, text);
drop function if exists community_guard_vote_mutation();
drop function if exists community_guard_prediction_mutation();
alter table poll_votes alter column voter_id set not null;
drop index post_predictions_author_event_pair_window_key;
alter table post_predictions add constraint post_predictions_author_event_pair_window_key
  unique (author_id, event_id, fx_pair_id, window_minutes);
delete from community_authors where id = '00000000-0000-4000-8000-000000000b7a';`;

// 5.4.1 0002 の down。
const DOWN_0002 = String.raw`drop function if exists community_delete_comment(uuid, uuid);
drop function if exists community_edit_post(uuid, uuid, text, text, int);`;

// 5.4.2 0001 の down。
const DOWN_0001 = String.raw`drop function if exists community_adjust_comment_count(uuid, int);
drop function if exists community_unsave_post(uuid, uuid);
drop function if exists community_save_post(uuid, uuid);
drop function if exists community_unlike_post(uuid, uuid);
drop function if exists community_like_post(uuid, uuid);
drop function if exists community_insert_comment(uuid, uuid, text, text, int, int, int);
drop function if exists community_insert_post(uuid, text, text, text, uuid, uuid, text, text, int, int, int, int);
drop table if exists community_settings, terms_versions, community_beta_members, community_filter_terms, moderation_notices, moderation_actions, blocks, reports, poll_votes, poll_options, polls, saves, likes, comments, post_revisions, post_predictions, posts, community_authors cascade;
drop function if exists community_reject_mutation();
drop function if exists community_limit(text);`;

// 5.4.7 全撤去(begin / commit を除く)。
const REMOVAL = String.raw`drop view if exists community_open_reports;
drop table if exists admin_access_log, community_admin_tokens, community_settings, terms_versions, community_beta_members, community_filter_terms,
  moderation_notices, moderation_actions, blocks, reports, poll_votes, poll_options, polls, saves, likes, comments, post_revisions, post_predictions, posts, community_authors cascade;
drop function if exists community_allowlist_remove(uuid, text, text);
drop function if exists community_allowlist_add(uuid, text, text, text);
drop function if exists community_purge_old_audit_log();
drop function if exists community_revoke_admin_token(uuid, text, text);
drop function if exists community_create_admin_token(text, text, text[], timestamptz, text, text);
drop function if exists community_lift_expired_restriction(uuid);
drop function if exists community_set_write_mode(text, text, text);
drop function if exists community_dismiss_report(uuid, text, text, text);
drop function if exists community_apply_user_action(text, uuid, text, text, uuid, text, boolean, int);
drop function if exists community_apply_content_action(text, text, uuid, text, text, uuid, text, boolean);
drop function if exists community_set_write_mode(text, text);
drop function if exists community_dismiss_report(uuid, text, text);
drop function if exists community_apply_user_action(text, uuid, text, text, uuid);
drop function if exists community_apply_content_action(text, text, uuid, text, text, uuid);
drop function if exists community_auto_restrict_if_threshold(text, uuid, int);
drop function if exists community_moderation_actions_append_only();
drop function if exists community_admin_access_log_append_only();
drop function if exists community_moderation_actor_defaults();
drop function if exists community_erase_user(uuid, text);
drop function if exists community_guard_vote_mutation();
drop function if exists community_guard_prediction_mutation();
drop function if exists community_delete_comment(uuid, uuid);
drop function if exists community_edit_post(uuid, uuid, text, text, int);
drop function if exists community_adjust_comment_count(uuid, int);
drop function if exists community_unsave_post(uuid, uuid);
drop function if exists community_save_post(uuid, uuid);
drop function if exists community_unlike_post(uuid, uuid);
drop function if exists community_like_post(uuid, uuid);
drop function if exists community_insert_comment(uuid, uuid, text, text, int, int, int);
drop function if exists community_insert_post(uuid, text, text, text, uuid, uuid, text, text, int, int, int, int);
drop function if exists community_reject_mutation();
drop function if exists community_limit(text);`;

// ---------------------------------------------------------------------------
// 安全確認と 0005 の関数の抜き出し
// ---------------------------------------------------------------------------
// トランザクション制御(commit など)が混ざると rollback できなくなる。流す前に弾く。
const TX_LINE = /^\s*(begin|commit|rollback|start\s+transaction|savepoint\s+\S+|release\s+\S+)\s*;\s*$/im;
function assertNoTxControl(name, sql) {
  // コメント行は除く。plpgsql の本体の begin(セミコロン無し)・end; は対象外(begin; commit; rollback; start transaction; savepoint だけを弾く)。
  const noComments = sql
    .split('\n')
    .filter((l) => !/^\s*--/.test(l))
    .join('\n');
  const m = TX_LINE.exec(noComments);
  if (m) throw new Error(`${name} contains transaction control: ${m[0].trim()}`);
}

function readMigration(key) {
  const src = readFileSync(resolve(migDir, MIG[key]), 'utf8').replace(/\r\n/g, '\n');
  assertNoTxControl(MIG[key], src);
  return src;
}

// 0005 のファイルから、B5 の 4 関数(+ 置換していない auto_restrict。create or replace なので再実行しても同じ)と、関数の revoke / grant を抜き出す。
function extractB5Reapply(src) {
  const lines = src.split('\n');
  const start = lines.findIndex((l) => l.startsWith('create or replace function community_apply_content_action('));
  const end = lines.findIndex((l) => l.startsWith('create or replace view community_open_reports'));
  if (start < 0 || end < 0 || end <= start) throw new Error('0005: function section markers not found');
  const fnPart = lines.slice(start, end).join('\n');
  const fnCount = (fnPart.match(/^create or replace function /gm) || []).length;
  const acl = lines.filter((l) => /^(revoke|grant) .* on function community_/.test(l));
  if (fnCount !== 5) throw new Error(`0005: expected 5 functions in the extracted section, found ${fnCount}`);
  if (acl.length !== 10) throw new Error(`0005: expected 10 revoke/grant lines for functions, found ${acl.length}`);
  return { sql: `${fnPart}\n${acl.join('\n')}`, fnCount, aclCount: acl.length };
}

// 各 migration の末尾コメントの down 用 SQL(drop function / view / trigger / index の 1 行文)が、この script の down 用 SQL に含まれているか(コメントとの食い違いの検出)。
function normalize(s) {
  return s
    .replace(/\s+/g, ' ')
    .replace(/\s*([(),;])\s*/g, '$1')
    .trim()
    .toLowerCase();
}
function commentDrift(key, src, downSqlAll) {
  const idx = src.indexOf('down 用 SQL');
  if (idx < 0) return { matched: 0, missing: ["(no 'down 用 SQL' comment found)"] };
  const hay = normalize(downSqlAll);
  let matched = 0;
  const missing = [];
  for (const line of src.slice(idx).split('\n')) {
    const m = /^--\s+(drop\s+(?:function|view|trigger|index)\b[^;]*;)/i.exec(line);
    if (!m) continue;
    if (hay.includes(normalize(m[1]))) matched += 1;
    else missing.push(m[1]);
  }
  return { matched, missing };
}

// ---------------------------------------------------------------------------
// SQL スクリプトの組み立て
// ---------------------------------------------------------------------------
const wrapSelect = (sql, cols) => `select ${cols} from (\n${sql}\n) q`;
const sqlSt = (id) => `\\echo @@ST ${id}\n${wrapSelect(ST, 'no, actual')} order by no;\n`;
const sqlSnap = (id) => `\\echo @@SNAP ${id}\n${wrapSelect(SNAP, 'part, n, fp')} order by part;\n`;
const sqlPre2 = (id) => `\\echo @@PRE2 ${id}\n${wrapSelect(PRE2, 'item, actual')};\n`;
const sqlFp = (side, id) => `create temp table fp_${side}_${id} as\n${FPQ};\n`;
const sqlFpDiff = (id) =>
  `\\echo @@FPDIFF ${id}\n` +
  `select 'down_only' as side, kind, name from (select kind, name, def from fp_d_${id} except select kind, name, def from fp_u_${id}) x\n` +
  `union all select 'up_only', kind, name from (select kind, name, def from fp_u_${id} except select kind, name, def from fp_d_${id}) y order by 1, 2, 3;\n`;
const sqlFpCount = (side, id) => `\\echo @@FPCOUNT ${side}_${id}\nselect count(*) from fp_${side}_${id};\n`;
const sqlStep = (label) => `\\echo @@STEP ${label}\n`;

// 前方の段階: 0001 -> S1, 0002 -> S2, 0003 -> S3, 0005 -> S5, 0006 -> S6, 0007 -> S7。
const UPS = [
  { mig: '0001', id: 'S1' },
  { mig: '0002', id: 'S2' },
  { mig: '0003', id: 'S3' },
  { mig: '0005', id: 'S5' },
  { mig: '0006', id: 'S6' },
  { mig: '0007', id: 'S7' },
];
// 戻す段階(S7 から順に)。to = 戻した後の段階、from = 戻す前の段階。
const DOWNS = [
  { mig: '0007', from: 'S7', to: 'S6' },
  { mig: '0006', from: 'S6', to: 'S5' },
  { mig: '0005', from: 'S5', to: 'S3' },
  { mig: '0003', from: 'S3', to: 'S2' },
  { mig: '0002', from: 'S2', to: 'S1' },
  { mig: '0001', from: 'S1', to: 'S0' },
];

function migPath(key) {
  return resolve(migDir, MIG[key]).replace(/\\/g, '/').replace(/'/g, "''");
}

function main() {
  if (!db) {
    console.log('::error title=down-verify::no DB connection string (argument or DB_URL)');
    process.exit(1);
  }

  // --- 準備(ファイルの確認・down の組み立て) ---
  const srcs = {};
  for (const key of Object.keys(MIG)) srcs[key] = readMigration(key);
  const b5 = extractB5Reapply(srcs['0005']);
  const downSql = {
    '0007': DOWN_0007,
    '0006': `${DOWN_0006_HEAD}\n-- 0005 のファイルから抜き出した B5 の関数の再実行(${b5.fnCount} 関数 + ${b5.aclCount} 行の revoke / grant)\n${b5.sql}`,
    '0005': DOWN_0005,
    '0003': DOWN_0003,
    '0002': DOWN_0002,
    '0001': DOWN_0001,
  };
  for (const [k, v] of Object.entries(downSql)) assertNoTxControl(`down ${k}`, v);
  assertNoTxControl('removal', REMOVAL);

  const drift = {};
  const allDown = Object.values(downSql).join('\n') + '\n' + REMOVAL;
  for (const key of Object.keys(MIG)) drift[key] = commentDrift(key, srcs[key], allDown);
  const driftMissing = Object.entries(drift).flatMap(([k, d]) => d.missing.map((m) => `${k}: ${m}`));
  const driftMatched = Object.values(drift).reduce((a, d) => a + d.matched, 0);

  // --- セッション A: 段階的な down + 往復 ---
  const chainSql = buildChain(downSql);
  console.log('== A. staged down chain S7 -> S0, then forward round trip S0 -> S7 (one transaction, rolled back) ==');
  const A = runPsql(chainSql);

  const base = A.parsed.snap['S7'];
  const results = {}; // 段階ごとの結果(to の id → {status, detail})
  evaluateChain(A, downSql, results);

  // A が途中で失敗した場合: 流していない段階を、全撤去 + 前方の再適用で作って 1 段階ずつ単独で検証する。
  const isolated = {};
  if (A.rc !== 0 || A.spawnError) {
    // 流す前に止まった最初の段階(= 失敗した down)。それより後の段階が「未実行」なので単独で検証する。
    const firstBad = DOWNS.findIndex((d) => results[d.to] && results[d.to].stopped);
    for (let j = firstBad < 0 ? DOWNS.length : firstBad + 1; j < DOWNS.length; j += 1) {
      const d = DOWNS[j];
      console.log(`== A'. isolated check of the ${d.mig} down (removal + forward re-apply, own transaction) ==`);
      const I = runPsql(buildIsolated(d, downSql));
      isolated[d.to] = evaluateIsolated(I, d, base);
    }
  }

  // --- セッション B: 全撤去(5.4.7) ---
  console.log('== B. full removal (5.4.7) in its own transaction, rolled back ==');
  const B = runPsql(buildRemoval());
  const removal = evaluateRemoval(B, base);

  // --- セッション C: rollback できていること ---
  console.log('== C. the DB is back to S7 after all rollbacks ==');
  const C = runPsql(`${sqlSt('post')}${sqlSnap('post')}`);
  const post = evaluatePost(C, base);

  // --- 注釈 ---
  reportAnnotations({
    A,
    results,
    isolated,
    removal,
    post,
    drift: { matched: driftMatched, missing: driftMissing },
    b5,
  });

  flushAnnotations();
  process.exit(failed ? 1 : 0);
}

function buildChain(downSql) {
  let s = 'begin;\n';
  s += sqlSnap('S7') + sqlSt('S7') + sqlFp('d', 'S7');
  for (const d of DOWNS) {
    s += sqlStep(`down ${d.mig}`) + downSql[d.mig] + '\n';
    s += sqlSnap(d.to) + sqlSt(d.to) + sqlFp('d', d.to);
  }
  s += sqlPre2('S0') + sqlFpCount('d', 'S0');
  // 往復: S0 から前方の migration を順に流す。
  s += sqlFp('u', 'S0') + sqlFpDiff('S0');
  for (const u of UPS) {
    s += sqlStep(`up ${u.mig}`) + `\\i '${migPath(u.mig)}'\n`;
    s += sqlSt(`U_${u.id}`) + sqlFp('u', u.id) + sqlFpDiff(u.id);
  }
  s += sqlSnap('U_S7');
  s += 'rollback;\n';
  return s;
}

function buildIsolated(d, downSql) {
  // 全撤去 -> 戻した後の段階 T まで前方に進めて定義を保存 -> 戻す前の段階 P まで進める -> down -> T と比べる。
  let s = 'begin;\n';
  s += sqlStep('removal') + REMOVAL + '\n' + sqlSt('I_S0');
  s += sqlFp('u', 'S0');
  let reached = 'S0';
  const goTo = (target) => {
    while (reached !== target) {
      const next = UPS[reached === 'S0' ? 0 : UPS.findIndex((u) => u.id === reached) + 1];
      s += sqlStep(`up ${next.mig}`) + `\\i '${migPath(next.mig)}'\n`;
      reached = next.id;
      s += sqlFp('u', reached);
    }
  };
  goTo(d.to);
  goTo(d.from);
  s += sqlSt(`I_${d.from}`);
  s += sqlStep(`down ${d.mig}`) + downSql[d.mig] + '\n';
  s += sqlSnap(`I_${d.to}`) + sqlSt(`I_${d.to}`) + sqlFp('d', d.to) + sqlFpDiff(d.to);
  s += 'rollback;\n';
  return s;
}

function buildRemoval() {
  let s = 'begin;\n';
  s += sqlSnap('R_S7') + sqlSt('R_S7');
  s += sqlStep('removal') + REMOVAL + '\n';
  s += sqlSnap('R_S0') + sqlSt('R_S0') + sqlPre2('R_S0') + sqlFp('d', 'R_S0') + sqlFpCount('d', 'R_S0');
  s += 'rollback;\n';
  return s;
}

// ---------------------------------------------------------------------------
// psql の実行と出力の読み取り
// ---------------------------------------------------------------------------
function runPsql(sql) {
  const args = [...psqlPre, db, '-X', '-q', '-v', 'ON_ERROR_STOP=1', '-A', '-t', '-F', '|', '-f', '-'];
  const r = spawnSync(psqlBin, args, { input: sql, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
  const out = {
    rc: r.status,
    spawnError: r.error ? String(r.error.message) : null,
    stdout: r.stdout || '',
    stderr: r.stderr || '',
    parsed: null,
  };
  out.parsed = parseOutput(out.stdout);
  const errLines = out.stderr
    .split('\n')
    .filter((l) => /ERROR|FATAL|could not|psql:/.test(l))
    .map((l) => l.replace(/postgres(ql)?:\/\/\S+/g, '<db-url>'));
  out.errorText = out.spawnError || errLines.slice(0, 4).join(' / ');
  for (const l of out.parsed.log) console.log(l);
  if (out.rc !== 0) console.log(`psql exited with ${out.rc}: ${out.errorText}`);
  return out;
}

function parseOutput(stdout) {
  const p = { st: {}, snap: {}, pre2: {}, fpdiff: {}, fpcount: {}, steps: [], log: [] };
  let cur = null;
  for (const raw of stdout.split('\n')) {
    const line = raw.replace(/\r$/, '');
    if (line === '') continue;
    const m = /^@@(\w+) ?(.*)$/.exec(line);
    if (m) {
      cur = { type: m[1], id: m[2] };
      if (cur.type === 'STEP') p.steps.push(cur.id);
      else if (cur.type === 'ST') p.st[cur.id] = {};
      else if (cur.type === 'SNAP') p.snap[cur.id] = [];
      else if (cur.type === 'PRE2') p.pre2[cur.id] = [];
      else if (cur.type === 'FPDIFF') p.fpdiff[cur.id] = [];
      else if (cur.type === 'FPCOUNT') p.fpcount[cur.id] = null;
      p.log.push(`-- ${cur.type} ${cur.id}`);
      continue;
    }
    if (!cur) continue;
    const cols = line.split('|');
    if (cur.type === 'ST') p.st[cur.id][cols[0]] = cols[1];
    else if (cur.type === 'SNAP') p.snap[cur.id].push(line);
    else if (cur.type === 'PRE2') p.pre2[cur.id].push(cols);
    else if (cur.type === 'FPDIFF') p.fpdiff[cur.id].push(line);
    else if (cur.type === 'FPCOUNT') p.fpcount[cur.id] = Number(cols[0]);
    if (cur.type !== 'FPDIFF' || p.fpdiff[cur.id].length <= 20) p.log.push(`   ${line}`);
  }
  return p;
}

// ---------------------------------------------------------------------------
// 判定
// ---------------------------------------------------------------------------
function compareSt(actual, expected) {
  const bad = [];
  for (let i = 1; i <= 12; i += 1) {
    const a = actual ? actual[String(i)] : undefined;
    if (a !== String(expected[i - 1]))
      bad.push(`no${i} expected ${expected[i - 1]} actual ${a === undefined ? '(none)' : a}`);
  }
  return bad;
}
const snapEq = (a, b) => Array.isArray(a) && Array.isArray(b) && a.length > 0 && a.join('\n') === b.join('\n');

function evaluateChain(A, downSql, results) {
  const p = A.parsed;
  // 前提: 始まりが S7 であること。
  const pre = p.st['S7'] ? compareSt(p.st['S7'], EXPECT.S7) : ['not reached'];
  results.S7 = { status: pre.length === 0 ? 'ok' : 'ng', detail: pre.join('; ') };
  const base = p.snap['S7'];
  const failedStep = A.rc !== 0 ? p.steps[p.steps.length - 1] || 'start' : null;
  let stoppedSeen = false;
  for (const d of DOWNS) {
    const reasons = [];
    let partial = false;
    const reached = !!p.st[d.to];
    if (!reached) {
      // 最初に届かなかった段階 = 失敗した down(ng)。それより後は未実行。
      const stopped = !stoppedSeen && A.rc !== 0;
      stoppedSeen = true;
      results[d.to] = {
        status: stopped ? 'ng' : 'not run',
        stopped,
        detail: failedStep ? `chain stopped at "${failedStep}": ${A.errorText}` : 'not reached',
      };
      continue;
    }
    const st = compareSt(p.st[d.to], EXPECT[d.to]);
    if (st.length) reasons.push(`ST NG (${st.join(', ')})`);
    if (!snapEq(p.snap[d.to], base)) reasons.push('SNAP differs from the start (existing objects changed)');
    const diff = p.fpdiff[d.to];
    if (diff === undefined) {
      // 前方の再適用の前に止まった場合は、定義の比較ができていない(ST と SNAP だけの確認)。
      if (A.rc !== 0) partial = true;
      else reasons.push('definition comparison with the forward-built state not run');
    } else if (diff.length > 0)
      reasons.push(
        `definitions differ from forward-built ${d.to}: ${diff.slice(0, 6).join(', ')}${diff.length > 6 ? ` (+${diff.length - 6})` : ''}`,
      );
    results[d.to] = { status: reasons.length ? 'ng' : partial ? 'partial' : 'ok', detail: reasons.join('; ') };
  }
  // S0 の名前の残り(PRE-2 の 7 行)と、残った定義の数。
  const res = [];
  const pre2 = p.pre2['S0'];
  if (pre2) for (const [item, actual] of pre2) if (actual !== '0') res.push(`${item}=${actual}`);
  if (p.fpcount['d_S0'] > 0) res.push(`${p.fpcount['d_S0']} definitions left`);
  if (res.length) {
    results.S0 = {
      status: 'ng',
      detail: `${results.S0 ? results.S0.detail : ''}; residual: ${res.join(', ')}`.replace(/^; /, ''),
    };
  }
  // 往復(前方の再適用)の ST。
  const rt = [];
  for (const u of UPS) {
    const id = `U_${u.id}`;
    if (!p.st[id]) {
      rt.push(`${u.id} not reached`);
      continue;
    }
    const bad = compareSt(p.st[id], EXPECT[u.id]);
    if (bad.length) rt.push(`${u.id}: ${bad.join(', ')}`);
  }
  const snapFinal = p.snap['U_S7'];
  const startFp = p.fpdiff['S7'];
  results.roundtrip = {
    status: rt.length === 0 && snapEq(snapFinal, base) && startFp !== undefined && startFp.length === 0 ? 'ok' : 'ng',
    detail:
      (A.rc !== 0 ? `psql: ${A.errorText}; ` : '') +
      (rt.join('; ') ||
        (!snapEq(snapFinal, base)
          ? 'SNAP after the round trip differs from the start'
          : startFp === undefined
            ? 'not run'
            : startFp.length
              ? `S7 definitions differ from the start: ${startFp.slice(0, 6).join(', ')}`
              : '')),
  };
}

function evaluateIsolated(I, d, base) {
  const p = I.parsed;
  const reasons = [];
  if (!p.st['I_S0']) return { status: 'ng', detail: `session stopped before the down: ${I.errorText}` };
  const s0 = compareSt(p.st['I_S0'], EXPECT.S0);
  if (s0.length) reasons.push(`removal did not reach S0 (${s0.join(', ')})`);
  const pre = p.st[`I_${d.from}`] ? compareSt(p.st[`I_${d.from}`], EXPECT[d.from]) : ['not reached'];
  if (pre.length) reasons.push(`forward re-apply did not reach ${d.from} (${pre.join(', ')})`);
  if (!p.st[`I_${d.to}`]) return { status: 'ng', detail: `${d.mig} down failed: ${I.errorText}` };
  const st = compareSt(p.st[`I_${d.to}`], EXPECT[d.to]);
  if (st.length) reasons.push(`ST NG (${st.join(', ')})`);
  if (!snapEq(p.snap[`I_${d.to}`], base)) reasons.push('SNAP differs from the start');
  const diff = p.fpdiff[d.to];
  if (diff === undefined) reasons.push('definition comparison not run');
  else if (diff.length) reasons.push(`definitions differ from forward-built ${d.to}: ${diff.slice(0, 6).join(', ')}`);
  return { status: reasons.length ? 'ng' : 'ok', detail: reasons.join('; ') };
}

function evaluateRemoval(B, base) {
  const p = B.parsed;
  if (!p.st['R_S0']) return { status: 'ng', detail: `full removal failed: ${B.errorText}` };
  const reasons = [];
  const s7 = compareSt(p.st['R_S7'], EXPECT.S7);
  if (s7.length) reasons.push(`start is not S7 (${s7.join(', ')})`);
  const s0 = compareSt(p.st['R_S0'], EXPECT.S0);
  if (s0.length) reasons.push(`ST NG (${s0.join(', ')})`);
  if (!snapEq(p.snap['R_S0'], base || p.snap['R_S7'])) reasons.push('SNAP differs from the start');
  const left = (p.pre2['R_S0'] || []).filter(([, a]) => a !== '0').map(([i, a]) => `${i}=${a}`);
  if (left.length) reasons.push(`residual names: ${left.join(', ')}`);
  if (p.fpcount['d_R_S0'] > 0) reasons.push(`${p.fpcount['d_R_S0']} definitions left`);
  return { status: reasons.length ? 'ng' : 'ok', detail: reasons.join('; ') };
}

function evaluatePost(C, base) {
  const p = C.parsed;
  if (!p.st['post']) return { status: 'ng', detail: `could not read the DB: ${C.errorText}` };
  const reasons = [];
  const st = compareSt(p.st['post'], EXPECT.S7);
  if (st.length) reasons.push(`ST is not S7 (${st.join(', ')})`);
  if (base && !snapEq(p.snap['post'], base)) reasons.push('SNAP differs from the start');
  return { status: reasons.length ? 'ng' : 'ok', detail: reasons.join('; ') };
}

// ---------------------------------------------------------------------------
// 注釈の組み立て(10 件以内)
// ---------------------------------------------------------------------------
function reportAnnotations({ A, results, isolated, removal, post, drift, b5 }) {
  if (A.spawnError) {
    note('error', 'down-verify', `could not run psql: ${A.errorText}`);
    return;
  }
  const label = {
    S6: 'S6 (0007 down)',
    S5: 'S5 (0006 down + B5 re-run)',
    S3: 'S3 (0005 down)',
    S2: 'S2 (0003 down)',
    S1: 'S1 (0002 down)',
    S0: 'S0 (0001 down = no community tables)',
  };
  const expectText = (id) => `ST ${EXPECT[id].join('/')}`;
  if (results.S7 && results.S7.status !== 'ok') {
    note('error', 'S7 start', `the DB is not in the expected S7 state before the downs: ${results.S7.detail}`);
  }
  for (const d of DOWNS) {
    const r = results[d.to];
    const iso = isolated[d.to];
    if (r.status === 'ok') {
      note(
        'notice',
        label[d.to],
        `OK: ${expectText(d.to)} matched, SNAP unchanged, definitions equal to the forward-built ${d.to}`,
      );
    } else if (r.status === 'partial') {
      note(
        'notice',
        label[d.to],
        `${expectText(d.to)} matched and SNAP unchanged; definition comparison skipped because the chain stopped before the round trip`,
      );
    } else if (r.status === 'not run' && iso) {
      note(
        iso.status === 'ok' ? 'notice' : 'error',
        label[d.to],
        `chain did not reach this stage (${r.detail}); isolated check ${iso.status === 'ok' ? 'OK' : 'NG: ' + iso.detail}`,
      );
    } else {
      note(
        'error',
        label[d.to],
        `NG: ${r.detail}${iso ? `; isolated check ${iso.status === 'ok' ? 'OK' : 'NG: ' + iso.detail}` : ''}`,
      );
    }
  }
  const rt = results.roundtrip;
  note(
    rt && rt.status === 'ok' ? 'notice' : 'error',
    'round trip',
    rt && rt.status === 'ok'
      ? 'OK: re-applying 0001..0007 from S0 reached S1/S2/S3/S5/S6/S7 with ST matching; S7 definitions and SNAP equal to the start'
      : `NG: ${rt ? rt.detail : 'not run'}`,
  );
  note(
    removal.status === 'ok' ? 'notice' : 'error',
    'full removal 5.4.7',
    removal.status === 'ok'
      ? 'OK: ST matches S0 (all community objects gone), SNAP unchanged, no residual names'
      : `NG: ${removal.detail}`,
  );
  const driftOk = drift.missing.length === 0;
  note(
    post.status === 'ok' && driftOk ? 'notice' : 'error',
    'rollback and comment drift',
    `${post.status === 'ok' ? 'OK: after all rollbacks the DB is S7 with SNAP unchanged' : `NG: ${post.detail}`}; ${driftOk ? `OK: ${drift.matched} drop statements in the migration comments all appear in the down SQL` : `NG: comment down statements missing from the script: ${drift.missing.join(' / ')}`}`,
  );
  // 補足の項目(HQ の補足)の判定。
  const item = (ids) =>
    ids.every((i) => results[i] && results[i].status === 'ok')
      ? 'OK'
      : ids.every((i) => results[i] && (results[i].status === 'ok' || results[i].status === 'partial'))
        ? 'OK(ST only)'
        : ids.some((i) => results[i] && results[i].status === 'ng')
          ? 'NG'
          : isolatedStatus(ids);
  const isolatedStatus = (ids) =>
    ids.every((i) => (results[i] && results[i].status === 'ok') || (isolated[i] && isolated[i].status === 'ok'))
      ? 'OK(isolated)'
      : 'unverified';
  const summary = [
    `0003 set not null: ${item(['S2'])}`,
    `0005 check restore: ${item(['S3'])}`,
    `0006 check restore: ${item(['S5'])}`,
    `B5 function re-run (extracted from 0005, ${b5.fnCount} functions): ${item(['S5'])}`,
    `0007 check restore: ${item(['S6'])}`,
    `5.4.7 full removal: ${removal.status === 'ok' ? 'OK' : 'NG'}`,
  ].join(' / ');
  note(
    failed ? 'error' : 'notice',
    'down-verify summary',
    `${failed ? 'FAILED' : 'all stages passed'}. ${summary}. This job is separate from the G1 required tests.`,
  );
}

main();

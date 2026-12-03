-- 『みんなの分析』(コミュニティ) Phase 1 / タスク B10b-2(監査ログ方式 A-1): 許可リストの運営用の変更(追加・削除)と監査記録
-- 設計: design_v2_data.txt E.4 方式 c(community_beta_members)、audit_log_comparison.txt 第 3 版(方式 A-1・決定 3 の (ii))。
-- 追加のみ(B1・B2・B5・B11 の migration は変更しない)。DB には適用しない(適用は G2 の承認後)。
-- 20261202000005(B5)・20261202000006(B11)より後に適用する(この migration は B11 の列・trigger・check に依存する)。
-- 旧 20261202000004 は DEV に未適用だったため削除し、この番号に作り直した(0004 は欠番)。表 community_allowlist_audit は作らない。
--
-- 許可リストの監査は moderation_actions に集約する(追記専用 trigger・actor の導出・12 か月の削除は B11 のものをそのまま使う)。
--   - action に allowlist_add / allowlist_remove、target_type に beta_member を足す(target_id = profiles.id。
--     target_type = 'user' の target_id は community_authors.id なので、混ぜないために別の値にする)。
--   - actor_kind / actor_ref は B11 の挿入前 trigger が actor('owner' / 'delegate:<id>')から決める。この migration は渡さない。
--   - before_status / after_status: 追加 absent -> member、削除 member -> absent。
--   - reason_code 列は足さない(reason に note を入れる)。
--
-- この migration が足すもの:
--   1 moderation_actions の check の書き直し(B11 の 14 値 + 2 値、target_type は B11 の 6 値 + beta_member)
--   2 community_allowlist_add(user_id, actor, note, request_id): 認証ユーザーの存在確認 → profiles を(なければ)作る → 追加 → 記録。1 トランザクション。
--   3 community_allowlist_remove(user_id, actor, request_id): 削除 → 記録。1 トランザクション。
-- すべて service_role だけが使える。

alter table moderation_actions drop constraint if exists moderation_actions_action_check;
alter table moderation_actions add constraint moderation_actions_action_check
  check (action in (
    'hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report',
    'approve', 'auto_restrict', 'kill_switch', 'token_create', 'token_revoke',
    'allowlist_add', 'allowlist_remove'
  ));
alter table moderation_actions drop constraint if exists moderation_actions_target_type_check;
alter table moderation_actions add constraint moderation_actions_target_type_check
  check (target_type in ('post', 'comment', 'user', 'poll', 'setting', 'token', 'beta_member'));

-- 追加。戻り値 = 新しく追加したら true、すでにあれば false(冪等。すでにあるときは記録しない)。
-- auth.users に user_id が無いときは P0404(→ 404)。profiles が無ければ作る(FK の失敗を防ぐ)。
create or replace function community_allowlist_add(
  p_user_id uuid,
  p_actor text,
  p_note text,
  p_request_id text default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_inserted int;
begin
  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    raise exception 'user not found' using errcode = 'P0404';
  end if;
  insert into profiles (id) values (p_user_id) on conflict (id) do nothing;
  insert into community_beta_members (user_id, added_by, note) values (p_user_id, p_actor, p_note)
    on conflict (user_id) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then
    return false;
  end if;
  insert into moderation_actions (action, target_type, target_id, reason, actor, before_status, after_status, request_id)
    values ('allowlist_add', 'beta_member', p_user_id, p_note, p_actor, 'absent', 'member', p_request_id);
  return true;
end;
$$;

-- 削除。戻り値 = 削除したら true、無ければ false(冪等。無いときは記録しない)。
create or replace function community_allowlist_remove(p_user_id uuid, p_actor text, p_request_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_deleted int;
begin
  delete from community_beta_members m where m.user_id = p_user_id;
  get diagnostics v_deleted = row_count;
  if v_deleted = 0 then
    return false;
  end if;
  insert into moderation_actions (action, target_type, target_id, actor, before_status, after_status, request_id)
    values ('allowlist_remove', 'beta_member', p_user_id, p_actor, 'member', 'absent', p_request_id);
  return true;
end;
$$;

revoke all on function community_allowlist_add(uuid, text, text, text) from public, anon, authenticated;
grant execute on function community_allowlist_add(uuid, text, text, text) to service_role;
revoke all on function community_allowlist_remove(uuid, text, text) from public, anon, authenticated;
grant execute on function community_allowlist_remove(uuid, text, text) to service_role;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない):
--   drop function if exists community_allowlist_remove(uuid, text, text);
--   drop function if exists community_allowlist_add(uuid, text, text, text);
--   (moderation_actions の check は、allowlist_* / beta_member の行を消してから B11 の定義に戻す。追記専用 trigger があるので、
--    行の削除は 12 か月経過後の purge 以外では行えない。実質は check を戻さず残す)
-- ---------------------------------------------------------------------------

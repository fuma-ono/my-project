-- 『みんなの分析』(コミュニティ) Phase 1 / タスク B11: 管理者の権限分離(代行者の低権限トークン・監査ログの強化)
-- 設計: admin_design.txt 2〜4 章、first_batch_task_cards.txt 13 章(B11)。B5 の基本の /admin(20261202000005)の上に積む。
-- 追加のみ(B1・B2・B5 の migration は変更しない)。DB には適用しない(適用は G2 の承認後)。20261202000005 より後に適用する。
--
-- この migration が足すもの:
--   1 community_admin_tokens(代行者のトークン。ハッシュだけ保存。有効な行は同時に 1 件まで)
--   2 moderation_actions: actor_kind / actor_ref / before_status / after_status / request_id、追記専用の trigger
--   3 admin_access_log(代行者が個人データ(本文)を読んだ記録。IP は保存しない。追記専用)
--   4 B5 の運営の関数を、権限(オーナーだけの操作)・before/after・request_id つきに置き換える(古い引数の版は drop)
--   5 community_authors.restricted_until(期限つきの一時制限。代行者は最長 7 日)と、期限切れの解除関数
--   6 トークンの発行・失効の関数(1 トランザクションで監査ログつき)、12 か月を過ぎた記録の削除関数
-- すべて service_role だけが使える。物理削除の経路(管理 API から)は作らない。

-- ---------------------------------------------------------------------------
-- 1 代行者のトークン。平文は保存しない(token_hash = HMAC-SHA256(サーバーの秘密 ADMIN_TOKEN_PEPPER, トークン) の hex)。
--   scopes は代行者に許すものだけ(オーナーだけのスコープは CHECK で入らない)。
-- ---------------------------------------------------------------------------
create table community_admin_tokens (
  id uuid primary key default gen_random_uuid(),
  role text not null default 'DELEGATE' check (role = 'DELEGATE'),
  label text not null check (char_length(label) between 1 and 40),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  scopes text[] not null check (
    cardinality(scopes) >= 1
    and scopes <@ array[
      'reports:read', 'posts:hide', 'posts:restore', 'users:restrict', 'allowlist:edit', 'notices:send',
      'kill-switch:pause'
    ]::text[]
  ),
  created_by text not null default 'owner',
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  last_used_at timestamptz,
  check (expires_at > created_at)
);
-- 失効していないトークンは同時に 1 件まで(ベータ中の代行者は 1 人)。期限切れで失効していない行は、発行の関数が先に失効させる。
create unique index uq_community_admin_tokens_one_unrevoked on community_admin_tokens(role) where revoked_at is null;

-- ---------------------------------------------------------------------------
-- 2 moderation_actions の強化
-- ---------------------------------------------------------------------------
alter table moderation_actions drop constraint if exists moderation_actions_action_check;
alter table moderation_actions add constraint moderation_actions_action_check
  check (action in (
    'hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report',
    'approve', 'auto_restrict', 'kill_switch', 'token_create', 'token_revoke'
  ));
alter table moderation_actions drop constraint if exists moderation_actions_target_type_check;
alter table moderation_actions add constraint moderation_actions_target_type_check
  check (target_type in ('post', 'comment', 'user', 'poll', 'setting', 'token'));

alter table moderation_actions add column if not exists actor_kind text;
alter table moderation_actions add column if not exists actor_ref text;
alter table moderation_actions add column if not exists before_status text check (char_length(before_status) <= 100);
alter table moderation_actions add column if not exists after_status text check (char_length(after_status) <= 100);
alter table moderation_actions add column if not exists request_id text check (char_length(request_id) <= 100);

-- 既存の行(B5 まで)の actor から actor_kind / actor_ref を埋める。追記専用の trigger を作る前に行う。
update moderation_actions set
  actor_kind = case when actor = 'owner' then 'OWNER' else 'SYSTEM' end,
  actor_ref = coalesce(actor, 'system')
where actor_kind is null;

-- actor の書き方(関数・アプリが渡す): 'owner' / 'delegate:<community_admin_tokens.id>' / それ以外 = SYSTEM('filter'・'auto-restrict' など)。
-- 挿入時に actor_kind / actor_ref を actor から決める(アプリが別に渡さない = 食い違いが起きない)。
create or replace function community_moderation_actor_defaults()
returns trigger
language plpgsql
as $$
begin
  if new.actor_kind is null then
    if new.actor = 'owner' then
      new.actor_kind := 'OWNER';
      new.actor_ref := 'owner';
    elsif new.actor like 'delegate:%' then
      new.actor_kind := 'DELEGATE';
      new.actor_ref := substr(new.actor, char_length('delegate:') + 1);
    else
      new.actor_kind := 'SYSTEM';
      new.actor_ref := coalesce(new.actor, 'system');
    end if;
  end if;
  return new;
end;
$$;

create trigger trg_moderation_actions_actor_defaults
  before insert on moderation_actions
  for each row execute function community_moderation_actor_defaults();

alter table moderation_actions alter column actor_kind set not null;
alter table moderation_actions alter column actor_ref set not null;
alter table moderation_actions add constraint moderation_actions_actor_kind_check
  check (actor_kind in ('OWNER', 'DELEGATE', 'SYSTEM'));

-- 追記専用: UPDATE・DELETE・TRUNCATE を拒否する。例外は 2 つだけ。
--   (a) reports の行の削除による report_id の set null(外部キーの動作。他の列は変わらない)
--   (b) 12 か月を過ぎた行の削除。community_purge_old_audit_log() が community.audit_purge = 'on' を設定したときだけ
create or replace function community_moderation_actions_append_only()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'UPDATE' then
    if new.report_id is null and old.report_id is not null
       and (to_jsonb(new) - 'report_id') = (to_jsonb(old) - 'report_id') then
      return new;
    end if;
  elsif tg_op = 'DELETE' then
    if coalesce(current_setting('community.audit_purge', true), '') = 'on'
       and old.created_at < now() - interval '12 months' then
      return old;
    end if;
  end if;
  raise exception '% is append-only: % is not allowed', tg_table_name, tg_op
    using errcode = 'restrict_violation';
end;
$$;

create trigger trg_moderation_actions_append_only
  before update or delete on moderation_actions
  for each row execute function community_moderation_actions_append_only();
create trigger trg_moderation_actions_no_truncate
  before truncate on moderation_actions
  for each statement execute function community_moderation_actions_append_only();

-- ---------------------------------------------------------------------------
-- 3 admin_access_log: 代行者が本文などの個人データを読んだ事実(委託先の監督のため)。IP・端末情報は保存しない。
-- ---------------------------------------------------------------------------
create table admin_access_log (
  id uuid primary key default gen_random_uuid(),
  token_id uuid not null,
  route text not null check (char_length(route) <= 100),
  target_type text check (target_type in ('post', 'comment', 'user', 'report')),
  target_id uuid,
  request_id text check (char_length(request_id) <= 100),
  created_at timestamptz not null default now()
);
create index idx_admin_access_log_token_created on admin_access_log(token_id, created_at desc);

create or replace function community_admin_access_log_append_only()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'DELETE'
     and coalesce(current_setting('community.audit_purge', true), '') = 'on'
     and old.created_at < now() - interval '12 months' then
    return old;
  end if;
  raise exception '% is append-only: % is not allowed', tg_table_name, tg_op
    using errcode = 'restrict_violation';
end;
$$;

create trigger trg_admin_access_log_append_only
  before update or delete on admin_access_log
  for each row execute function community_admin_access_log_append_only();
create trigger trg_admin_access_log_no_truncate
  before truncate on admin_access_log
  for each statement execute function community_admin_access_log_append_only();

-- ---------------------------------------------------------------------------
-- 5 期限つきの一時制限
-- ---------------------------------------------------------------------------
alter table community_authors add column if not exists restricted_until timestamptz;
alter table community_authors add constraint community_authors_restricted_until_check
  check (restricted_until is null or status in ('muted', 'suspended'));

-- 期限が切れた一時制限を解除する(利用者の次のアクセスで B2 の getAuthorByUserId が呼ぶ)。戻り値 true = 解除した。
create or replace function community_lift_expired_restriction(p_author_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_old text;
begin
  select a.status into v_old from community_authors a
    where a.id = p_author_id and a.status in ('muted', 'suspended')
      and a.restricted_until is not null and a.restricted_until <= now()
    for update;
  if v_old is null then
    return false;
  end if;
  update community_authors set status = 'active', restricted_until = null where id = p_author_id;
  insert into moderation_actions (action, target_type, target_id, reason, actor, before_status, after_status)
    values ('restore', 'user', p_author_id, 'restriction expired', 'system:restriction-expired', v_old, 'active');
  return true;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4 B5 の運営の関数の置き換え(引数が増えるので古い版は drop)。
--   p_is_owner: false(既定)= 代行者。オーナーだけの操作は P0403(FORBIDDEN)。
--   代行者に許さないこと: 永久停止(ban)、banned の利用者の復帰・制限の上書き、オーナーが期限なしで付けた制限の短縮、
--                         オーナーが removed にした投稿・コメントの復元、期限なし・8 日以上の一時制限。
-- ---------------------------------------------------------------------------
drop function if exists community_apply_content_action(text, text, uuid, text, text, uuid);
drop function if exists community_apply_user_action(text, uuid, text, text, uuid);
drop function if exists community_dismiss_report(uuid, text, text);
drop function if exists community_set_write_mode(text, text);

create or replace function community_apply_content_action(
  p_action text,
  p_target_type text,
  p_target_id uuid,
  p_actor text,
  p_reason text,
  p_report_id uuid,
  p_request_id text default null,
  p_is_owner boolean default false
)
returns table (previous_status text, new_status text, author_id uuid)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_old text;
  v_new text;
  v_author uuid;
  v_post uuid;
begin
  if p_target_type not in ('post', 'comment') then
    raise exception 'invalid content target type' using errcode = '22023';
  end if;
  if p_action not in ('hide', 'remove', 'restore', 'approve', 'auto_restrict') then
    raise exception 'invalid content action' using errcode = '22023';
  end if;
  if not p_is_owner and p_action = 'remove' then
    raise exception 'owner only' using errcode = 'P0403', hint = 'OWNER_ONLY';
  end if;

  if p_target_type = 'post' then
    select p.status, p.author_id into v_old, v_author from posts p where p.id = p_target_id for update;
  else
    select c.status, c.author_id, c.post_id into v_old, v_author, v_post from comments c where c.id = p_target_id for update;
  end if;
  if v_old is null then
    raise exception 'target not found' using errcode = 'P0404';
  end if;
  -- オーナーが removed にしたものの復元はオーナーだけ
  if not p_is_owner and p_action = 'restore' and v_old = 'removed' then
    raise exception 'owner only' using errcode = 'P0403', hint = 'OWNER_ONLY';
  end if;

  v_new := case
    when p_action = 'hide' and v_old in ('published', 'held', 'restricted') then 'hidden'
    when p_action = 'remove' and v_old in ('published', 'held', 'restricted', 'hidden') then 'removed'
    when p_action = 'restore' and v_old in ('hidden', 'restricted', 'removed') then 'published'
    when p_action = 'approve' and v_old = 'held' then 'published'
    when p_action = 'auto_restrict' and v_old = 'published' then 'restricted'
    else null
  end;
  if v_new is null then
    raise exception 'invalid status transition' using errcode = 'P0409', hint = 'INVALID_TRANSITION';
  end if;

  if p_target_type = 'post' then
    update posts set status = v_new where id = p_target_id;
  else
    update comments set status = v_new where id = p_target_id;
    if v_old = 'published' and v_new <> 'published' then
      update posts set comment_count = greatest(comment_count - 1, 0) where id = v_post;
    elsif v_old <> 'published' and v_new = 'published' then
      update posts set comment_count = comment_count + 1 where id = v_post;
    end if;
  end if;

  insert into moderation_actions (action, target_type, target_id, report_id, reason, actor, before_status, after_status, request_id)
    values (p_action, p_target_type, p_target_id, p_report_id, left(p_reason, 300), p_actor, v_old, v_new, p_request_id);

  if p_action in ('hide', 'remove') then
    update reports set status = 'actioned'
      where target_type = p_target_type and target_id = p_target_id and status = 'open';
  elsif p_action = 'restore' then
    update reports set status = 'dismissed'
      where target_type = p_target_type and target_id = p_target_id and status = 'open';
  end if;

  return query select v_old, v_new, v_author;
end;
$$;

create or replace function community_apply_user_action(
  p_action text,
  p_author_id uuid,
  p_actor text,
  p_reason text,
  p_report_id uuid,
  p_request_id text default null,
  p_is_owner boolean default false,
  p_duration_days int default null
)
returns table (previous_status text, new_status text, user_id uuid)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_old text;
  v_old_until timestamptz;
  v_user uuid;
  v_new text;
  v_until timestamptz;
begin
  if p_action not in ('warn', 'mute', 'suspend', 'ban', 'restore') then
    raise exception 'invalid user action' using errcode = '22023';
  end if;
  if p_duration_days is not null and (p_duration_days < 1 or p_duration_days > 365) then
    raise exception 'invalid duration' using errcode = '22023';
  end if;
  if p_duration_days is not null and p_action not in ('mute', 'suspend') then
    raise exception 'duration applies to mute / suspend only' using errcode = '22023';
  end if;
  if not p_is_owner then
    if p_action = 'ban' then
      raise exception 'owner only' using errcode = 'P0403', hint = 'OWNER_ONLY';
    end if;
    if p_action in ('mute', 'suspend') and (p_duration_days is null or p_duration_days > 7) then
      raise exception 'a delegate restriction needs a duration of 1 to 7 days' using errcode = '22023';
    end if;
  end if;

  select a.status, a.restricted_until, a.user_id into v_old, v_old_until, v_user
    from community_authors a where a.id = p_author_id for update;
  if v_old is null or v_user is null then
    raise exception 'target not found' using errcode = 'P0404';
  end if;
  if not p_is_owner then
    if v_old = 'banned' and p_action in ('mute', 'suspend', 'restore') then
      raise exception 'owner only' using errcode = 'P0403', hint = 'OWNER_ONLY';
    end if;
    -- オーナーが期限なしで付けた制限を、代行者が期限つきに置き換えて短くしない
    if v_old in ('muted', 'suspended') and v_old_until is null and p_action in ('mute', 'suspend') then
      raise exception 'owner only' using errcode = 'P0403', hint = 'OWNER_ONLY';
    end if;
  end if;

  v_new := case p_action
    when 'warn' then v_old
    when 'mute' then 'muted'
    when 'suspend' then 'suspended'
    when 'ban' then 'banned'
    else 'active'
  end;
  v_until := case
    when p_action in ('mute', 'suspend') and p_duration_days is not null then now() + make_interval(days => p_duration_days)
    when p_action = 'warn' then v_old_until
    else null
  end;
  if v_new <> v_old or v_until is distinct from v_old_until then
    update community_authors set status = v_new, restricted_until = v_until where id = p_author_id;
  end if;
  insert into moderation_actions (action, target_type, target_id, report_id, reason, actor, before_status, after_status, request_id)
    values (p_action, 'user', p_author_id, p_report_id, left(p_reason, 300), p_actor, v_old, v_new, p_request_id);
  if p_action in ('mute', 'suspend', 'ban') then
    update reports set status = 'actioned' where target_type = 'user' and target_id = p_author_id and status = 'open';
  end if;
  return query select v_old, v_new, v_user;
end;
$$;

create or replace function community_dismiss_report(
  p_report_id uuid,
  p_actor text,
  p_reason text,
  p_request_id text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_status text;
  v_type text;
  v_target uuid;
begin
  select r.status, r.target_type, r.target_id into v_status, v_type, v_target
    from reports r where r.id = p_report_id for update;
  if v_status is null then
    raise exception 'report not found' using errcode = 'P0404';
  end if;
  if v_status <> 'open' then
    raise exception 'report is not open' using errcode = 'P0409', hint = 'INVALID_TRANSITION';
  end if;
  update reports set status = 'dismissed' where id = p_report_id;
  insert into moderation_actions (action, target_type, target_id, report_id, reason, actor, before_status, after_status, request_id)
    values ('dismiss_report', v_type, v_target, p_report_id, left(p_reason, 300), p_actor, 'open', 'dismissed', p_request_id);
end;
$$;

-- キルスイッチ。代行者(actor = 'delegate:…')は停止(paused_*)だけ。open(再開)は P0403。戻り値 = 変更前の値。
create or replace function community_set_write_mode(p_mode text, p_actor text, p_request_id text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_old text;
begin
  if p_mode not in ('open', 'paused_posts', 'paused_comments', 'paused_all') then
    raise exception 'invalid write_mode' using errcode = '22023';
  end if;
  if p_mode = 'open' and p_actor like 'delegate:%' then
    raise exception 'resume is owner only' using errcode = 'P0403', hint = 'OWNER_ONLY';
  end if;
  select s.value into v_old from community_settings s where s.key = 'write_mode' for update;
  insert into community_settings (key, value, updated_by) values ('write_mode', p_mode, p_actor)
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by;
  insert into moderation_actions (action, target_type, target_id, reason, actor, before_status, after_status, request_id)
    values ('kill_switch', 'setting', null, 'write_mode: ' || coalesce(v_old, '(none)') || ' -> ' || p_mode,
            p_actor, v_old, p_mode, p_request_id);
  return v_old;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6 トークンの発行・失効(1 トランザクション。監査ログつき。オーナーだけがアプリから呼ぶ)
-- ---------------------------------------------------------------------------
create or replace function community_create_admin_token(
  p_label text,
  p_token_hash text,
  p_scopes text[],
  p_expires_at timestamptz,
  p_created_by text,
  p_request_id text default null
)
returns table (id uuid, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_id uuid;
begin
  perform pg_advisory_xact_lock(hashtext('community_admin_tokens'));
  -- 期限切れで失効していないものは、先に失効させる(有効なものがあるときだけ 409)
  update community_admin_tokens t set revoked_at = now()
    where t.revoked_at is null and t.expires_at <= now();
  if exists (select 1 from community_admin_tokens t where t.revoked_at is null) then
    raise exception 'an active delegate token exists' using errcode = 'P0409', hint = 'ACTIVE_TOKEN_EXISTS';
  end if;
  insert into community_admin_tokens (label, token_hash, scopes, expires_at, created_by)
    values (p_label, p_token_hash, p_scopes, p_expires_at, p_created_by)
    returning community_admin_tokens.id into v_id;
  insert into moderation_actions (action, target_type, target_id, reason, actor, before_status, after_status, request_id)
    values ('token_create', 'token', v_id, left('label: ' || p_label, 300), p_created_by, null, 'active', p_request_id);
  return query select v_id, p_expires_at;
end;
$$;

create or replace function community_revoke_admin_token(p_id uuid, p_actor text, p_request_id text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_revoked timestamptz;
  v_found boolean;
begin
  select true, t.revoked_at into v_found, v_revoked from community_admin_tokens t where t.id = p_id for update;
  if v_found is null then
    raise exception 'token not found' using errcode = 'P0404';
  end if;
  if v_revoked is not null then
    raise exception 'token is already revoked' using errcode = 'P0409', hint = 'ALREADY_REVOKED';
  end if;
  update community_admin_tokens set revoked_at = now() where id = p_id;
  insert into moderation_actions (action, target_type, target_id, reason, actor, before_status, after_status, request_id)
    values ('token_revoke', 'token', p_id, 'revoked', p_actor, 'active', 'revoked', p_request_id);
end;
$$;

-- 12 か月を過ぎた監査ログ・閲覧記録の削除(システムの定期ジョブ用。管理 API からは呼ばない)。戻り値 = 削除した行数。
create or replace function community_purge_old_audit_log()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actions int;
  v_access int;
begin
  perform set_config('community.audit_purge', 'on', true);
  delete from moderation_actions where created_at < now() - interval '12 months';
  get diagnostics v_actions = row_count;
  delete from admin_access_log where created_at < now() - interval '12 months';
  get diagnostics v_access = row_count;
  perform set_config('community.audit_purge', 'off', true);
  return v_actions + v_access;
end;
$$;

-- ---------------------------------------------------------------------------
-- 権限: service_role だけ
-- ---------------------------------------------------------------------------
alter table community_admin_tokens enable row level security;
alter table admin_access_log enable row level security;
revoke all on table community_admin_tokens from anon, authenticated;
revoke all on table admin_access_log from anon, authenticated;

revoke all on function community_apply_content_action(text, text, uuid, text, text, uuid, text, boolean) from public, anon, authenticated;
grant execute on function community_apply_content_action(text, text, uuid, text, text, uuid, text, boolean) to service_role;
revoke all on function community_apply_user_action(text, uuid, text, text, uuid, text, boolean, int) from public, anon, authenticated;
grant execute on function community_apply_user_action(text, uuid, text, text, uuid, text, boolean, int) to service_role;
revoke all on function community_dismiss_report(uuid, text, text, text) from public, anon, authenticated;
grant execute on function community_dismiss_report(uuid, text, text, text) to service_role;
revoke all on function community_set_write_mode(text, text, text) from public, anon, authenticated;
grant execute on function community_set_write_mode(text, text, text) to service_role;
revoke all on function community_lift_expired_restriction(uuid) from public, anon, authenticated;
grant execute on function community_lift_expired_restriction(uuid) to service_role;
revoke all on function community_create_admin_token(text, text, text[], timestamptz, text, text) from public, anon, authenticated;
grant execute on function community_create_admin_token(text, text, text[], timestamptz, text, text) to service_role;
revoke all on function community_revoke_admin_token(uuid, text, text) from public, anon, authenticated;
grant execute on function community_revoke_admin_token(uuid, text, text) to service_role;
revoke all on function community_purge_old_audit_log() from public, anon, authenticated;
grant execute on function community_purge_old_audit_log() to service_role;

-- trigger 関数 3 つ(security invoker)も 0001 の community_reject_mutation と同じく revoke する(grant は付けない)。
-- trigger の発火時は呼び出し側の EXECUTE を確認しないので、revoke しても追記専用・既定値の trigger は動く。
revoke all on function community_moderation_actor_defaults() from public, anon, authenticated;
revoke all on function community_moderation_actions_append_only() from public, anon, authenticated;
revoke all on function community_admin_access_log_append_only() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない):
--   drop function if exists community_purge_old_audit_log();
--   drop function if exists community_revoke_admin_token(uuid, text, text);
--   drop function if exists community_create_admin_token(text, text, text[], timestamptz, text, text);
--   drop function if exists community_lift_expired_restriction(uuid);
--   (B5 の 4 関数は、置き換えた版を drop して 20261202000005 の定義を再実行する)
--   alter table community_authors drop constraint if exists community_authors_restricted_until_check;
--   alter table community_authors drop column if exists restricted_until;
--   drop table if exists admin_access_log;  drop table if exists community_admin_tokens;
--   drop trigger の 4 つ、drop function community_moderation_actions_append_only / community_admin_access_log_append_only / community_moderation_actor_defaults
--   (3 つの trigger 関数の revoke の戻しは不要: drop function でそのまま消える。関数を残す場合だけ grant execute … to public で戻す)
--   alter table moderation_actions drop column actor_kind, actor_ref, before_status, after_status, request_id(action / target_type の CHECK は token 関連の行を消してから戻す)
-- ---------------------------------------------------------------------------

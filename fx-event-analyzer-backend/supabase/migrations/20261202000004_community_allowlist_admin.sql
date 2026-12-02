-- 『みんなの分析』(コミュニティ) Phase 1 / タスク B10b-2: 許可リストの運営用の変更(追加・削除)と監査記録
-- 設計: design_v2_data.txt E.4 方式 c(community_beta_members)、B10a / B10b の報告。タイムスタンプ 20261202000004 は B10 用に予約済み。
-- 追加のみ(B1・B2・B5 の migration は変更しない)。DB には適用しない(適用は G2 の承認後)。
--
-- なぜ moderation_actions に書かないか: B5 の migration(20261202000005)が moderation_actions の action の check を
-- 作り直す(drop + add)ので、この migration(000004、先に走る)で action に値を足しても 000005 に上書きされる。
-- そのため、許可リスト専用の追記用の表 community_allowlist_audit に、変更と同じトランザクションで記録する。
--
-- この migration が足すもの:
--   1 community_allowlist_audit: 追加・削除の記録(誰が・いつ・どの user_id を)。user_id に外部キーは張らない(退会後も記録は残す)。
--   2 community_allowlist_add(user_id, actor, note): 認証ユーザーの存在確認 → profiles を(なければ)作る → 追加 → 記録。1 トランザクション。
--   3 community_allowlist_remove(user_id, actor): 削除 → 記録。1 トランザクション。
-- すべて service_role だけが使える。

create table community_allowlist_audit (
  id uuid primary key default gen_random_uuid(),
  action text not null check (action in ('add', 'remove')),
  user_id uuid not null,
  actor text not null check (char_length(actor) <= 100),
  note text check (char_length(note) <= 200),
  created_at timestamptz not null default now()
);
create index idx_community_allowlist_audit_user on community_allowlist_audit(user_id, created_at desc);

alter table community_allowlist_audit enable row level security;
revoke all on table community_allowlist_audit from public, anon, authenticated;
grant select, insert on table community_allowlist_audit to service_role;

-- 追加。戻り値 = 新しく追加したら true、すでにあれば false(冪等。すでにあるときは記録しない)。
-- auth.users に user_id が無いときは P0404(→ 404)。profiles が無ければ作る(FK の失敗を防ぐ)。
create or replace function community_allowlist_add(p_user_id uuid, p_actor text, p_note text)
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
  insert into community_allowlist_audit (action, user_id, actor, note) values ('add', p_user_id, p_actor, p_note);
  return true;
end;
$$;

-- 削除。戻り値 = 削除したら true、無ければ false(冪等。無いときは記録しない)。
create or replace function community_allowlist_remove(p_user_id uuid, p_actor text)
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
  insert into community_allowlist_audit (action, user_id, actor) values ('remove', p_user_id, p_actor);
  return true;
end;
$$;

revoke all on function community_allowlist_add(uuid, text, text) from public, anon, authenticated;
grant execute on function community_allowlist_add(uuid, text, text) to service_role;
revoke all on function community_allowlist_remove(uuid, text) from public, anon, authenticated;
grant execute on function community_allowlist_remove(uuid, text) to service_role;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない):
--   drop function if exists community_allowlist_remove(uuid, text);
--   drop function if exists community_allowlist_add(uuid, text, text);
--   drop table if exists community_allowlist_audit;
-- ---------------------------------------------------------------------------

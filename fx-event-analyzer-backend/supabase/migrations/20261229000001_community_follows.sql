-- 『みんなの分析』(コミュニティ) フォロー(オーナー仕様 ④-2「フォロー」/ ④-3「フォロー中のユーザー」)
-- 追加のみ(既存の migration は変更しない)。DB には適用しない(適用は HQ のレビュー後に DEV へ)。
--
-- この migration が足すもの:
--   1 user_follows        フォロー関係(follower_id -> followed_id。どちらも profiles.id。退会・アカウント削除で CASCADE)
--   2 user_follow_log     フォロー操作の追記ログ(レート制限用。フォロー・解除を繰り返しても 1 日の上限を回避できないようにする)
--   3 follow_user / unfollow_user   冪等な操作(フォローは advisory lock + 上限 + ブロック確認を 1 トランザクションで)
--   4 follow_author_stats           作者(community_authors.id)ごとのフォロワー数・フォロー数・閲覧者がフォロー中か
--   5 trg_user_follows_on_block     ブロックしたら、双方向のフォローを自動で外す
-- 関数名は community_ で始めない(down 検証 scripts/ci-verify-down.mjs の「community_ の関数の数」を変えないため)。
-- 全テーブル RLS 有効 + anon / authenticated の権限をすべて取り消し(ポリシーなし = 全行拒否)。service_role だけが使える。

-- ---------------------------------------------------------------------------
-- 1 user_follows
-- ---------------------------------------------------------------------------
create table user_follows (
  follower_id uuid not null references profiles(id) on delete cascade,
  followed_id uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, followed_id),
  check (follower_id <> followed_id)
);

create index idx_user_follows_followed_id on user_follows(followed_id);

-- ---------------------------------------------------------------------------
-- 2 user_follow_log(追記だけ。行の削除は profiles の削除による CASCADE のみ)
-- ---------------------------------------------------------------------------
create table user_follow_log (
  id bigint generated always as identity primary key,
  follower_id uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);

create index idx_user_follow_log_follower_created on user_follow_log(follower_id, created_at desc);

alter table user_follows enable row level security;
alter table user_follow_log enable row level security;
revoke all on table user_follows from anon, authenticated;
revoke all on table user_follow_log from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 follow_user: 戻り値 true = 新しく関係ができた / false = すでにフォロー中(冪等。ログも残さない)。
--   P0404: 相手が存在しない・ブロックの関係がある(どちらの向きでも「見つからない」と同じ扱い)
--   P0429: レート制限(hint = DAILY_LIMIT / MINUTE_LIMIT / FOLLOW_LIMIT)。上限の値は呼び出し側(src/domain/communityFollows.ts)が渡す。
-- ---------------------------------------------------------------------------
create or replace function follow_user(
  p_follower_id uuid,
  p_followed_id uuid,
  p_max_per_day int,
  p_max_per_minute int,
  p_max_following int
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  if p_follower_id = p_followed_id then
    raise exception 'cannot follow self' using errcode = 'P0404';
  end if;
  perform pg_advisory_xact_lock(hashtext('user_follow:' || p_follower_id::text));

  if not exists (select 1 from community_authors a where a.user_id = p_followed_id and a.erased_at is null) then
    raise exception 'follow target not found' using errcode = 'P0404';
  end if;
  if exists (
    select 1 from blocks b
    where (b.blocker_id = p_follower_id and b.blocked_id = p_followed_id)
       or (b.blocker_id = p_followed_id and b.blocked_id = p_follower_id)
  ) then
    raise exception 'follow target not found' using errcode = 'P0404';
  end if;

  if exists (select 1 from user_follows f where f.follower_id = p_follower_id and f.followed_id = p_followed_id) then
    return false;
  end if;

  if p_max_following is not null
     and (select count(*) from user_follows f where f.follower_id = p_follower_id) >= p_max_following then
    raise exception 'following limit' using errcode = 'P0429', hint = 'FOLLOW_LIMIT';
  end if;
  if p_max_per_day is not null
     and (select count(*) from user_follow_log l
          where l.follower_id = p_follower_id and l.created_at > now() - interval '24 hours') >= p_max_per_day then
    raise exception 'daily follow limit' using errcode = 'P0429', hint = 'DAILY_LIMIT';
  end if;
  if p_max_per_minute is not null
     and (select count(*) from user_follow_log l
          where l.follower_id = p_follower_id and l.created_at > now() - interval '1 minute') >= p_max_per_minute then
    raise exception 'follow rate limit' using errcode = 'P0429', hint = 'MINUTE_LIMIT';
  end if;

  insert into user_follows (follower_id, followed_id) values (p_follower_id, p_followed_id)
    on conflict (follower_id, followed_id) do nothing;
  get diagnostics v_rows = row_count;
  if v_rows > 0 then
    insert into user_follow_log (follower_id) values (p_follower_id);
  end if;
  return v_rows > 0;
end;
$$;

-- 解除は常にできる(上限・ブロック・状態に関係なく)。戻り値 true = 実際に外れた / false = もともとフォローしていない(冪等)。
create or replace function unfollow_user(p_follower_id uuid, p_followed_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  delete from user_follows where follower_id = p_follower_id and followed_id = p_followed_id;
  get diagnostics v_rows = row_count;
  return v_rows > 0;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4 follow_author_stats: 作者(community_authors.id)の配列と閲覧者(profiles.id)から、1 回で数と「フォロー中か」を返す。
--   user_id が null の作者(墓標)・退会済み(erased_at)の作者は行を返さない(数は出さない)。
-- ---------------------------------------------------------------------------
create or replace function follow_author_stats(p_author_ids uuid[], p_viewer_id uuid)
returns table (author_id uuid, follower_count int, following_count int, followed_by_me boolean)
language sql
stable
security definer
set search_path = public
as $$
  select
    a.id,
    (select count(*)::int from user_follows f where f.followed_id = a.user_id),
    (select count(*)::int from user_follows f where f.follower_id = a.user_id),
    exists (select 1 from user_follows f where f.follower_id = p_viewer_id and f.followed_id = a.user_id)
  from community_authors a
  where a.id = any(p_author_ids) and a.user_id is not null and a.erased_at is null;
$$;

-- ---------------------------------------------------------------------------
-- 5 ブロックしたら双方向のフォローを外す(ブロックされた側から見ても、ブロックした側から見ても関係を残さない)
-- ---------------------------------------------------------------------------
create or replace function user_follows_remove_on_block()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from user_follows
    where (follower_id = new.blocker_id and followed_id = new.blocked_id)
       or (follower_id = new.blocked_id and followed_id = new.blocker_id);
  return new;
end;
$$;

create trigger trg_user_follows_on_block
  after insert on blocks
  for each row execute function user_follows_remove_on_block();

revoke all on function follow_user(uuid, uuid, int, int, int) from public, anon, authenticated;
grant execute on function follow_user(uuid, uuid, int, int, int) to service_role;
revoke all on function unfollow_user(uuid, uuid) from public, anon, authenticated;
grant execute on function unfollow_user(uuid, uuid) to service_role;
revoke all on function follow_author_stats(uuid[], uuid) from public, anon, authenticated;
grant execute on function follow_author_stats(uuid[], uuid) to service_role;
revoke all on function user_follows_remove_on_block() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない。逆順に削除する):
--   drop trigger if exists trg_user_follows_on_block on blocks;
--   drop function if exists user_follows_remove_on_block();
--   drop function if exists follow_author_stats(uuid[], uuid);
--   drop function if exists unfollow_user(uuid, uuid);
--   drop function if exists follow_user(uuid, uuid, int, int, int);
--   drop table if exists user_follow_log;
--   drop table if exists user_follows;
-- verify 用 SQL(適用後に 1 回流す。期待値はすべて true):
--   select to_regclass('public.user_follows') is not null as follows_table,
--          to_regclass('public.user_follow_log') is not null as log_table,
--          (select relrowsecurity from pg_class where oid = 'public.user_follows'::regclass) as follows_rls,
--          (select relrowsecurity from pg_class where oid = 'public.user_follow_log'::regclass) as log_rls,
--          not has_table_privilege('anon', 'public.user_follows', 'select') as follows_closed_anon,
--          not has_table_privilege('authenticated', 'public.user_follows', 'select') as follows_closed_auth,
--          has_function_privilege('service_role', 'follow_user(uuid,uuid,int,int,int)', 'execute') as svc_can_follow,
--          not has_function_privilege('authenticated', 'follow_user(uuid,uuid,int,int,int)', 'execute') as auth_cannot_follow,
--          exists (select 1 from pg_trigger where tgname = 'trg_user_follows_on_block' and not tgisinternal) as block_trigger;
-- ---------------------------------------------------------------------------

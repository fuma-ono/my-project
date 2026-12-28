-- 『みんなの分析』投稿詳細の新デザイン用: コメントのいいね・返信(1 階層)・コメントの並び替え・注目価格帯
-- 追加のみ(既存の migration・既存の community の表・列・関数・trigger は変更しない)。DB には適用しない(適用は HQ のレビュー後に DEV へ)。
--
-- この migration が足すもの:
--   1 comment_likes        コメントへのいいね(comment_id, user_id。コメントの削除・退会で CASCADE)
--   2 comment_replies      返信の関係(返信コメント -> 親コメント。1 階層だけ。返信は comments の行のまま)
--   3 post_focus_bands     投稿の「注目価格帯」(post_id ごとに 0 or 1 行。low < high)
--   4 関数(すべて community_ で始めない = down 検証の「community_ の関数の数」を変えない):
--        comment_like_add / comment_like_remove    冪等(戻り値 true = 実際に変わった)
--        comment_like_stats                         コメントごとのいいね数と閲覧者がいいね済みか
--        comment_reply_counts                       親コメントごとの返信数(閲覧者から見える返信だけ)
--        comment_list_page                          コメント一覧(最上位 / ある親の返信、oldest / latest / popular、キーセットページング)
--        comment_insert_reply                       返信の作成(community_insert_comment を呼ぶ = レート制限・件数は同じ。1 トランザクション)
--        post_insert_with_focus_band                注目価格帯つきの投稿の作成(community_insert_post を呼ぶ。1 トランザクション)
--        post_edit_focus_band                       注目価格帯の変更・削除(community_edit_post と同じ条件: 本人・状態・15 分の窓・予想つきは発表前)
--   投稿者の自己紹介(bio)は community_authors.bio(既に在る列。160 文字以下の CHECK)を使う。アプリ側で 80 文字以下にする。
--
-- 新しい表は community の 20 表の一覧に入れない。down 検証(scripts/ci-verify-down.mjs)の「public の表の総数」「表と列の指紋」「制約の指紋」から
-- この 3 つの表を除いてある(prediction_gradings・user_follows と同じ扱い。community の表を down で落とすと外部キーだけが消えるため)。
-- 全テーブル RLS 有効 + anon / authenticated の権限をすべて取り消し(ポリシーなし = 全行拒否)。service_role だけが使える。

-- ---------------------------------------------------------------------------
-- 1 comment_likes
-- ---------------------------------------------------------------------------
create table comment_likes (
  comment_id uuid not null references comments(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id)
);

create index idx_comment_likes_user_id_created_at on comment_likes(user_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 2 comment_replies(返信 = comments の行 + この表の 1 行。親は最上位のコメントだけ = 親自身はこの表に載らない)
-- ---------------------------------------------------------------------------
create table comment_replies (
  comment_id uuid primary key references comments(id) on delete cascade,
  parent_comment_id uuid not null references comments(id) on delete cascade,
  created_at timestamptz not null default now(),
  check (comment_id <> parent_comment_id)
);

create index idx_comment_replies_parent on comment_replies(parent_comment_id);

-- ---------------------------------------------------------------------------
-- 3 post_focus_bands(10 進数。小数 5 桁まで。low < high。通貨ペアごとの妥当な範囲はアプリ側で確認する)
-- ---------------------------------------------------------------------------
create table post_focus_bands (
  post_id uuid primary key references posts(id) on delete cascade,
  low numeric(14, 5) not null check (low > 0),
  high numeric(14, 5) not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (low < high)
);

alter table comment_likes enable row level security;
alter table comment_replies enable row level security;
alter table post_focus_bands enable row level security;
revoke all on table comment_likes from anon, authenticated;
revoke all on table comment_replies from anon, authenticated;
revoke all on table post_focus_bands from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4 関数
-- ---------------------------------------------------------------------------

-- いいね。戻り値 true = 行が実際に増えた / 減った(すでにその状態なら false。どちらも成功)。
create or replace function comment_like_add(p_comment_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  insert into comment_likes (comment_id, user_id) values (p_comment_id, p_user_id)
    on conflict (comment_id, user_id) do nothing;
  get diagnostics v_rows = row_count;
  return v_rows > 0;
end;
$$;

create or replace function comment_like_remove(p_comment_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  delete from comment_likes where comment_id = p_comment_id and user_id = p_user_id;
  get diagnostics v_rows = row_count;
  return v_rows > 0;
end;
$$;

-- コメントごとのいいね数と、閲覧者(profiles.id)がいいね済みか。いいねが 0 件のコメントも 1 行返す。
create or replace function comment_like_stats(p_comment_ids uuid[], p_viewer_id uuid)
returns table (comment_id uuid, like_count int, liked_by_me boolean)
language sql
stable
security definer
set search_path = public
as $$
  select
    c.id,
    (select count(*)::int from comment_likes l where l.comment_id = c.id),
    exists (select 1 from comment_likes l where l.comment_id = c.id and l.user_id = p_viewer_id)
  from comments c
  where c.id = any(p_comment_ids);
$$;

-- 親コメントごとの返信数。一覧(comment_list_page)と同じ見え方: 他人の held は数えない・除外する作者(ブロック)は数えない。
-- 返信が 0 件の親は行を返さない(アプリ側で 0 とする)。
create or replace function comment_reply_counts(p_parent_ids uuid[], p_viewer_author_id uuid, p_exclude_author_ids uuid[])
returns table (parent_comment_id uuid, reply_count int)
language sql
stable
security definer
set search_path = public
as $$
  select r.parent_comment_id, count(*)::int
  from comment_replies r
  join comments c on c.id = r.comment_id
  where r.parent_comment_id = any(p_parent_ids)
    and (c.status <> 'held' or c.author_id = p_viewer_author_id)
    and not (c.author_id = any(coalesce(p_exclude_author_ids, '{}'::uuid[])))
  group by r.parent_comment_id;
$$;

-- コメントの一覧(1 ページ分の id と並び替えの値)。limit は呼び出し側が「1 ページ + 1」を渡す。
--   p_parent_id が null  = 最上位のコメントだけ(返信は含めない)。null でない = その親の返信だけ。
--   p_sort: oldest = created_at, id の昇順(従来)/ latest = 降順 / popular = いいね数の降順、同数は新しい順。
--   カーソルは並び替えごと(oldest・latest は created_at + id、popular はさらに like_count)。
--   他人の held は返さない・p_exclude_author_ids(ブロック)の作者は返さない(従来の一覧と同じ)。
create or replace function comment_list_page(
  p_post_id uuid,
  p_viewer_author_id uuid,
  p_exclude_author_ids uuid[],
  p_parent_id uuid,
  p_sort text,
  p_cursor_likes int,
  p_cursor_created_at timestamptz,
  p_cursor_id uuid,
  p_limit int
)
returns table (id uuid, like_count int)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
begin
  if p_sort not in ('oldest', 'latest', 'popular') then
    raise exception 'unknown sort' using errcode = '22023', hint = 'INVALID_SORT';
  end if;

  return query
  with base as (
    select
      c.id as cid,
      c.created_at as cat,
      (select count(*)::int from comment_likes l where l.comment_id = c.id) as likes
    from comments c
    where c.post_id = p_post_id
      and (c.status <> 'held' or c.author_id = p_viewer_author_id)
      and not (c.author_id = any(coalesce(p_exclude_author_ids, '{}'::uuid[])))
      and (
        case
          when p_parent_id is null then not exists (select 1 from comment_replies r where r.comment_id = c.id)
          else exists (select 1 from comment_replies r where r.comment_id = c.id and r.parent_comment_id = p_parent_id)
        end
      )
  )
  select b.cid, b.likes
  from base b
  where
    case
      when p_cursor_id is null then true
      when p_sort = 'oldest' then (b.cat, b.cid) > (p_cursor_created_at, p_cursor_id)
      when p_sort = 'latest' then (b.cat, b.cid) < (p_cursor_created_at, p_cursor_id)
      else (b.likes, b.cat, b.cid) < (p_cursor_likes, p_cursor_created_at, p_cursor_id)
    end
  order by
    case when p_sort = 'popular' then b.likes end desc nulls last,
    case when p_sort = 'oldest' then b.cat end asc nulls last,
    case when p_sort <> 'oldest' then b.cat end desc nulls last,
    case when p_sort = 'oldest' then b.cid end asc nulls last,
    case when p_sort <> 'oldest' then b.cid end desc nulls last
  limit p_limit;
end;
$$;

-- 返信の作成。親は「同じ投稿の公開中の最上位のコメント」だけ。community_insert_comment(レート制限・件数・状態)をそのまま呼ぶ。
--   P0404 = 親が無い / 22023 = 親が使えない(hint: INVALID_PARENT_COMMENT = 別の投稿・公開中でない / PARENT_IS_REPLY = 親が返信)。
--   戻り値 = 新しいコメントの id。
create or replace function comment_insert_reply(
  p_post_id uuid,
  p_author_id uuid,
  p_parent_comment_id uuid,
  p_body text,
  p_status text,
  p_max_per_day int,
  p_max_per_minute int,
  p_cooldown_seconds int
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_parent comments;
  v_new comments;
begin
  select * into v_parent from comments where id = p_parent_comment_id for share;
  if not found then
    raise exception 'parent comment not found' using errcode = 'P0404';
  end if;
  if v_parent.post_id <> p_post_id or v_parent.status <> 'published' then
    raise exception 'parent comment is not usable' using errcode = '22023', hint = 'INVALID_PARENT_COMMENT';
  end if;
  if exists (select 1 from comment_replies r where r.comment_id = p_parent_comment_id) then
    raise exception 'parent comment is a reply' using errcode = '22023', hint = 'PARENT_IS_REPLY';
  end if;

  select * into v_new from community_insert_comment(
    p_post_id, p_author_id, p_body, p_status, p_max_per_day, p_max_per_minute, p_cooldown_seconds
  );
  insert into comment_replies (comment_id, parent_comment_id) values (v_new.id, p_parent_comment_id);
  return v_new.id;
end;
$$;

-- 注目価格帯つきの投稿の作成。community_insert_post(レート制限・予想の同時作成)を呼び、同じトランザクションで帯を入れる。戻り値 = 新しい投稿の id。
create or replace function post_insert_with_focus_band(
  p_author_id uuid,
  p_kind text,
  p_title text,
  p_body text,
  p_fx_pair_id uuid,
  p_event_id uuid,
  p_status text,
  p_prediction_direction text,
  p_prediction_window_minutes int,
  p_max_posts_per_day int,
  p_max_predictions_per_day int,
  p_cooldown_seconds int,
  p_band_low numeric,
  p_band_high numeric
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_post posts;
begin
  select * into v_post from community_insert_post(
    p_author_id, p_kind, p_title, p_body, p_fx_pair_id, p_event_id, p_status,
    p_prediction_direction, p_prediction_window_minutes,
    p_max_posts_per_day, p_max_predictions_per_day, p_cooldown_seconds
  );
  insert into post_focus_bands (post_id, low, high) values (v_post.id, p_band_low, p_band_high);
  return v_post.id;
end;
$$;

-- 注目価格帯の変更・削除(p_clear = true で削除)。title / body の編集(community_edit_post)と同じ条件:
--   本人の投稿・published か held・作成から p_edit_window_minutes 分以内・予想つきは発表前まで。
--   P0404 = 見つからない・本人のものでない / P0403 = 許可されない(hint: POST_NOT_EDITABLE / EDIT_WINDOW_EXPIRED)。
--   変えたら posts.edited_at を更新する(旧い値の履歴は残さない)。
create or replace function post_edit_focus_band(
  p_post_id uuid,
  p_author_id uuid,
  p_band_low numeric,
  p_band_high numeric,
  p_clear boolean,
  p_edit_window_minutes int
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_post posts;
  v_release timestamptz;
begin
  select * into v_post from posts where id = p_post_id for update;
  if not found or v_post.author_id <> p_author_id or v_post.status = 'deleted_by_author' then
    raise exception 'post not found' using errcode = 'P0404';
  end if;
  if v_post.status not in ('published', 'held') then
    raise exception 'post is not editable' using errcode = 'P0403', hint = 'POST_NOT_EDITABLE';
  end if;
  if now() > v_post.created_at + make_interval(mins => p_edit_window_minutes) then
    raise exception 'edit window expired' using errcode = 'P0403', hint = 'EDIT_WINDOW_EXPIRED';
  end if;
  if v_post.kind = 'PREDICTION' then
    select e.release_datetime into v_release from economic_events e where e.id = v_post.event_id;
    if v_release is null or now() >= v_release then
      raise exception 'edit window expired' using errcode = 'P0403', hint = 'EDIT_WINDOW_EXPIRED';
    end if;
  end if;

  if p_clear then
    delete from post_focus_bands where post_id = p_post_id;
  else
    insert into post_focus_bands (post_id, low, high) values (p_post_id, p_band_low, p_band_high)
      on conflict (post_id) do update set low = excluded.low, high = excluded.high, updated_at = now();
  end if;
  update posts set edited_at = now() where id = p_post_id;
end;
$$;

revoke all on function comment_like_add(uuid, uuid) from public, anon, authenticated;
grant execute on function comment_like_add(uuid, uuid) to service_role;
revoke all on function comment_like_remove(uuid, uuid) from public, anon, authenticated;
grant execute on function comment_like_remove(uuid, uuid) to service_role;
revoke all on function comment_like_stats(uuid[], uuid) from public, anon, authenticated;
grant execute on function comment_like_stats(uuid[], uuid) to service_role;
revoke all on function comment_reply_counts(uuid[], uuid, uuid[]) from public, anon, authenticated;
grant execute on function comment_reply_counts(uuid[], uuid, uuid[]) to service_role;
revoke all on function comment_list_page(uuid, uuid, uuid[], uuid, text, int, timestamptz, uuid, int) from public, anon, authenticated;
grant execute on function comment_list_page(uuid, uuid, uuid[], uuid, text, int, timestamptz, uuid, int) to service_role;
revoke all on function comment_insert_reply(uuid, uuid, uuid, text, text, int, int, int) from public, anon, authenticated;
grant execute on function comment_insert_reply(uuid, uuid, uuid, text, text, int, int, int) to service_role;
revoke all on function post_insert_with_focus_band(uuid, text, text, text, uuid, uuid, text, text, int, int, int, int, numeric, numeric) from public, anon, authenticated;
grant execute on function post_insert_with_focus_band(uuid, text, text, text, uuid, uuid, text, text, int, int, int, int, numeric, numeric) to service_role;
revoke all on function post_edit_focus_band(uuid, uuid, numeric, numeric, boolean, int) from public, anon, authenticated;
grant execute on function post_edit_focus_band(uuid, uuid, numeric, numeric, boolean, int) to service_role;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない。逆順に削除する):
--   drop function if exists post_edit_focus_band(uuid, uuid, numeric, numeric, boolean, int);
--   drop function if exists post_insert_with_focus_band(uuid, text, text, text, uuid, uuid, text, text, int, int, int, int, numeric, numeric);
--   drop function if exists comment_insert_reply(uuid, uuid, uuid, text, text, int, int, int);
--   drop function if exists comment_list_page(uuid, uuid, uuid[], uuid, text, int, timestamptz, uuid, int);
--   drop function if exists comment_reply_counts(uuid[], uuid, uuid[]);
--   drop function if exists comment_like_stats(uuid[], uuid);
--   drop function if exists comment_like_remove(uuid, uuid);
--   drop function if exists comment_like_add(uuid, uuid);
--   drop table if exists post_focus_bands;
--   drop table if exists comment_replies;
--   drop table if exists comment_likes;
-- verify 用 SQL(適用後に 1 回流す。期待値はすべて true):
--   select to_regclass('public.comment_likes') is not null as likes_table,
--          to_regclass('public.comment_replies') is not null as replies_table,
--          to_regclass('public.post_focus_bands') is not null as bands_table,
--          (select relrowsecurity from pg_class where oid = 'public.comment_likes'::regclass) as likes_rls,
--          (select relrowsecurity from pg_class where oid = 'public.comment_replies'::regclass) as replies_rls,
--          (select relrowsecurity from pg_class where oid = 'public.post_focus_bands'::regclass) as bands_rls,
--          not has_table_privilege('anon', 'public.comment_likes', 'select') as likes_closed_anon,
--          not has_table_privilege('authenticated', 'public.post_focus_bands', 'select') as bands_closed_auth,
--          has_function_privilege('service_role', 'comment_list_page(uuid,uuid,uuid[],uuid,text,int,timestamptz,uuid,int)', 'execute') as svc_can_list,
--          not has_function_privilege('authenticated', 'comment_like_add(uuid,uuid)', 'execute') as auth_cannot_like;
-- ---------------------------------------------------------------------------

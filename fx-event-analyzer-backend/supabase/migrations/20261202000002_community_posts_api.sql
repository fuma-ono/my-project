-- 『みんなの分析』(コミュニティ) Phase 1 / タスク B2: 投稿 API が使う SQL 関数(追加のみ。B1 の migration は変更しない)
--
-- B1 の関数(community_insert_post など)に足りないもの:
--   community_edit_post     投稿の編集(15 分の窓・予想つきは発表前まで。旧本文を post_revisions に残す。行ロックで原子的)
--   community_delete_comment コメントのソフト削除(公開中だった場合だけ comment_count を 1 減らす。原子的)
-- どちらも service_role だけが実行できる(Backend)。エラーは SQLSTATE: P0404 = 見つからない・本人のものでない、
-- P0403 = 許可されない(hint で理由を区別)。Backend が 404 / 403 に対応づける。
-- 価格・チャートの列は持たない。予想の列(方向・イベント・ペア・時間枠)は一切更新しない(post_predictions は trigger でも不変)。
--
-- 戻す手順(DEV に適用した後だけ): 末尾の「down 用 SQL」を参照。本番には B1 の警告のとおり単独では適用しない。

create or replace function community_edit_post(
  p_post_id uuid,
  p_author_id uuid,
  p_title text,
  p_body text,
  p_edit_window_minutes int
)
returns posts
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_post posts;
  v_release timestamptz;
begin
  if p_title is null and p_body is null then
    raise exception 'nothing to edit' using errcode = '22023';
  end if;

  select * into v_post from posts where id = p_post_id for update;
  -- Not found, someone else's, or already deleted by the author: all look like "not found".
  if not found or v_post.author_id <> p_author_id or v_post.status = 'deleted_by_author' then
    raise exception 'post not found' using errcode = 'P0404';
  end if;
  if v_post.status not in ('published', 'held') then
    raise exception 'post is not editable' using errcode = 'P0403', hint = 'POST_NOT_EDITABLE';
  end if;
  if now() > v_post.created_at + make_interval(mins => p_edit_window_minutes) then
    raise exception 'edit window expired' using errcode = 'P0403', hint = 'EDIT_WINDOW_EXPIRED';
  end if;
  -- A post with a prediction can be edited only until the event is released (its prediction fields never change).
  if v_post.kind = 'PREDICTION' then
    select e.release_datetime into v_release from economic_events e where e.id = v_post.event_id;
    if v_release is null or now() >= v_release then
      raise exception 'edit window expired' using errcode = 'P0403', hint = 'EDIT_WINDOW_EXPIRED';
    end if;
  end if;

  insert into post_revisions (post_id, title, body) values (v_post.id, v_post.title, v_post.body);

  update posts
    set title = coalesce(p_title, title),
        body = coalesce(p_body, body),
        edited_at = now()
    where id = p_post_id
    returning * into v_post;

  return v_post;
end;
$$;

revoke all on function community_edit_post(uuid, uuid, text, text, int) from public, anon, authenticated;
grant execute on function community_edit_post(uuid, uuid, text, text, int) to service_role;

-- 自分のコメントのソフト削除。公開中(published)だったときだけ posts.comment_count を 1 減らす(DC-17: 公開中だけを数える)。
-- すでに削除済みなら何もしない(冪等)。非表示・削除などの運営の状態は上書きしない。
create or replace function community_delete_comment(
  p_comment_id uuid,
  p_author_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_comment comments;
begin
  select * into v_comment from comments where id = p_comment_id for update;
  if not found or v_comment.author_id <> p_author_id then
    raise exception 'comment not found' using errcode = 'P0404';
  end if;
  if v_comment.status not in ('published', 'held') then
    return;
  end if;

  update comments set status = 'deleted_by_author', deleted_at = now() where id = p_comment_id;

  if v_comment.status = 'published' then
    perform community_adjust_comment_count(v_comment.post_id, -1);
  end if;
end;
$$;

revoke all on function community_delete_comment(uuid, uuid) from public, anon, authenticated;
grant execute on function community_delete_comment(uuid, uuid) to service_role;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない):
--   drop function if exists community_delete_comment(uuid, uuid);
--   drop function if exists community_edit_post(uuid, uuid, text, text, int);
-- ---------------------------------------------------------------------------

-- ############################################################################
-- # B7a: 退会の erase 関数の「構造」だけ(追加のみ。B1 の migration は変更しない)。
-- # 配線しない: DELETE /account(routes/account.ts・profilesRepository)からは呼ばない。
-- # EXECUTE は誰にも付与しない(service_role にも付与しない)。テストは権限のあるロール(owner)で直接呼ぶ。
-- # 既定のモード・失敗時の動作(503)・利用者向けの文言・保持期間・退会時に何を残すかを決める外部キーの変更は、
-- # このファイルに含めない(B7b。C-10 の法務回答と K2 の判断の後)。
-- # モード名 DELETE_ALL / KEEP_ANONYMOUS / DELETE_BODY_KEEP_PREDICTION は K2 の選択肢の仮の名前(構造のための
-- # プレースホルダー)。有効にするモード・名前・数は C-10・K2 の回答後に確定する。本番で有効なモードはない。
-- ############################################################################
--
-- 設計: design_v2_data.txt A.6 / I.3、phase1_implementation_plan.txt B7a・10.3 (a)、first_batch_task_cards.txt B1 の注記。
--
-- この migration が行うこと:
--   1. 墓標(tombstone)の作者の固定行(community_authors。id は固定の定数)を追加する。
--   2. post_predictions の一意制約を、墓標を除く部分一意索引に置き換える(墓標に複数の退会者の予想が付くため)。
--   3. poll_votes.voter_id の NOT NULL を外す(投票者の関連づけを外す = NULL。UNIQUE は NULL を重複とみなさない)。
--   4. post_predictions / poll_votes の「常に拒否」trigger を、設定値 community.erasure = 'on' のときだけ
--      限定的に許す trigger に置き換える(trigger 名は B1 と同じ)。フラグは erase 関数の中でだけ SET LOCAL する。
--   5. 関数 community_erase_user(p_user_id, p_mode)(SECURITY DEFINER)を追加する。EXECUTE は誰にも付与しない。
--
-- 注意(この migration の外):
--   - B1 の外部キーは ON DELETE CASCADE のまま(退会時に何を残すかを決める変更は B7b)。このため erase 関数は、
--     作者行を消す前に、残す行の作者を必ず墓標・NULL に付け替える(付け替える前に作者行を消すと投稿などが連鎖で消える)。
--   - reports(reporter_id)・moderation_actions・moderation_notices は、この関数では触らない(扱いは B7b・C-10)。

-- ---------------------------------------------------------------------------
-- 1. 墓標の作者(固定行)。user_id・handle なし。表示用の文言は持たない(display_name は NOT NULL のための識別用の値で、
--    利用者向けの文言ではない。画面の文言は I9 / 法務の範囲)。
--    固定の id: 00000000-0000-4000-8000-000000000b7a(この migration の trigger・索引・関数が同じ値を参照する)。
-- ---------------------------------------------------------------------------
insert into community_authors (id, user_id, handle, display_name, status, erased_at)
  values ('00000000-0000-4000-8000-000000000b7a', null, null, 'tombstone', 'suspended', now())
  on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- 2. 一意制約 → 墓標を除く部分一意索引(同じ author・event・pair・window の予想は 1 件。墓標だけ重複を許す)。
-- ---------------------------------------------------------------------------
alter table post_predictions drop constraint post_predictions_author_event_pair_window_key;

create unique index post_predictions_author_event_pair_window_key
  on post_predictions (author_id, event_id, fx_pair_id, window_minutes)
  where author_id <> '00000000-0000-4000-8000-000000000b7a';

-- ---------------------------------------------------------------------------
-- 3. 投票者の関連づけを外せるようにする(外部キーは変更しない)。poll_votes_poll_voter_key (poll_id, voter_id) は
--    NULL を重複とみなさないので、そのままで「voter が NULL でない行だけ 1 人 1 票」になる。
-- ---------------------------------------------------------------------------
alter table poll_votes alter column voter_id drop not null;

-- ---------------------------------------------------------------------------
-- 4. 不変 trigger の限定的な例外。フラグ community.erasure = 'on'(erase 関数の中でだけ SET LOCAL)のときだけ、
--    次の操作を許す。それ以外はすべて B1 と同じ例外(restrict_violation = SQLSTATE 23001)。
--      post_predictions: DELETE / UPDATE は「author_id を墓標に変える」だけ(他の列が変わる UPDATE は例外)
--      poll_votes      : DELETE / UPDATE は「voter_id を NULL にする」だけ(他の列が変わる UPDATE は例外)
-- ---------------------------------------------------------------------------
create or replace function community_guard_prediction_mutation()
returns trigger
language plpgsql
as $$
begin
  if coalesce(current_setting('community.erasure', true), '') = 'on' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    if tg_op = 'UPDATE'
       and new.author_id = '00000000-0000-4000-8000-000000000b7a'
       and old.author_id <> '00000000-0000-4000-8000-000000000b7a'
       and row(new.post_id, new.event_id, new.fx_pair_id, new.window_minutes, new.direction, new.created_at)
           is not distinct from
           row(old.post_id, old.event_id, old.fx_pair_id, old.window_minutes, old.direction, old.created_at) then
      return new;
    end if;
  end if;
  raise exception '% is append-only: % is not allowed', tg_table_name, tg_op
    using errcode = 'restrict_violation';
end;
$$;

create or replace function community_guard_vote_mutation()
returns trigger
language plpgsql
as $$
begin
  if coalesce(current_setting('community.erasure', true), '') = 'on' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    if tg_op = 'UPDATE'
       and new.voter_id is null
       and old.voter_id is not null
       and row(new.id, new.poll_id, new.option_id, new.created_at)
           is not distinct from
           row(old.id, old.poll_id, old.option_id, old.created_at) then
      return new;
    end if;
  end if;
  raise exception '% is append-only: % is not allowed', tg_table_name, tg_op
    using errcode = 'restrict_violation';
end;
$$;

drop trigger trg_post_predictions_immutable on post_predictions;
create trigger trg_post_predictions_immutable
  before update or delete on post_predictions
  for each row execute function community_guard_prediction_mutation();

drop trigger trg_poll_votes_immutable on poll_votes;
create trigger trg_poll_votes_immutable
  before update or delete on poll_votes
  for each row execute function community_guard_vote_mutation();

-- ---------------------------------------------------------------------------
-- 5. erase 関数(構造)。引数 p_mode は必須(既定なし)。1 回の呼び出し = 1 トランザクション。冪等(作者行がなければ
--    利用者単位の行の削除だけを行う)。戻り値はテスト用の確認(mode と、作者行を処理したか)。
--    共通: likes / saves(カウンタは数え直す)・blocks(双方向)・community_beta_members を削除する。
--    DELETE_ALL                  : 投稿(予想・編集履歴・他人のコメントを含む)・コメント・投票を削除し、作者行を削除する。
--    KEEP_ANONYMOUS              : 投稿・コメント・予想の作者を墓標に付け替え(本文は残す)、投票者を NULL にし、作者行を削除する。
--    DELETE_BODY_KEEP_PREDICTION : 投稿・コメントの本文を空にして deleted_by_author にし、編集履歴を削除し、
--                                  作者を墓標に付け替え、予想の作者を墓標に、投票者を NULL にし、作者行を削除する。
--    注意: reports(reporter_id)・moderation_actions・moderation_notices は触らない(B7b)。
-- ---------------------------------------------------------------------------
create or replace function community_erase_user(p_user_id uuid, p_mode text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  c_tombstone constant uuid := '00000000-0000-4000-8000-000000000b7a';
  v_author_id uuid;
  v_post_ids uuid[];
begin
  if p_user_id is null then
    raise exception 'p_user_id is required' using errcode = '22004';
  end if;
  if p_mode is null or p_mode not in ('DELETE_ALL', 'KEEP_ANONYMOUS', 'DELETE_BODY_KEEP_PREDICTION') then
    raise exception 'unknown erase mode' using errcode = '22023';
  end if;

  -- 同じ利用者の erase が同時に走らないようにする(トランザクションの終わりまで保持)。
  perform pg_advisory_xact_lock(hashtext('community_erase:' || p_user_id::text));

  -- 不変 trigger の例外フラグ。SET LOCAL 相当(第 3 引数 true)。この関数の中だけで有効にし、終わりに戻す。
  perform set_config('community.erasure', 'on', true);

  -- 墓標の固定行が無ければ作る(migration で作成済み。念のための冪等な保証)。
  insert into community_authors (id, user_id, handle, display_name, status, erased_at)
    values (c_tombstone, null, null, 'tombstone', 'suspended', now())
    on conflict (id) do nothing;

  select id into v_author_id from community_authors where user_id = p_user_id;

  -- 共通: いいね・保存(対象の投稿のカウンタは数え直す)・ブロック・許可リスト。
  with d as (delete from likes where user_id = p_user_id returning post_id)
    select array_agg(post_id) into v_post_ids from d;
  update posts set like_count = (select count(*) from likes l where l.post_id = posts.id)
    where id = any(coalesce(v_post_ids, '{}'));

  with d as (delete from saves where user_id = p_user_id returning post_id)
    select array_agg(post_id) into v_post_ids from d;
  update posts set save_count = (select count(*) from saves s where s.post_id = posts.id)
    where id = any(coalesce(v_post_ids, '{}'));

  delete from blocks where blocker_id = p_user_id or blocked_id = p_user_id;
  delete from community_beta_members where user_id = p_user_id;

  v_post_ids := null;
  if v_author_id is not null then
    if p_mode = 'DELETE_ALL' then
      with d as (delete from comments where author_id = v_author_id returning post_id)
        select array_agg(post_id) into v_post_ids from d;
      delete from poll_votes where voter_id = v_author_id;
      -- 投稿の削除は、予想・編集履歴・他人のコメント・いいね・保存へ連鎖する(予想の削除は trigger の例外フラグで許可)。
      delete from posts where author_id = v_author_id;
    elsif p_mode = 'KEEP_ANONYMOUS' then
      select array_agg(distinct post_id) into v_post_ids from comments where author_id = v_author_id;
      update post_predictions set author_id = c_tombstone where author_id = v_author_id;
      update posts set author_id = c_tombstone where author_id = v_author_id;
      update comments set author_id = c_tombstone where author_id = v_author_id;
      update poll_votes set voter_id = null where voter_id = v_author_id;
    else
      -- DELETE_BODY_KEEP_PREDICTION
      select array_agg(distinct post_id) into v_post_ids from comments where author_id = v_author_id;
      delete from post_revisions where post_id in (select id from posts where author_id = v_author_id);
      update comments
        set body = '', status = 'deleted_by_author', deleted_at = coalesce(deleted_at, now()), author_id = c_tombstone
        where author_id = v_author_id;
      update post_predictions set author_id = c_tombstone where author_id = v_author_id;
      update posts
        set title = '', body = '', status = 'deleted_by_author', deleted_at = coalesce(deleted_at, now()),
            author_id = c_tombstone
        where author_id = v_author_id;
      update poll_votes set voter_id = null where voter_id = v_author_id;
    end if;

    -- コメント数(公開中のコメントだけ。DC-17)を数え直す。
    update posts
      set comment_count = (select count(*) from comments c where c.post_id = posts.id and c.status = 'published')
      where id = any(coalesce(v_post_ids, '{}'));

    -- 残す行はすべて付け替え済み。作者行(識別情報)を削除する。
    delete from community_authors where id = v_author_id;
  end if;

  perform set_config('community.erasure', 'off', true);

  return jsonb_build_object('mode', p_mode, 'author_erased', v_author_id is not null);
end;
$$;

-- ---------------------------------------------------------------------------
-- 権限: EXECUTE は誰にも付与しない(service_role にも付与しない。付与は B7b)。Supabase の既定の権限も取り消す。
-- trigger 関数は発火時に EXECUTE を要しないので、同様に誰にも付与しない。
-- ---------------------------------------------------------------------------
revoke all on function community_erase_user(uuid, text) from public, anon, authenticated, service_role;
revoke all on function community_guard_prediction_mutation() from public, anon, authenticated, service_role;
revoke all on function community_guard_vote_mutation() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない):
--   drop trigger trg_poll_votes_immutable on poll_votes;
--   drop trigger trg_post_predictions_immutable on post_predictions;
--   create trigger trg_post_predictions_immutable before update or delete on post_predictions
--     for each row execute function community_reject_mutation();
--   create trigger trg_poll_votes_immutable before update or delete on poll_votes
--     for each row execute function community_reject_mutation();
--   drop function if exists community_erase_user(uuid, text);
--   drop function if exists community_guard_vote_mutation();
--   drop function if exists community_guard_prediction_mutation();
--   (poll_votes.voter_id を NOT NULL に戻すのは、NULL の行がないことを確認してから)
--   drop index post_predictions_author_event_pair_window_key;
--   alter table post_predictions add constraint post_predictions_author_event_pair_window_key
--     unique (author_id, event_id, fx_pair_id, window_minutes);   -- 墓標の予想が複数あると失敗する
--   delete from community_authors where id = '00000000-0000-4000-8000-000000000b7a';   -- 参照する行がないとき
-- ---------------------------------------------------------------------------

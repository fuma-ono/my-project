-- 『みんなの分析』(コミュニティ) Phase 1 / タスク B5: モデレーション(運営の対応・自動制限・キルスイッチ・運営用ビュー)
-- 設計: first_batch_task_cards.txt 6 章 (B5。キルスイッチ仕様 K-1〜K-9)、admin_design.txt 4.1 / 6.1、design_v2_data.txt B.5 / DC-4。
-- 追加のみ(B1・B2 の migration は変更しない)。DB には適用しない(適用は G2 の承認後)。B7a より先に DEV へ適用しない(B1 と同じ)。
--
-- この migration が足すもの:
--   1 moderation_actions: action に approve / auto_restrict / kill_switch / restore(利用者の復帰)を、target_type に setting を許可し、
--     actor(誰が。'owner' / 'auto-restrict')を追加。target_id は target_type = 'setting' のときだけ null 可。
--     (B11 が actor_kind / actor_ref / before / after を足す。ここは最小限。)
--   2 運営の対応を 1 トランザクションで行う関数(状態の変更 + comments の公開数の増減 + 通報の状態 + moderation_actions の記録)
--   3 キルスイッチ(community_settings.write_mode)の変更関数(変更と記録を 1 トランザクションで)
--   4 運営用の SQL ビュー community_open_reports(open の通報 + 対象の本文 + 投稿者の履歴)
-- すべて service_role だけが使える。

-- ---------------------------------------------------------------------------
-- 1 moderation_actions の拡張
-- ---------------------------------------------------------------------------
alter table moderation_actions drop constraint if exists moderation_actions_action_check;
alter table moderation_actions add constraint moderation_actions_action_check
  check (action in (
    'hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report',
    'approve', 'auto_restrict', 'kill_switch'
  ));

alter table moderation_actions drop constraint if exists moderation_actions_target_type_check;
alter table moderation_actions add constraint moderation_actions_target_type_check
  check (target_type in ('post', 'comment', 'user', 'poll', 'setting'));

alter table moderation_actions alter column target_id drop not null;
alter table moderation_actions add constraint moderation_actions_target_id_check
  check (target_id is not null or target_type = 'setting');

alter table moderation_actions add column if not exists actor text check (char_length(actor) <= 100);

-- ---------------------------------------------------------------------------
-- 2 運営の対応(投稿・コメント)。状態の遷移は下の表だけ。それ以外は P0409(INVALID_TRANSITION)。
--   hide          published / held / restricted          -> hidden
--   remove        published / held / restricted / hidden -> removed
--   restore       hidden / restricted / removed          -> published
--   approve       held                                   -> published      (保留の公開。新しい内容は作らない)
--   auto_restrict published                              -> restricted     (通報 3 人。actor = 'auto-restrict')
-- deleted_by_author の行は変えない。comments は「公開中だけ」数える(DC-17)ので、published の出入りで comment_count を増減する。
-- 通報: hide / remove は open の通報を actioned に、restore は dismissed に(auto_restrict と approve は通報を触らない)。
-- ---------------------------------------------------------------------------
create or replace function community_apply_content_action(
  p_action text,
  p_target_type text,
  p_target_id uuid,
  p_actor text,
  p_reason text,
  p_report_id uuid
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

  if p_target_type = 'post' then
    select p.status, p.author_id into v_old, v_author from posts p where p.id = p_target_id for update;
  else
    select c.status, c.author_id, c.post_id into v_old, v_author, v_post from comments c where c.id = p_target_id for update;
  end if;
  if v_old is null then
    raise exception 'target not found' using errcode = 'P0404';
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

  insert into moderation_actions (action, target_type, target_id, report_id, reason, actor)
    values (p_action, p_target_type, p_target_id, p_report_id, left(p_reason, 300), p_actor);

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

-- 通報の自動制限: 同じ対象への open の通報が「異なる通報者」p_threshold 人以上で、公開中なら restricted にする。
-- reports は (reporter_id, target_type, target_id) が一意なので、行数 = 通報者数。戻り値 true = 制限した。
create or replace function community_auto_restrict_if_threshold(
  p_target_type text,
  p_target_id uuid,
  p_threshold int
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reporters int;
begin
  if p_target_type not in ('post', 'comment') or p_threshold < 1 then
    return false;
  end if;
  select count(distinct r.reporter_id) into v_reporters
    from reports r
    where r.target_type = p_target_type and r.target_id = p_target_id and r.status = 'open';
  if v_reporters < p_threshold then
    return false;
  end if;
  begin
    perform community_apply_content_action(
      'auto_restrict', p_target_type, p_target_id, 'auto-restrict',
      'reports: ' || v_reporters::text || ' distinct reporters', null
    );
  exception
    when sqlstate 'P0409' or sqlstate 'P0404' then
      return false;
  end;
  return true;
end;
$$;

-- 運営の対応(利用者)。warn は状態を変えない。mute / suspend / ban / restore は community_authors.status を変える。
create or replace function community_apply_user_action(
  p_action text,
  p_author_id uuid,
  p_actor text,
  p_reason text,
  p_report_id uuid
)
returns table (previous_status text, new_status text, user_id uuid)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_old text;
  v_user uuid;
  v_new text;
begin
  if p_action not in ('warn', 'mute', 'suspend', 'ban', 'restore') then
    raise exception 'invalid user action' using errcode = '22023';
  end if;
  select a.status, a.user_id into v_old, v_user from community_authors a where a.id = p_author_id for update;
  if v_old is null or v_user is null then
    raise exception 'target not found' using errcode = 'P0404';
  end if;
  v_new := case p_action
    when 'warn' then v_old
    when 'mute' then 'muted'
    when 'suspend' then 'suspended'
    when 'ban' then 'banned'
    else 'active'
  end;
  if v_new <> v_old then
    update community_authors set status = v_new where id = p_author_id;
  end if;
  insert into moderation_actions (action, target_type, target_id, report_id, reason, actor)
    values (p_action, 'user', p_author_id, p_report_id, left(p_reason, 300), p_actor);
  if p_action in ('mute', 'suspend', 'ban') then
    update reports set status = 'actioned' where target_type = 'user' and target_id = p_author_id and status = 'open';
  end if;
  return query select v_old, v_new, v_user;
end;
$$;

-- 通報の却下。open 以外は P0409。対象は reports の行から取る。
create or replace function community_dismiss_report(p_report_id uuid, p_actor text, p_reason text)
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
  insert into moderation_actions (action, target_type, target_id, report_id, reason, actor)
    values ('dismiss_report', v_type, v_target, p_report_id, left(p_reason, 300), p_actor);
end;
$$;

-- ---------------------------------------------------------------------------
-- 3 キルスイッチの変更(community_settings.write_mode)。値の検証・変更・記録を 1 トランザクションで。
-- 行がなければ作る(読み取り側は「行なし」を fail-closed にするが、運営の操作で復旧できる)。戻り値 = 変更前の値(なければ null)。
-- ---------------------------------------------------------------------------
create or replace function community_set_write_mode(p_mode text, p_actor text)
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
  select s.value into v_old from community_settings s where s.key = 'write_mode' for update;
  insert into community_settings (key, value, updated_by) values ('write_mode', p_mode, p_actor)
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by;
  insert into moderation_actions (action, target_type, target_id, reason, actor)
    values ('kill_switch', 'setting', null, 'write_mode: ' || coalesce(v_old, '(none)') || ' -> ' || p_mode, p_actor);
  return v_old;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4 運営用の SQL ビュー: open の通報 + 対象の本文 + 投稿者の履歴。メール・認証の識別子・IP は出さない(admin_design.txt 2.1)。
-- ---------------------------------------------------------------------------
create or replace view community_open_reports as
select
  r.id as report_id,
  r.reason,
  r.note,
  r.created_at as reported_at,
  r.target_type,
  r.target_id,
  count(*) over (partition by r.target_type, r.target_id) as open_report_count,
  p.title as target_title,
  coalesce(p.body, c.body) as target_body,
  coalesce(p.status, c.status) as target_status,
  a.id as author_id,
  a.display_name as author_display_name,
  a.status as author_status,
  (
    select count(*) from moderation_actions m
    where m.action in ('hide', 'remove', 'warn', 'mute', 'suspend', 'ban', 'auto_restrict')
      and (
        (m.target_type = 'user' and m.target_id = a.id)
        or (m.target_type = 'post' and m.target_id in (select pp.id from posts pp where pp.author_id = a.id))
        or (m.target_type = 'comment' and m.target_id in (select cc.id from comments cc where cc.author_id = a.id))
      )
  ) as author_prior_actions
from reports r
left join posts p on r.target_type = 'post' and p.id = r.target_id
left join comments c on r.target_type = 'comment' and c.id = r.target_id
left join community_authors a
  on a.id = coalesce(p.author_id, c.author_id, case when r.target_type = 'user' then r.target_id end)
where r.status = 'open';

-- ---------------------------------------------------------------------------
-- 権限: service_role だけ(B1 と同じ「完全に閉じる」型)。
-- ---------------------------------------------------------------------------
revoke all on function community_apply_content_action(text, text, uuid, text, text, uuid) from public, anon, authenticated;
grant execute on function community_apply_content_action(text, text, uuid, text, text, uuid) to service_role;
revoke all on function community_auto_restrict_if_threshold(text, uuid, int) from public, anon, authenticated;
grant execute on function community_auto_restrict_if_threshold(text, uuid, int) to service_role;
revoke all on function community_apply_user_action(text, uuid, text, text, uuid) from public, anon, authenticated;
grant execute on function community_apply_user_action(text, uuid, text, text, uuid) to service_role;
revoke all on function community_dismiss_report(uuid, text, text) from public, anon, authenticated;
grant execute on function community_dismiss_report(uuid, text, text) to service_role;
revoke all on function community_set_write_mode(text, text) from public, anon, authenticated;
grant execute on function community_set_write_mode(text, text) to service_role;
revoke all on table community_open_reports from public, anon, authenticated;
grant select on table community_open_reports to service_role;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない):
--   drop view if exists community_open_reports;
--   drop function if exists community_set_write_mode(text, text);
--   drop function if exists community_dismiss_report(uuid, text, text);
--   drop function if exists community_apply_user_action(text, uuid, text, text, uuid);
--   drop function if exists community_auto_restrict_if_threshold(text, uuid, int);
--   drop function if exists community_apply_content_action(text, text, uuid, text, text, uuid);
--   alter table moderation_actions drop column if exists actor;
--   (moderation_actions の check の戻しは、'kill_switch' などの行を消してから B1 の定義に戻す)
-- ---------------------------------------------------------------------------

-- ############################################################################
-- # 警告(HQ ルール): この migration を B7a(退会用の例外フラグ)より先に DEV へ適用しない。
-- # post_predictions / poll_votes の「常に拒否」trigger は CASCADE の削除にも効くため、予想・投票を持つ
-- # 利用者の DELETE /account が DB に拒否される。B1 と B7a は G2 で一緒に適用する。本番にも単独では適用しない。
-- ############################################################################
--
-- 『みんなの分析』(コミュニティ) Phase 1 / タスク B1: スキーマ・trigger・索引・RLS (追加のみ)
-- 設計: design_v2_data.txt 2.2 / A.6 / G.2、first_batch_task_cards.txt 1 章 (B1)、admin_design.txt 4.1 / 6.1。
--
-- この migration が作るもの(18 テーブル。ミュートの表 mutes は初期範囲外なので作らない):
--   作者           community_authors
--   投稿・予想     posts / post_predictions / post_revisions
--   コメント等     comments / likes / saves
--   アンケート     polls / poll_options / poll_votes
--   通報・運営     reports / blocks / moderation_actions / moderation_notices
--   許可・規約     community_filter_terms / community_beta_members / terms_versions
--   設定           community_settings (key / value。初期行 write_mode = open。読み取りと変更の仕組みは B5)
--
-- 方針:
--   - 既存のテーブルは変更しない。全テーブルとも、クライアント(anon / authenticated)は直接読み書きできない
--     (20261125000001_speech_events_access.sql と同じ「完全に閉じる」型)。アプリは Backend API(service_role)だけを使う。
--     新しいテーブルは Supabase の既定で anon / authenticated に権限が付くので、この migration の末尾で必ず revoke する。
--   - 価格・チャート・画像の列は持たない。予想は 方向 + イベント + 通貨ペア + 時間枠 + サーバー時刻だけ。
--   - 退会(DELETE /account)の振る舞いはここに入れない(墓標の行・erase 関数・trigger の例外は B7a、配線は B7b)。
--     外部キーは既存の慣習どおり、利用者所有の行は ON DELETE CASCADE。退会時に何を残すかが決まった後の
--     alter constraint は、B7a・B7b の追加の migration で行う。
--     注意(B7a・B7b の前提): post_predictions / poll_votes は UPDATE・DELETE を常に拒否する trigger を持つため、
--     その行を持つ利用者の auth.users の削除(連鎖削除)は、B7a・B7b が入るまで DB が拒否する。
--     コミュニティの書き込みを有効にする前に B7a・B7b が必要。
--   - しきい値・締切・上限(1 日の投稿数など)は DDL に埋めず、関数の引数で受ける。
--     文字数の上限(タイトル・本文・コメント)だけ CHECK で DB にも入れ、値は community_limit() の 1 か所に置く。
--   - タイムスタンプ(created_at)は DB の now() を既定にし、クライアントの時刻を受け取らない。
--
-- 戻す手順(rollback。DEV に適用した後だけ必要。本番には適用しない): 末尾の「down 用 SQL」を参照。

-- ---------------------------------------------------------------------------
-- 文字数の上限(変更しやすい 1 か所)。変更は create or replace function で行う(CHECK は新しい行から効く)。
-- ---------------------------------------------------------------------------
create or replace function community_limit(p_name text)
returns int
language sql
immutable
as $$
  select case p_name
    when 'title_chars' then 40
    when 'body_chars' then 400
    when 'comment_chars' then 200
  end;
$$;

-- 更新・削除を常に拒否する trigger 関数(例外のフラグなし)。post_predictions と poll_votes が使う。
create or replace function community_reject_mutation()
returns trigger
language plpgsql
as $$
begin
  raise exception '% is append-only: % is not allowed', tg_table_name, tg_op
    using errcode = 'restrict_violation';
end;
$$;

-- ---------------------------------------------------------------------------
-- 作者 (投稿・コメント・予想・投票は user_id ではなく community_authors.id を参照する)
-- ---------------------------------------------------------------------------
create table community_authors (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references profiles(id) on delete cascade,
  handle text unique check (handle = lower(handle) and handle ~ '^[a-z0-9_]{3,20}$'),
  display_name text not null check (char_length(display_name) between 1 and 24),
  bio text check (char_length(bio) <= 160),
  status text not null default 'active' check (status in ('active', 'muted', 'suspended', 'banned')),
  terms_version int check (terms_version > 0),
  terms_accepted_at timestamptz,
  erased_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((terms_version is null) = (terms_accepted_at is null))
);

create trigger trg_community_authors_set_updated_at
  before update on community_authors
  for each row execute function set_updated_at();

-- ---------------------------------------------------------------------------
-- 投稿
-- ---------------------------------------------------------------------------
create table posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references community_authors(id) on delete cascade,
  kind text not null check (kind in ('ANALYSIS', 'PREDICTION')),
  title text not null check (char_length(title) <= community_limit('title_chars')),
  body text not null check (char_length(body) <= community_limit('body_chars')),
  fx_pair_id uuid references fx_pairs(id) on delete restrict,
  event_id uuid references economic_events(id) on delete restrict,
  status text not null default 'published'
    check (status in ('published', 'held', 'restricted', 'hidden', 'deleted_by_author', 'removed')),
  like_count int not null default 0 check (like_count >= 0),
  comment_count int not null default 0 check (comment_count >= 0),
  save_count int not null default 0 check (save_count >= 0),
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz
);

-- 新着のカーソル(OFFSET は使わない)と絞り込み。
create index idx_posts_created_at_id on posts(created_at desc, id desc);
create index idx_posts_fx_pair_created_at_id on posts(fx_pair_id, created_at desc, id desc);
create index idx_posts_event_created_at_id on posts(event_id, created_at desc, id desc);
create index idx_posts_author_created_at on posts(author_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 予想 (投稿 1 件につき最大 1 件。不変。価格・基準価格の列は持たない)
-- ---------------------------------------------------------------------------
create table post_predictions (
  post_id uuid primary key references posts(id) on delete cascade,
  author_id uuid not null references community_authors(id) on delete cascade,
  event_id uuid not null references economic_events(id) on delete restrict,
  fx_pair_id uuid not null references fx_pairs(id) on delete restrict,
  window_minutes int not null check (window_minutes in (15, 30, 60)),
  direction text not null check (direction in ('UP', 'DOWN')),
  created_at timestamptz not null default now(),
  constraint post_predictions_author_event_pair_window_key unique (author_id, event_id, fx_pair_id, window_minutes)
);

-- いかなる UPDATE・DELETE も例外(例外のフラグなし)。退会用の例外は B7a で追加する。
create trigger trg_post_predictions_immutable
  before update or delete on post_predictions
  for each row execute function community_reject_mutation();

-- ---------------------------------------------------------------------------
-- 編集履歴(モデレーションの証拠。編集前の本文を残す)
-- ---------------------------------------------------------------------------
create table post_revisions (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references posts(id) on delete cascade,
  title text not null check (char_length(title) <= community_limit('title_chars')),
  body text not null check (char_length(body) <= community_limit('body_chars')),
  edited_at timestamptz not null default now()
);

create index idx_post_revisions_post_id_edited_at on post_revisions(post_id, edited_at desc);

-- ---------------------------------------------------------------------------
-- コメント(返信・コメントのいいねは第 1 段階に含めない。必要になったら追加の migration で足す)
-- ---------------------------------------------------------------------------
create table comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references posts(id) on delete cascade,
  author_id uuid not null references community_authors(id) on delete cascade,
  body text not null check (char_length(body) <= community_limit('comment_chars')),
  status text not null default 'published'
    check (status in ('published', 'held', 'restricted', 'hidden', 'deleted_by_author', 'removed')),
  created_at timestamptz not null default now(),
  deleted_at timestamptz
);

create index idx_comments_post_id_created_at_id on comments(post_id, created_at, id);
create index idx_comments_author_created_at on comments(author_id, created_at desc);

-- ---------------------------------------------------------------------------
-- いいね・保存
-- ---------------------------------------------------------------------------
create table likes (
  post_id uuid not null references posts(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

create index idx_likes_user_id_created_at on likes(user_id, created_at desc);

create table saves (
  post_id uuid not null references posts(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

create index idx_saves_user_id_created_at on saves(user_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 公式アンケート
-- ---------------------------------------------------------------------------
create table polls (
  id uuid primary key default gen_random_uuid(),
  kind text not null default 'official' check (kind in ('official')),
  question text not null check (char_length(question) between 1 and 100),
  status text not null default 'draft' check (status in ('draft', 'open', 'closed', 'hidden')),
  event_id uuid references economic_events(id) on delete restrict,
  opens_at timestamptz not null,
  closes_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (closes_at > opens_at)
);

create index idx_polls_status_closes_at on polls(status, closes_at desc);

create trigger trg_polls_set_updated_at
  before update on polls
  for each row execute function set_updated_at();

create table poll_options (
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references polls(id) on delete cascade,
  label text not null check (char_length(label) between 1 and 40),
  position int not null check (position >= 0),
  unique (poll_id, position),
  -- poll_votes の複合 FK (poll_id, option_id) の参照先
  unique (poll_id, id)
);

-- 1 人 1 票。選択肢は同じアンケートのものに限る(複合 FK)。UPDATE・DELETE は禁止(trigger)。
-- 投票者は他人に見せない(Backend は集計だけを返す)。
create table poll_votes (
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references polls(id) on delete cascade,
  voter_id uuid not null references community_authors(id) on delete cascade,
  option_id uuid not null,
  created_at timestamptz not null default now(),
  constraint poll_votes_poll_voter_key unique (poll_id, voter_id),
  constraint poll_votes_poll_option_fkey foreign key (poll_id, option_id) references poll_options(poll_id, id) on delete cascade
);

create index idx_poll_votes_poll_id_option_id on poll_votes(poll_id, option_id);

create trigger trg_poll_votes_immutable
  before update or delete on poll_votes
  for each row execute function community_reject_mutation();

-- ---------------------------------------------------------------------------
-- 通報・ブロック
-- ---------------------------------------------------------------------------
create table reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references profiles(id) on delete cascade,
  target_type text not null check (target_type in ('post', 'comment', 'user', 'poll')),
  target_id uuid not null,
  reason text not null
    check (reason in ('SPAM', 'HARASSMENT', 'SOLICITATION_FRAUD', 'PERSONAL_INFO', 'INAPPROPRIATE', 'OTHER')),
  note text check (char_length(note) <= 300),
  status text not null default 'open' check (status in ('open', 'actioned', 'dismissed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint reports_reporter_target_key unique (reporter_id, target_type, target_id)
);

create index idx_reports_status_created_at on reports(status, created_at);
create index idx_reports_target on reports(target_type, target_id);

create trigger trg_reports_set_updated_at
  before update on reports
  for each row execute function set_updated_at();

create table blocks (
  blocker_id uuid not null references profiles(id) on delete cascade,
  blocked_id uuid not null references profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

create index idx_blocks_blocked_id on blocks(blocked_id);

-- ---------------------------------------------------------------------------
-- 運営の対応の記録 / 投稿者本人への通知
-- ---------------------------------------------------------------------------
-- 追記専用の表。actor_kind・actor_ref・before/after などの列と不変 trigger は B11 で追加する(admin_design.txt 4.1)。
create table moderation_actions (
  id uuid primary key default gen_random_uuid(),
  action text not null
    check (action in ('hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report')),
  target_type text not null check (target_type in ('post', 'comment', 'user', 'poll')),
  target_id uuid not null,
  report_id uuid references reports(id) on delete set null,
  reason text check (char_length(reason) <= 300),
  created_at timestamptz not null default now()
);

create index idx_moderation_actions_target on moderation_actions(target_type, target_id, created_at desc);
create index idx_moderation_actions_report_id on moderation_actions(report_id) where report_id is not null;

-- 本人にだけ見せる通知。本文は持たず、定型文のキーだけ(個人情報を含めない)。作成は B5、一覧は B8。
create table moderation_notices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(id) on delete cascade,
  notice_key text not null check (char_length(notice_key) between 1 and 64),
  target_type text check (target_type in ('post', 'comment', 'user', 'poll')),
  target_id uuid,
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create index idx_moderation_notices_user_id_created_at on moderation_notices(user_id, created_at desc, id desc);

-- ---------------------------------------------------------------------------
-- 補助: フィルタの語・許可リスト・規約の版
-- ---------------------------------------------------------------------------
create table community_filter_terms (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('NG_WORD', 'URL_ALLOW')),
  term text not null check (char_length(term) between 1 and 200),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (kind, term)
);

-- 招待制ベータの許可リスト(書き込みだけを制御)。note に氏名・メールを書かない運用。退会で消える。
create table community_beta_members (
  user_id uuid primary key references profiles(id) on delete cascade,
  added_by text,
  note text check (char_length(note) <= 200),
  created_at timestamptz not null default now()
);

create table terms_versions (
  version int primary key check (version > 0),
  effective_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 設定(キルスイッチ等)。B1 は表と初期行だけ。読み取りと変更の仕組み・値の検証は B5。
-- ---------------------------------------------------------------------------
create table community_settings (
  key text primary key check (char_length(key) between 1 and 100),
  value text not null,
  updated_by text,
  updated_at timestamptz not null default now()
);

create trigger trg_community_settings_set_updated_at
  before update on community_settings
  for each row execute function set_updated_at();

insert into community_settings (key, value, updated_by) values ('write_mode', 'open', 'migration')
  on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- 関数(service_role だけが実行できる)
-- レート制限つきの作成関数: insert_support_request (20261007000001) と同じ型。ユーザーごとの advisory lock を取ってから
-- 直近の行数を数え、超過なら SQLSTATE 'P0429' を返す(Backend が 429 RATE_LIMITED に対応づける。区別は hint)。
-- 上限の値は引数で受ける(null = その上限なし)。値の決定・ガードの順序は B2 / B5。
-- ---------------------------------------------------------------------------
create or replace function community_insert_post(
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
  p_cooldown_seconds int
)
returns posts
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_count int;
  v_last timestamptz;
  v_post posts;
begin
  if p_kind not in ('ANALYSIS', 'PREDICTION') then
    raise exception 'invalid post kind' using errcode = '22023';
  end if;
  if p_status not in ('published', 'held') then
    raise exception 'invalid initial post status' using errcode = '22023';
  end if;
  if p_kind = 'PREDICTION' then
    if p_fx_pair_id is null or p_event_id is null
       or p_prediction_direction is null or p_prediction_window_minutes is null then
      raise exception 'prediction requires event, pair, direction and window' using errcode = '22023';
    end if;
  elsif p_prediction_direction is not null or p_prediction_window_minutes is not null then
    raise exception 'prediction fields are only for PREDICTION posts' using errcode = '22023';
  end if;

  -- Held until the transaction ends, so concurrent calls for the same author run one at a time.
  perform pg_advisory_xact_lock(hashtext('community_post:' || p_author_id::text));

  select count(*), max(p.created_at) into v_count, v_last
    from posts p
    where p.author_id = p_author_id
      and p.created_at >= now() - interval '24 hours';

  if p_max_posts_per_day is not null and v_count >= p_max_posts_per_day then
    raise exception 'Too many posts' using errcode = 'P0429', hint = 'DAILY_LIMIT';
  end if;
  if p_cooldown_seconds is not null and v_last is not null
     and now() - v_last < make_interval(secs => p_cooldown_seconds) then
    raise exception 'Posting too fast' using errcode = 'P0429', hint = 'COOLDOWN';
  end if;

  if p_kind = 'PREDICTION' and p_max_predictions_per_day is not null then
    select count(*) into v_count
      from post_predictions pp
      where pp.author_id = p_author_id
        and pp.created_at >= now() - interval '24 hours';
    if v_count >= p_max_predictions_per_day then
      raise exception 'Too many predictions' using errcode = 'P0429', hint = 'PREDICTION_DAILY_LIMIT';
    end if;
  end if;

  insert into posts (author_id, kind, title, body, fx_pair_id, event_id, status)
    values (p_author_id, p_kind, p_title, p_body, p_fx_pair_id, p_event_id, p_status)
    returning * into v_post;

  if p_kind = 'PREDICTION' then
    insert into post_predictions (post_id, author_id, event_id, fx_pair_id, window_minutes, direction)
      values (v_post.id, p_author_id, p_event_id, p_fx_pair_id, p_prediction_window_minutes, p_prediction_direction);
  end if;

  return v_post;
end;
$$;

create or replace function community_insert_comment(
  p_post_id uuid,
  p_author_id uuid,
  p_body text,
  p_status text,
  p_max_per_day int,
  p_max_per_minute int,
  p_cooldown_seconds int
)
returns comments
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_day int;
  v_minute int;
  v_last timestamptz;
  v_comment comments;
begin
  if p_status not in ('published', 'held') then
    raise exception 'invalid initial comment status' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtext('community_comment:' || p_author_id::text));

  select count(*), count(*) filter (where c.created_at >= now() - interval '1 minute'), max(c.created_at)
    into v_day, v_minute, v_last
    from comments c
    where c.author_id = p_author_id
      and c.created_at >= now() - interval '24 hours';

  if p_max_per_day is not null and v_day >= p_max_per_day then
    raise exception 'Too many comments' using errcode = 'P0429', hint = 'DAILY_LIMIT';
  end if;
  if p_max_per_minute is not null and v_minute >= p_max_per_minute then
    raise exception 'Too many comments' using errcode = 'P0429', hint = 'MINUTE_LIMIT';
  end if;
  if p_cooldown_seconds is not null and v_last is not null
     and now() - v_last < make_interval(secs => p_cooldown_seconds) then
    raise exception 'Commenting too fast' using errcode = 'P0429', hint = 'COOLDOWN';
  end if;

  insert into comments (post_id, author_id, body, status)
    values (p_post_id, p_author_id, p_body, p_status)
    returning * into v_comment;

  -- comment_count counts published comments only (DC-17).
  if p_status = 'published' then
    update posts set comment_count = comment_count + 1 where id = p_post_id;
  end if;

  return v_comment;
end;
$$;

-- カウンタの増減(冪等な PUT / DELETE と整合させる。行が実際に増減したときだけカウンタを動かす)。戻り値 = 変化したか。
create or replace function community_like_post(p_post_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  insert into likes (post_id, user_id) values (p_post_id, p_user_id) on conflict (post_id, user_id) do nothing;
  get diagnostics v_rows = row_count;
  if v_rows > 0 then
    update posts set like_count = like_count + 1 where id = p_post_id;
  end if;
  return v_rows > 0;
end;
$$;

create or replace function community_unlike_post(p_post_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  delete from likes where post_id = p_post_id and user_id = p_user_id;
  get diagnostics v_rows = row_count;
  if v_rows > 0 then
    update posts set like_count = greatest(like_count - 1, 0) where id = p_post_id;
  end if;
  return v_rows > 0;
end;
$$;

create or replace function community_save_post(p_post_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  insert into saves (post_id, user_id) values (p_post_id, p_user_id) on conflict (post_id, user_id) do nothing;
  get diagnostics v_rows = row_count;
  if v_rows > 0 then
    update posts set save_count = save_count + 1 where id = p_post_id;
  end if;
  return v_rows > 0;
end;
$$;

create or replace function community_unsave_post(p_post_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  delete from saves where post_id = p_post_id and user_id = p_user_id;
  get diagnostics v_rows = row_count;
  if v_rows > 0 then
    update posts set save_count = greatest(save_count - 1, 0) where id = p_post_id;
  end if;
  return v_rows > 0;
end;
$$;

-- コメントの状態が変わったとき(削除・非表示・復元)に、公開中のコメント数を増減する。
create or replace function community_adjust_comment_count(p_post_id uuid, p_delta int)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update posts set comment_count = greatest(comment_count + p_delta, 0) where id = p_post_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 権限: 関数は service_role だけ(Backend)。アプリの利用者が直接呼べない。
-- ---------------------------------------------------------------------------
revoke all on function community_limit(text) from public, anon, authenticated;
grant execute on function community_limit(text) to service_role;

revoke all on function community_reject_mutation() from public, anon, authenticated;

revoke all on function community_insert_post(
  uuid, text, text, text, uuid, uuid, text, text, int, int, int, int
) from public, anon, authenticated;
grant execute on function community_insert_post(
  uuid, text, text, text, uuid, uuid, text, text, int, int, int, int
) to service_role;

revoke all on function community_insert_comment(uuid, uuid, text, text, int, int, int) from public, anon, authenticated;
grant execute on function community_insert_comment(uuid, uuid, text, text, int, int, int) to service_role;

revoke all on function community_like_post(uuid, uuid) from public, anon, authenticated;
grant execute on function community_like_post(uuid, uuid) to service_role;
revoke all on function community_unlike_post(uuid, uuid) from public, anon, authenticated;
grant execute on function community_unlike_post(uuid, uuid) to service_role;
revoke all on function community_save_post(uuid, uuid) from public, anon, authenticated;
grant execute on function community_save_post(uuid, uuid) to service_role;
revoke all on function community_unsave_post(uuid, uuid) from public, anon, authenticated;
grant execute on function community_unsave_post(uuid, uuid) to service_role;
revoke all on function community_adjust_comment_count(uuid, int) from public, anon, authenticated;
grant execute on function community_adjust_comment_count(uuid, int) to service_role;

-- ---------------------------------------------------------------------------
-- RLS: 全テーブルで有効にし、anon / authenticated の権限をすべて取り消す(ポリシーなし = 全行拒否 + 権限なし = 42501)。
-- revoke all は SELECT だけでなく INSERT / UPDATE / DELETE / TRUNCATE / REFERENCES / TRIGGER も取り消す。
-- ---------------------------------------------------------------------------
alter table community_authors enable row level security;
alter table posts enable row level security;
alter table post_predictions enable row level security;
alter table post_revisions enable row level security;
alter table comments enable row level security;
alter table likes enable row level security;
alter table saves enable row level security;
alter table polls enable row level security;
alter table poll_options enable row level security;
alter table poll_votes enable row level security;
alter table reports enable row level security;
alter table blocks enable row level security;
alter table moderation_actions enable row level security;
alter table moderation_notices enable row level security;
alter table community_filter_terms enable row level security;
alter table community_beta_members enable row level security;
alter table terms_versions enable row level security;
alter table community_settings enable row level security;

revoke all on table community_authors from anon, authenticated;
revoke all on table posts from anon, authenticated;
revoke all on table post_predictions from anon, authenticated;
revoke all on table post_revisions from anon, authenticated;
revoke all on table comments from anon, authenticated;
revoke all on table likes from anon, authenticated;
revoke all on table saves from anon, authenticated;
revoke all on table polls from anon, authenticated;
revoke all on table poll_options from anon, authenticated;
revoke all on table poll_votes from anon, authenticated;
revoke all on table reports from anon, authenticated;
revoke all on table blocks from anon, authenticated;
revoke all on table moderation_actions from anon, authenticated;
revoke all on table moderation_notices from anon, authenticated;
revoke all on table community_filter_terms from anon, authenticated;
revoke all on table community_beta_members from anon, authenticated;
revoke all on table terms_versions from anon, authenticated;
revoke all on table community_settings from anon, authenticated;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない。逆順に削除する):
--   drop function if exists community_adjust_comment_count(uuid, int);
--   drop function if exists community_unsave_post(uuid, uuid);
--   drop function if exists community_save_post(uuid, uuid);
--   drop function if exists community_unlike_post(uuid, uuid);
--   drop function if exists community_like_post(uuid, uuid);
--   drop function if exists community_insert_comment(uuid, uuid, text, text, int, int, int);
--   drop function if exists community_insert_post(uuid, text, text, text, uuid, uuid, text, text, int, int, int, int);
--   drop table if exists community_settings, terms_versions, community_beta_members, community_filter_terms,
--     moderation_notices, moderation_actions, blocks, reports, poll_votes, poll_options, polls, saves, likes,
--     comments, post_revisions, post_predictions, posts, community_authors cascade;
--   drop function if exists community_reject_mutation();
--   drop function if exists community_limit(text);
-- ---------------------------------------------------------------------------

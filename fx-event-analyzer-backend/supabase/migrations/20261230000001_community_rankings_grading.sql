-- 『みんなの分析』(コミュニティ) ランキング・予想の答え合わせ(オーナー指示 2026-12-28: 仕様 4 ユーザーランキング・7 イベント終了後の答え合わせ)
-- 追加のみ(B1〜B11・B10b の migration は変更しない)。DB には適用しない(DEV への適用は HQ のレビュー後)。
-- 20261202000001(community_core)・20261202000007 より後に適用する。
--
-- この migration が作るもの:
--   1 表 prediction_gradings: 予想の答え合わせの結果(HIT / MISS / DRAW)。1 予想に 1 行。UPDATE は常に拒否(不変)。
--       判定できないもの(価格データが無い・窓が未経過)は行を作らない(= 「判定できません(価格データ準備中)」は読み取り時に導く。推測で埋めない)。
--       価格・pips は保存しない(結果の区分と、判定に使った発表時刻だけ)。
--   2 関数(service_role だけ): prediction_gradings_reject_update(trigger 用) / ranking_popularity_candidates / ranking_active_weeks / ranking_accuracy /
--       ranking_author_accuracy / prediction_ungraded / prediction_grade_insert
--       名前は community_ で始めない(scripts/ci-verify-down.mjs が community_ の関数の数・名前の残りを数えるため)。
--
-- 投稿時点の予想の保存(仕様 7「投稿時点の予想を保存」)は、既存の post_predictions がそのまま担う
-- (方向・通貨ペア・イベント・評価の窓・サーバー時刻 created_at。不変 trigger つき)。この migration では post_predictions を変更しない。
--
-- フォロワー数は、別のブランチ(claude/fx-follow-r51)の表から view community_follower_counts(author_id, follower_count) として
-- 読む予定。この migration はその表・view を作らない(Backend が view の不在を空として扱う。docs/projects/fx-event-analyzer/api-design.md)。

create table prediction_gradings (
  post_id uuid primary key references post_predictions(post_id) on delete cascade,
  author_id uuid not null references community_authors(id) on delete cascade,
  event_id uuid not null references economic_events(id) on delete restrict,
  fx_pair_id uuid not null references fx_pairs(id) on delete restrict,
  window_minutes int not null check (window_minutes in (15, 30, 60)),
  direction text not null check (direction in ('UP', 'DOWN')),
  outcome text not null check (outcome in ('HIT', 'MISS', 'DRAW')),
  event_release_at timestamptz not null,
  graded_at timestamptz not null default now()
);

create index idx_prediction_gradings_author_id on prediction_gradings(author_id, graded_at desc);

-- UPDATE は常に拒否(結果は書き換えない)。DELETE は拒否しない(退会・投稿の連鎖削除を妨げないため)。
-- community_reject_mutation() は使わない(B1 の down がその関数を drop するため、依存を作らない)。
create or replace function prediction_gradings_reject_update()
returns trigger
language plpgsql
as $$
begin
  raise exception 'prediction_gradings is append-only: % is not allowed', tg_op
    using errcode = 'restrict_violation';
end;
$$;

create trigger trg_prediction_gradings_immutable
  before update on prediction_gradings
  for each row execute function prediction_gradings_reject_update();

revoke all on function prediction_gradings_reject_update() from public, anon, authenticated;

alter table prediction_gradings enable row level security;
revoke all on table prediction_gradings from anon, authenticated;
grant select, insert on table prediction_gradings to service_role;

-- ---------------------------------------------------------------------------
-- 人気ランキングの候補: 公開中の投稿を持つ作者の いいね合計・投稿数(いいね順の上位 p_limit 人。上限 500)。
-- フォロワー数は Backend が view community_follower_counts から足して並べ替える。
-- ---------------------------------------------------------------------------
create or replace function ranking_popularity_candidates(p_limit int)
returns table (author_id uuid, handle text, display_name text, post_count bigint, like_total bigint)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, a.handle, a.display_name, count(p.id), coalesce(sum(p.like_count), 0)::bigint
  from community_authors a
  join posts p on p.author_id = a.id and p.status = 'published'
  where a.status in ('active', 'muted') and a.erased_at is null
  group by a.id, a.handle, a.display_name
  order by 5 desc, 4 desc, a.id
  limit greatest(least(coalesce(p_limit, 100), 500), 1);
$$;

-- ---------------------------------------------------------------------------
-- 継続投稿ランキングの元: 作者ごとの「投稿のあった週」(日本時間の月曜始まり)。p_since 以降。連続週の計算は Backend。
-- ---------------------------------------------------------------------------
create or replace function ranking_active_weeks(p_since timestamptz)
returns table (author_id uuid, handle text, display_name text, week_start date)
language sql
stable
security definer
set search_path = public
as $$
  select distinct a.id, a.handle, a.display_name,
         (date_trunc('week', p.created_at at time zone 'Asia/Tokyo'))::date
  from posts p
  join community_authors a on a.id = p.author_id
  where p.status = 'published'
    and p.created_at >= p_since
    and a.status in ('active', 'muted')
    and a.erased_at is null
  order by 1, 4
  limit 20000;
$$;

-- ---------------------------------------------------------------------------
-- 分析精度ランキング: 判定済み(HIT + MISS)が p_min_graded 件以上の作者。DRAW(変化なし)は的中率の分母に入れない。
-- ---------------------------------------------------------------------------
create or replace function ranking_accuracy(p_min_graded int, p_limit int)
returns table (author_id uuid, handle text, display_name text, hits bigint, misses bigint, draws bigint)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, a.handle, a.display_name,
         count(*) filter (where g.outcome = 'HIT'),
         count(*) filter (where g.outcome = 'MISS'),
         count(*) filter (where g.outcome = 'DRAW')
  from prediction_gradings g
  join posts p on p.id = g.post_id and p.status = 'published'
  join community_authors a on a.id = g.author_id
  where a.status in ('active', 'muted') and a.erased_at is null
  group by a.id, a.handle, a.display_name
  having count(*) filter (where g.outcome in ('HIT', 'MISS')) >= greatest(coalesce(p_min_graded, 1), 1)
  order by (count(*) filter (where g.outcome = 'HIT'))::numeric
           / (count(*) filter (where g.outcome in ('HIT', 'MISS'))) desc,
           count(*) filter (where g.outcome in ('HIT', 'MISS')) desc,
           a.id
  limit greatest(least(coalesce(p_limit, 100), 500), 1);
$$;

-- 1 人の作者の判定結果の件数(公開中の投稿だけ)。
create or replace function ranking_author_accuracy(p_author_id uuid)
returns table (hits bigint, misses bigint, draws bigint)
language sql
stable
security definer
set search_path = public
as $$
  select count(*) filter (where g.outcome = 'HIT'),
         count(*) filter (where g.outcome = 'MISS'),
         count(*) filter (where g.outcome = 'DRAW')
  from prediction_gradings g
  join posts p on p.id = g.post_id and p.status = 'published'
  where g.author_id = p_author_id;
$$;

-- ---------------------------------------------------------------------------
-- 答え合わせの対象: 発表済み(RELEASED)・時刻が EXACT・評価の窓が p_now までに終わった予想で、まだ結果の行が無いもの。
-- ---------------------------------------------------------------------------
create or replace function prediction_ungraded(p_now timestamptz, p_limit int)
returns table (
  post_id uuid, author_id uuid, event_id uuid, fx_pair_id uuid, window_minutes int, direction text,
  release_datetime timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  select pp.post_id, pp.author_id, pp.event_id, pp.fx_pair_id, pp.window_minutes, pp.direction, e.release_datetime
  from post_predictions pp
  join economic_events e on e.id = pp.event_id
  left join prediction_gradings g on g.post_id = pp.post_id
  where g.post_id is null
    and e.status = 'RELEASED'
    and e.release_datetime_precision = 'EXACT'
    and e.release_datetime + make_interval(mins => pp.window_minutes) <= p_now
  order by e.release_datetime, pp.post_id
  limit greatest(least(coalesce(p_limit, 200), 1000), 1);
$$;

-- 結果の書き込み(冪等): すでに結果があれば何もしない(false)。予想の内容は post_predictions から読む(呼び出し側の値を信用しない)。
create or replace function prediction_grade_insert(p_post_id uuid, p_outcome text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows int;
begin
  if p_outcome not in ('HIT', 'MISS', 'DRAW') then
    raise exception 'invalid outcome' using errcode = '22023';
  end if;
  insert into prediction_gradings (post_id, author_id, event_id, fx_pair_id, window_minutes, direction, outcome, event_release_at)
  select pp.post_id, pp.author_id, pp.event_id, pp.fx_pair_id, pp.window_minutes, pp.direction, p_outcome, e.release_datetime
  from post_predictions pp
  join economic_events e on e.id = pp.event_id
  where pp.post_id = p_post_id
  on conflict (post_id) do nothing;
  get diagnostics v_rows = row_count;
  return v_rows > 0;
end;
$$;

revoke all on function ranking_popularity_candidates(int) from public, anon, authenticated;
grant execute on function ranking_popularity_candidates(int) to service_role;
revoke all on function ranking_active_weeks(timestamptz) from public, anon, authenticated;
grant execute on function ranking_active_weeks(timestamptz) to service_role;
revoke all on function ranking_accuracy(int, int) from public, anon, authenticated;
grant execute on function ranking_accuracy(int, int) to service_role;
revoke all on function ranking_author_accuracy(uuid) from public, anon, authenticated;
grant execute on function ranking_author_accuracy(uuid) to service_role;
revoke all on function prediction_ungraded(timestamptz, int) from public, anon, authenticated;
grant execute on function prediction_ungraded(timestamptz, int) to service_role;
revoke all on function prediction_grade_insert(uuid, text) from public, anon, authenticated;
grant execute on function prediction_grade_insert(uuid, text) to service_role;

-- 最後の確認: RLS が有効、ポリシーが無い、anon / authenticated は何もできない、service_role は SELECT・INSERT できる。
do $$
declare
  r text;
  priv text;
begin
  if not (select relrowsecurity from pg_class where oid = 'public.prediction_gradings'::regclass) then
    raise exception 'prediction_gradings: RLS is not enabled (stopped)';
  end if;
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'prediction_gradings') then
    raise exception 'prediction_gradings: a policy exists (stopped)';
  end if;
  foreach r in array array['anon', 'authenticated'] loop
    foreach priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      if has_table_privilege(r, 'public.prediction_gradings', priv) then
        raise exception 'prediction_gradings: % still has % (stopped)', r, priv;
      end if;
    end loop;
  end loop;
  foreach priv in array array['SELECT', 'INSERT'] loop
    if not has_table_privilege('service_role', 'public.prediction_gradings', priv) then
      raise exception 'prediction_gradings: service_role cannot % (stopped)', priv;
    end if;
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない。逆順に削除する):
--   drop function if exists prediction_grade_insert(uuid, text);
--   drop function if exists prediction_ungraded(timestamptz, int);
--   drop function if exists ranking_author_accuracy(uuid);
--   drop function if exists ranking_accuracy(int, int);
--   drop function if exists ranking_active_weeks(timestamptz);
--   drop function if exists ranking_popularity_candidates(int);
--   drop table if exists prediction_gradings;   -- trigger・索引も一緒に消える。
--   drop function if exists prediction_gradings_reject_update();
-- 戻した後の Backend は、表・関数の不在を「準備中」(PREPARING)として扱う(答え合わせ・精度ランキングが空になるだけ)。
-- ---------------------------------------------------------------------------

-- 『みんなの分析』人気ランキングが読むフォロワー数の view(HQ 追加 2026-12-28)。
-- ランキング側(src/repositories/communityRankingsRepository.ts)の契約: community_follower_counts(author_id uuid, follower_count int)。
-- フォローは user_follows(profiles の id)で持つため、community_authors.user_id 経由で作者 id に結びつける。
-- 追加のみ。service_role だけが読める(anon / authenticated は権限なし)。
create or replace view community_follower_counts as
select a.id as author_id, count(f.follower_id)::int as follower_count
from community_authors a
join user_follows f on f.followed_id = a.user_id
where a.status in ('active', 'muted') and a.erased_at is null
group by a.id;

revoke all on table community_follower_counts from public, anon, authenticated;
grant select on table community_follower_counts to service_role;

-- down 用 SQL(DEV に適用した後にだけ使う):
--   drop view if exists community_follower_counts;

import type { SupabaseClient } from '@supabase/supabase-js';
import {
  COMMUNITY_FOLLOW_LIMITS,
  RECOMMENDED_CANDIDATE_LIMIT,
  RECOMMENDED_WINDOW_HOURS,
} from '../domain/communityFollows.js';
import type { CommunityPostRow } from '../domain/communityPosts.js';
import { normalizePostRow, POST_SELECT, throwMappedCommunityError } from './communityPostsRepository.js';

/**
 * Follows (service_role only; user_follows / user_follow_log are closed to anon / authenticated). The rate limits, the block
 * check and the idempotency live in follow_user / unfollow_user (20261229000001_community_follows.sql).
 */

/** true = a new follow was recorded; false = already following (still a success). Limits -> 429, block / missing -> 404. */
export async function followUser(supabase: SupabaseClient, followerUserId: string, followedUserId: string) {
  const { data, error } = await supabase.rpc('follow_user', {
    p_follower_id: followerUserId,
    p_followed_id: followedUserId,
    p_max_per_day: COMMUNITY_FOLLOW_LIMITS.maxPerDay,
    p_max_per_minute: COMMUNITY_FOLLOW_LIMITS.maxPerMinute,
    p_max_following: COMMUNITY_FOLLOW_LIMITS.maxFollowing,
  });
  if (error) throwMappedCommunityError(error);
  return data === true;
}

/** true = a follow was removed; false = there was none. Always allowed. */
export async function unfollowUser(supabase: SupabaseClient, followerUserId: string, followedUserId: string) {
  const { data, error } = await supabase.rpc('unfollow_user', {
    p_follower_id: followerUserId,
    p_followed_id: followedUserId,
  });
  if (error) throw error;
  return data === true;
}

export interface FollowedAuthor {
  /** community_authors.id */
  id: string;
  display_name: string;
  followed_at: string;
}

/** Everyone the user follows (at most COMMUNITY_FOLLOW_LIMITS.maxFollowing), newest follow first. Erased authors are skipped. */
export async function listFollowedAuthors(supabase: SupabaseClient, userId: string): Promise<FollowedAuthor[]> {
  const { data: follows, error } = await supabase
    .from('user_follows')
    .select('followed_id, created_at')
    .eq('follower_id', userId)
    .order('created_at', { ascending: false })
    .limit(COMMUNITY_FOLLOW_LIMITS.maxFollowing);
  if (error) throw error;
  const rows = (follows ?? []) as { followed_id: string; created_at: string }[];
  if (rows.length === 0) return [];
  const { data: authors, error: authorsError } = await supabase
    .from('community_authors')
    .select('id, user_id, display_name')
    .in(
      'user_id',
      rows.map((row) => row.followed_id),
    )
    .is('erased_at', null);
  if (authorsError) throw authorsError;
  const byUser = new Map(
    ((authors ?? []) as { id: string; user_id: string; display_name: string }[]).map((a) => [a.user_id, a] as const),
  );
  return rows.flatMap((row) => {
    const author = byUser.get(row.followed_id);
    return author === undefined
      ? []
      : [{ id: author.id, display_name: author.display_name, followed_at: row.created_at }];
  });
}

/** The user's own follower / following numbers (for GET /community/me/follows). */
export async function countOwnFollows(
  supabase: SupabaseClient,
  userId: string,
): Promise<{ follower_count: number; following_count: number }> {
  const [followers, following] = await Promise.all([
    supabase.from('user_follows').select('follower_id', { count: 'exact', head: true }).eq('followed_id', userId),
    supabase.from('user_follows').select('followed_id', { count: 'exact', head: true }).eq('follower_id', userId),
  ]);
  if (followers.error) throw followers.error;
  if (following.error) throw following.error;
  return { follower_count: followers.count ?? 0, following_count: following.count ?? 0 };
}

export interface RecommendedCandidateParams {
  viewerAuthorId: string | null;
  excludeAuthorIds: readonly string[];
  /** Candidates are posts created at or after this instant. */
  now: Date;
}

/**
 * The candidate pool for the recommended feed: published posts of the last RECOMMENDED_WINDOW_HOURS, newest first, at most
 * RECOMMENDED_CANDIDATE_LIMIT, minus blocked authors. Ranking is done by rankRecommended (domain), not here.
 */
export async function listRecommendedCandidates(
  supabase: SupabaseClient,
  params: RecommendedCandidateParams,
): Promise<CommunityPostRow[]> {
  const since = new Date(params.now.getTime() - RECOMMENDED_WINDOW_HOURS * 3_600_000).toISOString();
  let query = supabase
    .from('posts')
    .select(POST_SELECT)
    .eq('status', 'published')
    .gte('created_at', since)
    .lte('created_at', params.now.toISOString())
    .order('created_at', { ascending: false })
    .order('id', { ascending: false })
    .limit(RECOMMENDED_CANDIDATE_LIMIT);
  if (params.excludeAuthorIds.length > 0) {
    query = query.not('author_id', 'in', `(${params.excludeAuthorIds.join(',')})`);
  }
  const { data, error } = await query;
  if (error) throw error;
  return (data ?? []).map(normalizePostRow);
}

/** follower_count of one author (community_authors.id) after a follow / unfollow; 0 when the author has no public numbers. */
export async function getFollowerCount(
  supabase: SupabaseClient,
  authorId: string,
  viewerUserId: string,
): Promise<number> {
  const { data, error } = await supabase.rpc('follow_author_stats', {
    p_author_ids: [authorId],
    p_viewer_id: viewerUserId,
  });
  if (error) throw error;
  const row = ((data ?? []) as { follower_count: number }[])[0];
  return row?.follower_count ?? 0;
}

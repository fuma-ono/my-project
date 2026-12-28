import type { SupabaseClient } from '@supabase/supabase-js';
import type {
  AccuracyCandidate,
  AccuracyCounts,
  ActiveWeekRow,
  PopularityCandidate,
} from '../domain/communityRankings.js';
import type { GradeOutcome } from '../domain/communityPredictionGrading.js';

/**
 * Reads for the rankings (service_role only). The aggregates are SQL functions from
 * 20261230000001_community_rankings_grading.sql (named ranking_* / prediction_*, deliberately not community_*).
 *
 * "Missing" handling: until that migration (or the follow feature's view) is applied, Postgres / PostgREST answer with
 * 42P01 / 42883 / PGRST202 / PGRST205. Callers turn that into a PREPARING state instead of a 500
 * (isMissingDbObject), so the app can be deployed before the migration is applied.
 */

const MISSING_CODES = new Set(['42P01', '42883', 'PGRST200', 'PGRST202', 'PGRST205']);

export function isMissingDbObject(error: unknown): boolean {
  const code = (error as { code?: unknown } | null)?.code;
  return typeof code === 'string' && MISSING_CODES.has(code);
}

interface PopularityRow {
  author_id: string;
  handle: string | null;
  display_name: string;
  post_count: number | string;
  like_total: number | string;
}

export async function listPopularityCandidates(
  supabase: SupabaseClient,
  limit: number,
): Promise<PopularityCandidate[]> {
  const { data, error } = await supabase.rpc('ranking_popularity_candidates', { p_limit: limit });
  if (error) throw error;
  return ((data ?? []) as PopularityRow[]).map((r) => ({
    id: r.author_id,
    handle: r.handle,
    display_name: r.display_name,
    post_count: Number(r.post_count),
    like_total: Number(r.like_total),
  }));
}

interface ActiveWeekDbRow {
  author_id: string;
  handle: string | null;
  display_name: string;
  week_start: string;
}

export async function listActiveWeeks(supabase: SupabaseClient, since: Date): Promise<ActiveWeekRow[]> {
  const { data, error } = await supabase.rpc('ranking_active_weeks', { p_since: since.toISOString() });
  if (error) throw error;
  return ((data ?? []) as ActiveWeekDbRow[]).map((r) => ({
    id: r.author_id,
    handle: r.handle,
    display_name: r.display_name,
    week_start: String(r.week_start).slice(0, 10),
  }));
}

interface AccuracyRow {
  author_id: string;
  handle: string | null;
  display_name: string;
  hits: number | string;
  misses: number | string;
  draws: number | string;
}

export async function listAccuracyCandidates(
  supabase: SupabaseClient,
  minGraded: number,
  limit: number,
): Promise<AccuracyCandidate[]> {
  const { data, error } = await supabase.rpc('ranking_accuracy', { p_min_graded: minGraded, p_limit: limit });
  if (error) throw error;
  return ((data ?? []) as AccuracyRow[]).map((r) => ({
    id: r.author_id,
    handle: r.handle,
    display_name: r.display_name,
    hits: Number(r.hits),
    misses: Number(r.misses),
    draws: Number(r.draws),
  }));
}

export async function getAuthorAccuracyCounts(supabase: SupabaseClient, authorId: string): Promise<AccuracyCounts> {
  const { data, error } = await supabase.rpc('ranking_author_accuracy', { p_author_id: authorId });
  if (error) throw error;
  const row = ((data ?? []) as { hits: number | string; misses: number | string; draws: number | string }[])[0];
  return row
    ? { hits: Number(row.hits), misses: Number(row.misses), draws: Number(row.draws) }
    : { hits: 0, misses: 0, draws: 0 };
}

// ---------------------------------------------------------------------------
// Followers: the integration point with the follow feature (branch claude/fx-follow-r51).
// Contract: a view  community_follower_counts(author_id uuid, follower_count int)  with one row per author that has
// followers. This module never creates a follows table. Until the view exists (or when the read fails) every
// follower count is 0 and `available` is false, so the popularity ranking works on likes alone.
// ---------------------------------------------------------------------------
export interface FollowerCountSource {
  /** Follower counts for the given authors. `available` = false when the follow feature's view cannot be read. */
  countsFor(authorIds: readonly string[]): Promise<{ available: boolean; counts: Map<string, number> }>;
}

export function createFollowerCountSource(supabase: SupabaseClient): FollowerCountSource {
  return {
    async countsFor(authorIds) {
      const counts = new Map<string, number>();
      if (authorIds.length === 0) return { available: true, counts };
      const { data, error } = await supabase
        .from('community_follower_counts')
        .select('author_id, follower_count')
        .in('author_id', [...authorIds]);
      if (error) return { available: false, counts };
      for (const row of (data ?? []) as { author_id: string; follower_count: number | string }[]) {
        counts.set(row.author_id, Number(row.follower_count));
      }
      return { available: true, counts };
    },
  };
}

// ---------------------------------------------------------------------------
// Strengths and history
// ---------------------------------------------------------------------------
export const STRENGTH_POST_SAMPLE = 200;

export interface StrengthPostRow {
  fx_pair: { id: string; symbol: string } | null;
  event: { indicator: { id?: string; name: string; display_name: string | null } | null } | null;
}

/** The author's recent published posts with their pair and event indicator (for 得意通貨ペア・得意イベント). */
export async function listAuthorStrengthPosts(supabase: SupabaseClient, authorId: string): Promise<StrengthPostRow[]> {
  const { data, error } = await supabase
    .from('posts')
    .select(
      'fx_pair:fx_pairs(id, symbol), event:economic_events(indicator:economic_indicators(id, name, display_name))',
    )
    .eq('author_id', authorId)
    .eq('status', 'published')
    .order('created_at', { ascending: false })
    .limit(STRENGTH_POST_SAMPLE);
  if (error) throw error;
  return (data ?? []) as unknown as StrengthPostRow[];
}

export async function countAuthorPublishedPosts(supabase: SupabaseClient, authorId: string): Promise<number> {
  const { count, error } = await supabase
    .from('posts')
    .select('id', { count: 'exact', head: true })
    .eq('author_id', authorId)
    .eq('status', 'published');
  if (error) throw error;
  return count ?? 0;
}

export async function listAuthorActiveWeeks(
  supabase: SupabaseClient,
  authorId: string,
  since: Date,
): Promise<string[]> {
  const { data, error } = await supabase
    .from('posts')
    .select('created_at')
    .eq('author_id', authorId)
    .eq('status', 'published')
    .gte('created_at', since.toISOString())
    .order('created_at', { ascending: false })
    .limit(2000);
  if (error) throw error;
  return ((data ?? []) as { created_at: string }[]).map((r) => r.created_at);
}

export interface MyPredictionRow {
  post_id: string;
  event_id: string;
  fx_pair_id: string;
  window_minutes: number;
  direction: 'UP' | 'DOWN';
  created_at: string;
  post: { title: string; status: string } | null;
  fx_pair: { symbol: string } | null;
  event: {
    release_datetime: string;
    release_datetime_precision: string;
    status: string;
    indicator: { name: string; display_name: string | null } | null;
  } | null;
  grading: { outcome: GradeOutcome; graded_at: string } | { outcome: GradeOutcome; graded_at: string }[] | null;
}

export const MY_HISTORY_LIMIT = 50;

/** The author's predictions (newest first) with their stored result, if any. The prediction row itself is the immutable post-time snapshot. */
export async function listMyPredictions(supabase: SupabaseClient, authorId: string): Promise<MyPredictionRow[]> {
  const { data, error } = await supabase
    .from('post_predictions')
    .select(
      'post_id, event_id, fx_pair_id, window_minutes, direction, created_at, ' +
        'post:posts(title, status), fx_pair:fx_pairs(symbol), ' +
        'event:economic_events(release_datetime, release_datetime_precision, status, indicator:economic_indicators(name, display_name)), ' +
        'grading:prediction_gradings(outcome, graded_at)',
    )
    .eq('author_id', authorId)
    .order('created_at', { ascending: false })
    .limit(MY_HISTORY_LIMIT);
  if (error) throw error;
  return (data ?? []) as unknown as MyPredictionRow[];
}

/** The same query without the grading embed, for when prediction_gradings does not exist yet (migration not applied). */
export async function listMyPredictionsWithoutGradings(
  supabase: SupabaseClient,
  authorId: string,
): Promise<MyPredictionRow[]> {
  const { data, error } = await supabase
    .from('post_predictions')
    .select(
      'post_id, event_id, fx_pair_id, window_minutes, direction, created_at, ' +
        'post:posts(title, status), fx_pair:fx_pairs(symbol), ' +
        'event:economic_events(release_datetime, release_datetime_precision, status, indicator:economic_indicators(name, display_name))',
    )
    .eq('author_id', authorId)
    .order('created_at', { ascending: false })
    .limit(MY_HISTORY_LIMIT);
  if (error) throw error;
  return ((data ?? []) as unknown as Omit<MyPredictionRow, 'grading'>[]).map((r) => ({ ...r, grading: null }));
}

export interface PostPredictionFacts {
  post_id: string;
  author_id: string;
  event_id: string;
  fx_pair_id: string;
  window_minutes: number;
  direction: 'UP' | 'DOWN';
  created_at: string;
}

export async function getPostPrediction(supabase: SupabaseClient, postId: string): Promise<PostPredictionFacts | null> {
  const { data, error } = await supabase
    .from('post_predictions')
    .select('post_id, author_id, event_id, fx_pair_id, window_minutes, direction, created_at')
    .eq('post_id', postId)
    .maybeSingle<PostPredictionFacts>();
  if (error) throw error;
  return data;
}

export async function getStoredOutcome(supabase: SupabaseClient, postId: string): Promise<GradeOutcome | null> {
  const { data, error } = await supabase
    .from('prediction_gradings')
    .select('outcome')
    .eq('post_id', postId)
    .maybeSingle<{ outcome: GradeOutcome }>();
  if (error) throw error;
  return data?.outcome ?? null;
}

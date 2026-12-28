import type { SupabaseClient } from '@supabase/supabase-js';
import {
  bandValueToString,
  COMMUNITY_COMMENT_LIMITS,
  COMMUNITY_EDIT_WINDOW_MINUTES,
  COMMUNITY_POST_LIMITS,
  type AuthorFollowStats,
  type CommentCursor,
  type CommentListOrder,
  type CommunityCommentRow,
  type CommunityPostRow,
  type FocusPriceBand,
} from '../domain/communityPosts.js';
import type { PredictionEventFacts, PredictionInput } from '../domain/communityPredictions.js';
import { ApiError } from '../errors/ApiError.js';
import { isMissingDbObject } from './communityRankingsRepository.js';

/**
 * Community authors, terms and posts (service_role only; every community table is closed to anon / authenticated).
 * Counters and rate-limited inserts live in SQL functions (20261202000001_community_core.sql,
 * 20261202000002_community_posts_api.sql); this module only calls them.
 */

export interface CommunityAuthorRow {
  id: string;
  user_id: string;
  handle: string | null;
  display_name: string;
  status: 'active' | 'muted' | 'suspended' | 'banned';
  terms_version: number | null;
  terms_accepted_at: string | null;
  created_at: string;
  /** B11: end of a time-limited restriction (muted / suspended); null / absent = none or no expiry. */
  restricted_until?: string | null;
  /** Set on a withdrawn author (and the tombstone); null / absent = a live author. */
  erased_at?: string | null;
  /** Self introduction (community_authors.bio, at most 80 characters through the API); null / absent = none. */
  bio?: string | null;
}

const AUTHOR_COLUMNS =
  'id, user_id, handle, display_name, bio, status, terms_version, terms_accepted_at, created_at, restricted_until, erased_at';

/** Raised by the community_insert_* functions when a limit is exceeded; the hint says which one. */
const RATE_LIMITED = 'P0429';
/** Raised by community_edit_post / community_delete_comment (not found, or not the author's). */
const NOT_FOUND = 'P0404';
/** Unique violation; for post_predictions it means the same (author, event, pair, window) was predicted already. */
const UNIQUE_VIOLATION = '23505';
const PREDICTION_UNIQUE_CONSTRAINT = 'post_predictions_author_event_pair_window_key';
/** Raised by community_edit_post when the edit is not allowed; the hint says why. */
const NOT_ALLOWED = 'P0403';
/** invalid_parameter_value; with a hint it is a validation failure the SQL function explains (reply parent). */
const INVALID_PARAMETER = '22023';

interface SqlError {
  code?: string;
  hint?: string | null;
  message?: string;
  details?: string | null;
}

/** Maps the community SQL functions' custom errors to ApiError; anything else is rethrown (-> 500). */
export function throwMappedCommunityError(error: SqlError): never {
  if (error.code === RATE_LIMITED) {
    throw new ApiError('RATE_LIMITED', 'Too many requests. Please try again later.', {
      reason: error.hint ?? 'RATE_LIMITED',
    });
  }
  if (error.code === NOT_FOUND) throw ApiError.notFound();
  // comment_insert_reply: the parent is not usable (hint INVALID_PARENT_COMMENT / PARENT_IS_REPLY).
  if (error.code === INVALID_PARAMETER && typeof error.hint === 'string' && error.hint.length > 0) {
    throw new ApiError('VALIDATION_ERROR', 'The parent comment cannot be replied to.', { reason: error.hint });
  }
  if (error.code === NOT_ALLOWED) {
    throw new ApiError('FORBIDDEN', 'This action is not allowed.', { reason: error.hint ?? 'NOT_ALLOWED' });
  }
  if (
    error.code === UNIQUE_VIOLATION &&
    `${error.message ?? ''} ${error.details ?? ''}`.includes(PREDICTION_UNIQUE_CONSTRAINT)
  ) {
    throw new ApiError('CONFLICT', 'You already have a prediction for this event, pair and window.', {
      reason: 'PREDICTION_ALREADY_EXISTS',
    });
  }
  throw error as Error;
}

// ---------------------------------------------------------------------------
// Authors and terms
// ---------------------------------------------------------------------------

export async function getAuthorByUserId(supabase: SupabaseClient, userId: string): Promise<CommunityAuthorRow | null> {
  const { data, error } = await supabase
    .from('community_authors')
    .select(AUTHOR_COLUMNS)
    .eq('user_id', userId)
    .maybeSingle<CommunityAuthorRow>();
  if (error) throw error;
  if (
    data !== null &&
    (data.status === 'muted' || data.status === 'suspended') &&
    typeof data.restricted_until === 'string' &&
    Date.parse(data.restricted_until) <= Date.now()
  ) {
    // A time-limited restriction (B11, delegate: at most 7 days) has run out: lift it (audited) and read the author again.
    const { error: liftError } = await supabase.rpc('community_lift_expired_restriction', { p_author_id: data.id });
    if (liftError) throw liftError;
    const { data: refreshed, error: refreshError } = await supabase
      .from('community_authors')
      .select(AUTHOR_COLUMNS)
      .eq('user_id', userId)
      .maybeSingle<CommunityAuthorRow>();
    if (refreshError) throw refreshError;
    return refreshed;
  }
  return data;
}

/** Creates the author row if missing (race-safe: a concurrent insert is ignored), then returns it. */
export async function ensureAuthor(
  supabase: SupabaseClient,
  userId: string,
  displayName: string,
): Promise<CommunityAuthorRow> {
  const { error } = await supabase
    .from('community_authors')
    .upsert({ user_id: userId, display_name: displayName }, { onConflict: 'user_id', ignoreDuplicates: true });
  if (error) throw error;
  const author = await getAuthorByUserId(supabase, userId);
  if (author === null) throw ApiError.internal();
  return author;
}

export async function setAuthorDisplayName(
  supabase: SupabaseClient,
  userId: string,
  displayName: string,
): Promise<CommunityAuthorRow> {
  const { data, error } = await supabase
    .from('community_authors')
    .update({ display_name: displayName })
    .eq('user_id', userId)
    .select(AUTHOR_COLUMNS)
    .single<CommunityAuthorRow>();
  if (error) throw error;
  return data;
}

/** Sets (or, with null, clears) the author's bio. The caller has validated the length and run the content filter. */
export async function setAuthorBio(
  supabase: SupabaseClient,
  userId: string,
  bio: string | null,
): Promise<CommunityAuthorRow> {
  const { data, error } = await supabase
    .from('community_authors')
    .update({ bio })
    .eq('user_id', userId)
    .select(AUTHOR_COLUMNS)
    .single<CommunityAuthorRow>();
  if (error) throw error;
  return data;
}

/** The bios of the given authors (community_authors.id -> bio); authors without one are absent. */
export async function getAuthorBios(
  supabase: SupabaseClient,
  authorIds: readonly string[],
): Promise<Map<string, string>> {
  const ids = [...new Set(authorIds)];
  if (ids.length === 0) return new Map();
  const { data, error } = await supabase.from('community_authors').select('id, bio').in('id', ids);
  if (error) throw error;
  const bios = new Map<string, string>();
  for (const row of (data ?? []) as { id: string; bio: string | null }[]) {
    if (typeof row.bio === 'string' && row.bio.length > 0) bios.set(row.id, row.bio);
  }
  return bios;
}

export async function setAuthorTerms(
  supabase: SupabaseClient,
  userId: string,
  version: number,
): Promise<CommunityAuthorRow> {
  const { data, error } = await supabase
    .from('community_authors')
    .update({ terms_version: version, terms_accepted_at: new Date().toISOString() })
    .eq('user_id', userId)
    .select(AUTHOR_COLUMNS)
    .single<CommunityAuthorRow>();
  if (error) throw error;
  return data;
}

/** Highest published terms version, or null when terms_versions is empty. */
export async function getLatestTermsVersion(supabase: SupabaseClient): Promise<number | null> {
  const { data, error } = await supabase
    .from('terms_versions')
    .select('version')
    .order('version', { ascending: false })
    .limit(1);
  if (error) throw error;
  const row = (data as { version: number }[] | null)?.[0];
  return row?.version ?? null;
}

export async function getAuthorById(supabase: SupabaseClient, authorId: string): Promise<CommunityAuthorRow | null> {
  const { data, error } = await supabase
    .from('community_authors')
    .select(AUTHOR_COLUMNS)
    .eq('id', authorId)
    .maybeSingle<CommunityAuthorRow>();
  if (error) throw error;
  return data;
}

/**
 * community_authors.id of everyone the user has blocked (blocks.blocked_id is a user id, posts.author_id an author id).
 * Used to exclude their posts / comments on the server side.
 */
export async function listBlockedAuthorIds(supabase: SupabaseClient, userId: string): Promise<string[]> {
  const { data: blocks, error } = await supabase.from('blocks').select('blocked_id').eq('blocker_id', userId);
  if (error) throw error;
  const blockedUserIds = ((blocks ?? []) as { blocked_id: string }[]).map((row) => row.blocked_id);
  if (blockedUserIds.length === 0) return [];
  const { data: authors, error: authorsError } = await supabase
    .from('community_authors')
    .select('id')
    .in('user_id', blockedUserIds);
  if (authorsError) throw authorsError;
  return ((authors ?? []) as { id: string }[]).map((row) => row.id);
}

/** Whether `blockerUserId` has blocked `blockedUserId`. */
export async function hasBlocked(
  supabase: SupabaseClient,
  blockerUserId: string,
  blockedUserId: string,
): Promise<boolean> {
  const { data, error } = await supabase
    .from('blocks')
    .select('blocker_id')
    .eq('blocker_id', blockerUserId)
    .eq('blocked_id', blockedUserId)
    .maybeSingle();
  if (error) throw error;
  return data !== null;
}

// ---------------------------------------------------------------------------
// Posts
// ---------------------------------------------------------------------------

export const POST_SELECT =
  'id, author_id, kind, title, body, status, fx_pair_id, event_id, like_count, comment_count, save_count, created_at, edited_at, ' +
  'author:community_authors(id, handle, display_name, bio), ' +
  'fx_pair:fx_pairs(id, symbol), ' +
  'event:economic_events(id, release_datetime, indicator:economic_indicators(name, display_name)), ' +
  'prediction:post_predictions(direction, window_minutes)';

/** The one-to-one embed can arrive as an object or a one-element array depending on PostgREST's relationship detection. */
export function normalizePostRow(raw: unknown): CommunityPostRow {
  const row = raw as CommunityPostRow & { prediction: unknown };
  const prediction = Array.isArray(row.prediction) ? (row.prediction[0] ?? null) : (row.prediction ?? null);
  return { ...row, prediction: prediction as CommunityPostRow['prediction'] };
}

export interface ListPostsParams {
  viewerAuthorId: string | null;
  excludeAuthorIds: readonly string[];
  /** When set, only posts by these authors (the 「フォロー中」 feed). An empty list matches nothing. */
  onlyAuthorIds?: readonly string[] | undefined;
  fxPairId?: string | undefined;
  eventId?: string | undefined;
  kind?: 'ANALYSIS' | 'PREDICTION' | undefined;
  cursor?: { createdAt: string; id: string } | undefined;
  /** Page size; limit + 1 rows are fetched. */
  limit: number;
}

/**
 * Newest first, keyset-paged on (created_at desc, id desc). Other users' held posts are never returned;
 * the viewer's own held posts are. Posts by authors the viewer blocked are excluded.
 */
export async function listPosts(supabase: SupabaseClient, params: ListPostsParams): Promise<CommunityPostRow[]> {
  let query = supabase
    .from('posts')
    .select(POST_SELECT)
    .order('created_at', { ascending: false })
    .order('id', { ascending: false })
    .limit(params.limit + 1);
  query = params.viewerAuthorId
    ? query.or(`status.neq.held,author_id.eq.${params.viewerAuthorId}`)
    : query.neq('status', 'held');
  if (params.excludeAuthorIds.length > 0) {
    query = query.not('author_id', 'in', `(${params.excludeAuthorIds.join(',')})`);
  }
  if (params.onlyAuthorIds !== undefined) {
    if (params.onlyAuthorIds.length === 0) return [];
    query = query.in('author_id', [...params.onlyAuthorIds]);
  }
  if (params.fxPairId) query = query.eq('fx_pair_id', params.fxPairId);
  if (params.eventId) query = query.eq('event_id', params.eventId);
  if (params.kind) query = query.eq('kind', params.kind);
  if (params.cursor) {
    const { createdAt, id } = params.cursor;
    query = query.or(`created_at.lt.${createdAt},and(created_at.eq.${createdAt},id.lt.${id})`);
  }
  const { data, error } = await query;
  if (error) throw error;
  return (data ?? []).map(normalizePostRow);
}

export async function getPostById(supabase: SupabaseClient, postId: string): Promise<CommunityPostRow | null> {
  const { data, error } = await supabase.from('posts').select(POST_SELECT).eq('id', postId).maybeSingle();
  if (error) throw error;
  return data === null ? null : normalizePostRow(data);
}

export async function fxPairExists(supabase: SupabaseClient, fxPairId: string): Promise<boolean> {
  const { data, error } = await supabase
    .from('fx_pairs')
    .select('id')
    .eq('id', fxPairId)
    .eq('is_active', true)
    .maybeSingle();
  if (error) throw error;
  return data !== null;
}

/** The symbol of an active pair (for the focus band's sane range), or null. */
export async function getFxPairSymbol(supabase: SupabaseClient, fxPairId: string): Promise<string | null> {
  const { data, error } = await supabase
    .from('fx_pairs')
    .select('symbol')
    .eq('id', fxPairId)
    .maybeSingle<{ symbol: string }>();
  if (error) throw error;
  return data?.symbol ?? null;
}

export async function eventExists(supabase: SupabaseClient, eventId: string): Promise<boolean> {
  const { data, error } = await supabase.from('economic_events').select('id').eq('id', eventId).maybeSingle();
  if (error) throw error;
  return data !== null;
}

export interface NewPost {
  authorId: string;
  title: string;
  body: string;
  fxPairId: string | null;
  eventId: string | null;
  /** B4: present = a PREDICTION post (the post row and the post_predictions row are inserted in one SQL function call). */
  prediction?: PredictionInput | undefined;
  /** Initial status: 'published' (default) or 'held' (the content check asked to hold it). */
  status?: 'published' | 'held';
  /** 注目価格帯 (decimal strings, validated by the caller). Inserted in the same transaction as the post. */
  focusPriceBand?: FocusPriceBand | null | undefined;
}

/** The facts that decide whether an event can be predicted; null when the event does not exist. */
export async function getPredictionEventFacts(
  supabase: SupabaseClient,
  eventId: string,
): Promise<PredictionEventFacts | null> {
  const { data, error } = await supabase
    .from('economic_events')
    .select('release_datetime, release_datetime_precision, status')
    .eq('id', eventId)
    .maybeSingle<PredictionEventFacts>();
  if (error) throw error;
  return data;
}

/**
 * Creates an ANALYSIS post, or a PREDICTION post when `post.prediction` is set, through community_insert_post
 * (advisory lock + 24 h count + cooldown, and for a prediction the post_predictions row, all in one transaction:
 * if either insert fails neither remains). Over a limit -> 429 RATE_LIMITED (details.reason = DAILY_LIMIT /
 * COOLDOWN / PREDICTION_DAILY_LIMIT). A second prediction for the same (author, event, pair, window) -> 409 CONFLICT
 * (details.reason = PREDICTION_ALREADY_EXISTS). `status` is 'published' (default) or 'held' (B5 content check).
 * Returns the new post's id.
 */
export async function insertPost(supabase: SupabaseClient, post: NewPost): Promise<string> {
  if (post.focusPriceBand) {
    const { data, error } = await supabase.rpc('post_insert_with_focus_band', {
      ...insertPostArgs(post),
      p_band_low: post.focusPriceBand.low,
      p_band_high: post.focusPriceBand.high,
    });
    if (error) throwMappedCommunityError(error);
    return data as string;
  }
  const { data, error } = await supabase.rpc('community_insert_post', insertPostArgs(post)).single<{ id: string }>();
  if (error) throwMappedCommunityError(error);
  return data.id;
}

function insertPostArgs(post: NewPost) {
  return {
    p_author_id: post.authorId,
    p_kind: post.prediction === undefined ? 'ANALYSIS' : 'PREDICTION',
    p_title: post.title,
    p_body: post.body,
    p_fx_pair_id: post.fxPairId,
    p_event_id: post.eventId,
    p_status: post.status ?? 'published',
    p_prediction_direction: post.prediction?.direction ?? null,
    p_prediction_window_minutes: post.prediction?.window_minutes ?? null,
    p_max_posts_per_day: COMMUNITY_POST_LIMITS.maxPerDay,
    p_max_predictions_per_day: COMMUNITY_POST_LIMITS.maxPredictionsPerDay,
    p_cooldown_seconds: COMMUNITY_POST_LIMITS.cooldownSeconds,
  };
}

/**
 * Edits title / body through community_edit_post: row lock, ownership, status, edit window and (prediction posts)
 * event-not-yet-released checks, the old text is kept in post_revisions, edited_at is set. Prediction fields are
 * never touched. Not found / not own -> 404; not allowed -> 403 (details.reason EDIT_WINDOW_EXPIRED / POST_NOT_EDITABLE).
 */
export async function editPost(
  supabase: SupabaseClient,
  postId: string,
  authorId: string,
  changes: { title?: string | undefined; body?: string | undefined },
): Promise<void> {
  const { error } = await supabase.rpc('community_edit_post', {
    p_post_id: postId,
    p_author_id: authorId,
    p_title: changes.title ?? null,
    p_body: changes.body ?? null,
    p_edit_window_minutes: COMMUNITY_EDIT_WINDOW_MINUTES,
  });
  if (error) throwMappedCommunityError(error);
}

/**
 * Sets (a band) or removes (null) the focus price band through post_edit_focus_band: the same conditions as editPost (own
 * post, published / held, edit window, prediction posts before the event). Not found / not own -> 404; not allowed -> 403.
 */
export async function editFocusBand(
  supabase: SupabaseClient,
  postId: string,
  authorId: string,
  band: FocusPriceBand | null,
): Promise<void> {
  const { error } = await supabase.rpc('post_edit_focus_band', {
    p_post_id: postId,
    p_author_id: authorId,
    p_band_low: band?.low ?? null,
    p_band_high: band?.high ?? null,
    p_clear: band === null,
    p_edit_window_minutes: COMMUNITY_EDIT_WINDOW_MINUTES,
  });
  if (error) throwMappedCommunityError(error);
}

/** Soft delete (status deleted_by_author). Only published / held posts change; moderated ones are left alone. */
export async function softDeletePost(supabase: SupabaseClient, postId: string, authorId: string): Promise<boolean> {
  const { data: own, error: ownError } = await supabase
    .from('posts')
    .select('id')
    .eq('id', postId)
    .eq('author_id', authorId)
    .maybeSingle();
  if (ownError) throw ownError;
  if (own === null) return false;
  const { error } = await supabase
    .from('posts')
    .update({ status: 'deleted_by_author', deleted_at: new Date().toISOString() })
    .eq('id', postId)
    .eq('author_id', authorId)
    .in('status', ['published', 'held']);
  if (error) throw error;
  return true;
}

/**
 * Which of the given posts the user has liked / saved. When `authorIds` is given (follow feature ON), it also returns the
 * follow numbers of those authors (one follow_author_stats call); otherwise `authorFollow` stays undefined.
 */
export async function getViewerPostFlags(
  supabase: SupabaseClient,
  userId: string,
  postIds: readonly string[],
  authorIds?: readonly string[],
): Promise<{
  likedPostIds: Set<string>;
  savedPostIds: Set<string>;
  authorFollow?: Map<string, AuthorFollowStats> | undefined;
  focusBands?: Map<string, FocusPriceBand>;
}> {
  if (postIds.length === 0) return { likedPostIds: new Set(), savedPostIds: new Set(), focusBands: new Map() };
  const uniqueAuthorIds = authorIds === undefined ? [] : [...new Set(authorIds)];
  const [likes, saves, stats, bands] = await Promise.all([
    supabase
      .from('likes')
      .select('post_id')
      .eq('user_id', userId)
      .in('post_id', [...postIds]),
    supabase
      .from('saves')
      .select('post_id')
      .eq('user_id', userId)
      .in('post_id', [...postIds]),
    uniqueAuthorIds.length === 0
      ? Promise.resolve({ data: null, error: null })
      : supabase.rpc('follow_author_stats', { p_author_ids: uniqueAuthorIds, p_viewer_id: userId }),
    supabase
      .from('post_focus_bands')
      .select('post_id, low, high')
      .in('post_id', [...postIds]),
  ]);
  if (likes.error) throw likes.error;
  if (saves.error) throw saves.error;
  if (stats.error) throw stats.error;
  // The band table may not exist yet (backend deployed before the migration): then no post has a band.
  if (bands.error && !isMissingDbObject(bands.error)) throw bands.error;
  const result: {
    likedPostIds: Set<string>;
    savedPostIds: Set<string>;
    authorFollow?: Map<string, AuthorFollowStats>;
    focusBands: Map<string, FocusPriceBand>;
  } = {
    focusBands: new Map(
      ((bands.data ?? []) as { post_id: string; low: number | string; high: number | string }[]).map((row) => [
        row.post_id,
        { low: bandValueToString(row.low), high: bandValueToString(row.high) },
      ]),
    ),
    likedPostIds: new Set(((likes.data ?? []) as { post_id: string }[]).map((row) => row.post_id)),
    savedPostIds: new Set(((saves.data ?? []) as { post_id: string }[]).map((row) => row.post_id)),
  };
  if (uniqueAuthorIds.length > 0) {
    result.authorFollow = new Map(
      ((stats.data ?? []) as (AuthorFollowStats & { author_id: string })[]).map((row) => [
        row.author_id,
        {
          follower_count: row.follower_count,
          following_count: row.following_count,
          followed_by_me: row.followed_by_me,
        },
      ]),
    );
  }
  return result;
}

// ---------------------------------------------------------------------------
// Comments
// ---------------------------------------------------------------------------

const COMMENT_SELECT =
  'id, post_id, author_id, body, status, created_at, author:community_authors(id, handle, display_name, bio)';

export interface ListCommentsParams {
  postId: string;
  viewerAuthorId: string | null;
  excludeAuthorIds: readonly string[];
  /** null / absent = top-level comments; set = the replies of that comment. */
  parentId?: string | null | undefined;
  /** oldest = the original list (created_at asc); latest = created_at desc; popular = like_count desc, then newest. */
  order?: CommentListOrder | undefined;
  cursor?: CommentCursor | undefined;
  /** Page size; limit + 1 rows are fetched. */
  limit: number;
}

/** A listed comment plus the like_count the page was sorted on (the popular cursor carries it). */
export type ListedComment = CommunityCommentRow & { sort_like_count: number };

/**
 * One page of comments (comment_list_page picks and orders the ids; the rows are then read). Other users' held comments are
 * never returned (the viewer's own are); comments by authors the viewer blocked are excluded. Non-public statuses come
 * back as rows and are turned into frames by the domain layer. Replies are not part of the top-level list.
 */
export async function listComments(supabase: SupabaseClient, params: ListCommentsParams): Promise<ListedComment[]> {
  const { data: page, error: pageError } = await supabase.rpc('comment_list_page', {
    p_post_id: params.postId,
    p_viewer_author_id: params.viewerAuthorId,
    p_exclude_author_ids: [...params.excludeAuthorIds],
    p_parent_id: params.parentId ?? null,
    p_sort: params.order ?? 'oldest',
    p_cursor_likes: params.cursor?.likes ?? null,
    p_cursor_created_at: params.cursor?.createdAt ?? null,
    p_cursor_id: params.cursor?.id ?? null,
    p_limit: params.limit + 1,
  });
  if (pageError) throw pageError;
  const ordered = (page ?? []) as { id: string; like_count: number }[];
  if (ordered.length === 0) return [];
  const { data, error } = await supabase
    .from('comments')
    .select(COMMENT_SELECT)
    .in(
      'id',
      ordered.map((row) => row.id),
    );
  if (error) throw error;
  const byId = new Map(((data ?? []) as unknown as CommunityCommentRow[]).map((row) => [row.id, row] as const));
  return ordered.flatMap((entry) => {
    const row = byId.get(entry.id);
    return row === undefined ? [] : [{ ...row, sort_like_count: entry.like_count }];
  });
}

/** like_count and liked_by_me for each comment id (comments without likes are 0 / false). */
export async function getCommentLikeStats(
  supabase: SupabaseClient,
  commentIds: readonly string[],
  userId: string,
): Promise<Map<string, { like_count: number; liked_by_me: boolean }>> {
  const ids = [...new Set(commentIds)];
  if (ids.length === 0) return new Map();
  const { data, error } = await supabase.rpc('comment_like_stats', { p_comment_ids: ids, p_viewer_id: userId });
  if (error) throw error;
  return new Map(
    ((data ?? []) as { comment_id: string; like_count: number; liked_by_me: boolean }[]).map((row) => [
      row.comment_id,
      { like_count: row.like_count, liked_by_me: row.liked_by_me },
    ]),
  );
}

/** Replies the viewer can see, per parent comment (parents without replies are absent = 0). */
export async function getReplyCounts(
  supabase: SupabaseClient,
  parentIds: readonly string[],
  viewerAuthorId: string | null,
  excludeAuthorIds: readonly string[],
): Promise<Map<string, number>> {
  const ids = [...new Set(parentIds)];
  if (ids.length === 0) return new Map();
  const { data, error } = await supabase.rpc('comment_reply_counts', {
    p_parent_ids: ids,
    p_viewer_author_id: viewerAuthorId,
    p_exclude_author_ids: [...excludeAuthorIds],
  });
  if (error) throw error;
  return new Map(
    ((data ?? []) as { parent_comment_id: string; reply_count: number }[]).map((row) => [
      row.parent_comment_id,
      row.reply_count,
    ]),
  );
}

/** The parent comment id of each reply among the given comments (top-level comments are absent). */
export async function getReplyParents(
  supabase: SupabaseClient,
  commentIds: readonly string[],
): Promise<Map<string, string>> {
  const ids = [...new Set(commentIds)];
  if (ids.length === 0) return new Map();
  const { data, error } = await supabase
    .from('comment_replies')
    .select('comment_id, parent_comment_id')
    .in('comment_id', ids);
  if (error) throw error;
  return new Map(
    ((data ?? []) as { comment_id: string; parent_comment_id: string }[]).map((row) => [
      row.comment_id,
      row.parent_comment_id,
    ]),
  );
}

/** Adds / removes the user's like on a comment (idempotent). Returns whether anything changed. */
export async function setCommentLike(
  supabase: SupabaseClient,
  commentId: string,
  userId: string,
  add: boolean,
): Promise<boolean> {
  const { data, error } = await supabase.rpc(add ? 'comment_like_add' : 'comment_like_remove', {
    p_comment_id: commentId,
    p_user_id: userId,
  });
  if (error) throw error;
  return data === true;
}

export async function getCommentById(supabase: SupabaseClient, commentId: string): Promise<CommunityCommentRow | null> {
  const { data, error } = await supabase.from('comments').select(COMMENT_SELECT).eq('id', commentId).maybeSingle();
  if (error) throw error;
  return data === null ? null : (data as unknown as CommunityCommentRow);
}

/**
 * Creates a comment through community_insert_comment (advisory lock + per-day / per-minute counts + cooldown, and
 * the published-only comment_count, all atomically). Over a limit -> 429 RATE_LIMITED (details.reason). `status`
 * is 'published'; B5 decides held vs published later. Returns the new comment's id.
 */
export async function insertComment(
  supabase: SupabaseClient,
  postId: string,
  authorId: string,
  body: string,
  status: 'published' | 'held' = 'published',
): Promise<string> {
  const { data, error } = await supabase
    .rpc('community_insert_comment', {
      p_post_id: postId,
      p_author_id: authorId,
      p_body: body,
      p_status: status,
      p_max_per_day: COMMUNITY_COMMENT_LIMITS.maxPerDay,
      p_max_per_minute: COMMUNITY_COMMENT_LIMITS.maxPerMinute,
      p_cooldown_seconds: COMMUNITY_COMMENT_LIMITS.cooldownSeconds,
    })
    .single<{ id: string }>();
  if (error) throwMappedCommunityError(error);
  return data.id;
}

/**
 * Creates a reply through comment_insert_reply (it calls community_insert_comment, so the limits and counters are the
 * same, and records the parent in one transaction). The parent must be a published top-level comment of the same post:
 * missing -> 404, otherwise 422 (details.reason INVALID_PARENT_COMMENT / PARENT_IS_REPLY). Returns the new comment's id.
 */
export async function insertReply(
  supabase: SupabaseClient,
  postId: string,
  authorId: string,
  parentCommentId: string,
  body: string,
  status: 'published' | 'held' = 'published',
): Promise<string> {
  const { data, error } = await supabase.rpc('comment_insert_reply', {
    p_post_id: postId,
    p_author_id: authorId,
    p_parent_comment_id: parentCommentId,
    p_body: body,
    p_status: status,
    p_max_per_day: COMMUNITY_COMMENT_LIMITS.maxPerDay,
    p_max_per_minute: COMMUNITY_COMMENT_LIMITS.maxPerMinute,
    p_cooldown_seconds: COMMUNITY_COMMENT_LIMITS.cooldownSeconds,
  });
  if (error) throwMappedCommunityError(error);
  return data as string;
}

/**
 * Soft-deletes the author's own comment (status deleted_by_author) and, if it was published, decrements the post's
 * comment_count - one transaction (community_delete_comment). Already deleted -> no change (idempotent).
 * Not found / not the author's -> 404.
 */
export async function deleteComment(supabase: SupabaseClient, commentId: string, authorId: string): Promise<void> {
  const { error } = await supabase.rpc('community_delete_comment', {
    p_comment_id: commentId,
    p_author_id: authorId,
  });
  if (error) throwMappedCommunityError(error);
}

// ---------------------------------------------------------------------------
// Likes and saves (idempotent; the counters move only when a row really appears / disappears)
// ---------------------------------------------------------------------------

export type ReactionKind = 'like' | 'save';

const REACTION_FUNCTIONS = {
  like: { add: 'community_like_post', remove: 'community_unlike_post' },
  save: { add: 'community_save_post', remove: 'community_unsave_post' },
} as const;

/**
 * Adds (add = true) or removes the user's like / save through the B1 SQL functions, which insert / delete the
 * row and adjust posts.like_count / save_count in one statement batch. Returns whether anything changed
 * (false = it was already in that state; the call is still a success).
 */
export async function setReaction(
  supabase: SupabaseClient,
  kind: ReactionKind,
  postId: string,
  userId: string,
  add: boolean,
): Promise<boolean> {
  const fn = add ? REACTION_FUNCTIONS[kind].add : REACTION_FUNCTIONS[kind].remove;
  const { data, error } = await supabase.rpc(fn, { p_post_id: postId, p_user_id: userId });
  if (error) throw error;
  return data === true;
}

export interface SavedPostEntry {
  /** posts.id (so the entry can be paged with the shared cursor helpers). */
  id: string;
  /** When the user saved it (the sort key; microsecond precision string from the DB). */
  created_at: string;
  /** null when the post no longer exists. */
  post: CommunityPostRow | null;
}

export interface ListSavedPostsParams {
  userId: string;
  cursor?: { createdAt: string; id: string } | undefined;
  /** Page size; limit + 1 entries are fetched. */
  limit: number;
}

/** The user's saved posts, most recently saved first, keyset-paged on (saves.created_at desc, post_id desc). */
export async function listSavedPosts(
  supabase: SupabaseClient,
  params: ListSavedPostsParams,
): Promise<SavedPostEntry[]> {
  let query = supabase
    .from('saves')
    .select('post_id, created_at')
    .eq('user_id', params.userId)
    .order('created_at', { ascending: false })
    .order('post_id', { ascending: false })
    .limit(params.limit + 1);
  if (params.cursor) {
    const { createdAt, id } = params.cursor;
    query = query.or(`created_at.lt.${createdAt},and(created_at.eq.${createdAt},post_id.lt.${id})`);
  }
  const { data, error } = await query;
  if (error) throw error;
  const saves = (data ?? []) as { post_id: string; created_at: string }[];
  if (saves.length === 0) return [];

  const { data: posts, error: postsError } = await supabase
    .from('posts')
    .select(POST_SELECT)
    .in(
      'id',
      saves.map((row) => row.post_id),
    );
  if (postsError) throw postsError;
  const byId = new Map(
    ((posts ?? []) as unknown as { id: string }[]).map((row) => [row.id, normalizePostRow(row)] as const),
  );
  return saves.map((row) => ({ id: row.post_id, created_at: row.created_at, post: byId.get(row.post_id) ?? null }));
}

import type { CommunityPostRow } from './communityPosts.js';

/**
 * Follow and the 「おすすめ」 ranking (owner spec: ④-2 フォロー, ④-3 おすすめ投稿 / フォロー中のユーザー).
 * Pure functions and constants only: no DB access, no personalisation. The same input always gives the same order.
 */

/** Rate limits passed to follow_user (20261229000001_community_follows.sql). */
export const COMMUNITY_FOLLOW_LIMITS = {
  maxPerDay: 50,
  maxPerMinute: 10,
  /** Also keeps the 「フォロー中」 author list short enough for one request. */
  maxFollowing: 100,
} as const;

// ---------------------------------------------------------------------------
// おすすめ (recommended) ranking
//
//   engagement = LIKE_WEIGHT * like_count + COMMENT_WEIGHT * comment_count + SAVE_WEIGHT * save_count
//   score      = engagement * 0.5 ^ (age_hours / HALF_LIFE_HOURS)
//
// Only published posts created in the last WINDOW_HOURS are candidates. Order: score desc, then created_at desc, then
// id desc (so posts without any engagement still appear, newest first, after the engaged ones). The viewer's own
// posts count like any other. Blocked authors, held / restricted / hidden / removed / deleted posts and the tombstone
// author are excluded. The counters are the public ones already shown on each card; nothing about the viewer is used.
// ---------------------------------------------------------------------------
export const RECOMMENDED_LIKE_WEIGHT = 1;
export const RECOMMENDED_COMMENT_WEIGHT = 2;
export const RECOMMENDED_SAVE_WEIGHT = 3;
export const RECOMMENDED_HALF_LIFE_HOURS = 24;
export const RECOMMENDED_WINDOW_HOURS = 24 * 7;
/** At most this many candidates are read and ranked; at most RECOMMENDED_MAX_ITEMS are ever returned over all pages. */
export const RECOMMENDED_CANDIDATE_LIMIT = 200;
export const RECOMMENDED_MAX_ITEMS = 100;

/** The fixed tombstone author row that stands for a withdrawn user (B7a). */
export const COMMUNITY_TOMBSTONE_AUTHOR_ID = '00000000-0000-4000-8000-000000000b7a';

export function recommendedScore(
  post: Pick<CommunityPostRow, 'like_count' | 'comment_count' | 'save_count' | 'created_at'>,
  now: Date,
): number {
  const engagement =
    RECOMMENDED_LIKE_WEIGHT * post.like_count +
    RECOMMENDED_COMMENT_WEIGHT * post.comment_count +
    RECOMMENDED_SAVE_WEIGHT * post.save_count;
  const ageHours = Math.max(0, (now.getTime() - new Date(post.created_at).getTime()) / 3_600_000);
  return engagement * Math.pow(0.5, ageHours / RECOMMENDED_HALF_LIFE_HOURS);
}

/** Keeps rankable posts only and sorts them by the formula above. Does not mutate the input. */
export function rankRecommended(rows: readonly CommunityPostRow[], now: Date): CommunityPostRow[] {
  const cutoff = now.getTime() - RECOMMENDED_WINDOW_HOURS * 3_600_000;
  return rows
    .filter(
      (row) =>
        row.status === 'published' &&
        row.author_id !== COMMUNITY_TOMBSTONE_AUTHOR_ID &&
        new Date(row.created_at).getTime() >= cutoff,
    )
    .map((row) => ({ row, score: recommendedScore(row, now), time: new Date(row.created_at).getTime() }))
    .sort((a, b) => b.score - a.score || b.time - a.time || (a.row.id < b.row.id ? 1 : a.row.id > b.row.id ? -1 : 0))
    .map((entry) => entry.row);
}

/**
 * Cursor of the recommended feed: the offset into the ranked list and the instant the ranking was computed at, so the
 * next page is scored at the same `now` (decay does not reshuffle the list between pages).
 */
export interface RecommendedCursor {
  offset: number;
  asOf: string;
}

export function encodeRecommendedCursor(cursor: RecommendedCursor): string {
  return Buffer.from(JSON.stringify({ o: cursor.offset, t: cursor.asOf }), 'utf8').toString('base64url');
}

/** null when malformed (the route answers 422). */
export function decodeRecommendedCursor(value: string): RecommendedCursor | null {
  try {
    const parsed: unknown = JSON.parse(Buffer.from(value, 'base64url').toString('utf8'));
    if (typeof parsed !== 'object' || parsed === null) return null;
    const { o, t } = parsed as { o?: unknown; t?: unknown };
    if (typeof o !== 'number' || !Number.isInteger(o) || o < 0 || o > RECOMMENDED_MAX_ITEMS) return null;
    if (typeof t !== 'string' || Number.isNaN(Date.parse(t))) return null;
    return { offset: o, asOf: t };
  } catch {
    return null;
  }
}

/** One page of the ranked list plus the cursor of the next one (null at the end or at RECOMMENDED_MAX_ITEMS). */
export function pageRecommended(
  ranked: readonly CommunityPostRow[],
  offset: number,
  limit: number,
  asOf: string,
): { items: CommunityPostRow[]; nextCursor: string | null } {
  const capped = ranked.slice(0, RECOMMENDED_MAX_ITEMS);
  const items = capped.slice(offset, offset + limit);
  const next = offset + limit;
  return {
    items,
    nextCursor: next < capped.length ? encodeRecommendedCursor({ offset: next, asOf }) : null,
  };
}

import { formatIsoSeconds } from './notifications.js';

/**
 * Community posts: pure functions only (limits, visibility/state mapping, cursors, response shaping).
 * No DB access, no price/chart data anywhere. Predictions are direction + exact event + pair + window only
 * and are never evaluated here (status is always "UNVERIFIED"). Design: design_v2_data.txt B / D(b) DC-4.
 */

/** Character limits. Must match community_limit() in 20261202000001_community_core.sql (the DB CHECKs). */
export const COMMUNITY_TITLE_MAX_CHARS = 40;
export const COMMUNITY_BODY_MAX_CHARS = 400;
export const COMMUNITY_COMMENT_MAX_CHARS = 200;
export const COMMUNITY_DISPLAY_NAME_MAX_CHARS = 24;
/** Author bio (self introduction). The DB column allows 160; the API accepts 80. */
export const COMMUNITY_BIO_MAX_CHARS = 80;

/** Rate limits passed to community_insert_post / community_insert_comment (null = no limit). Settings values (B.3 / B.4). */
export const COMMUNITY_POST_LIMITS = {
  maxPerDay: 5,
  maxPredictionsPerDay: 3,
  cooldownSeconds: 60,
} as const;
export const COMMUNITY_COMMENT_LIMITS = {
  maxPerDay: 30,
  maxPerMinute: 10,
  cooldownSeconds: 15,
} as const;

/** Edit window (B.2 plan b): the body may be edited for this long after posting. Prediction fields are never editable. */
export const COMMUNITY_EDIT_WINDOW_MINUTES = 15;

export const COMMUNITY_PAGE_DEFAULT_LIMIT = 10;
export const COMMUNITY_PAGE_MAX_LIMIT = 20;

/** Posts and comments share the same status vocabulary (see the B1 migration). */
export type CommunityContentStatus = 'published' | 'held' | 'restricted' | 'hidden' | 'deleted_by_author' | 'removed';

/** What a viewer is told about a post/comment. Everything except PUBLISHED / HELD is a "frame" (no body, no author). */
export type CommunityContentState = 'PUBLISHED' | 'HELD' | 'MODERATED' | 'UNDER_REVIEW' | 'DELETED_BY_AUTHOR';

/**
 * Maps the stored status to the state a viewer sees. held is visible only to its author (null for everyone else =
 * not found). hidden / removed look the same from outside (MODERATED); restricted = auto-restricted by reports.
 */
export function contentStateFor(status: CommunityContentStatus, isOwn: boolean): CommunityContentState | null {
  switch (status) {
    case 'published':
      return 'PUBLISHED';
    case 'held':
      return isOwn ? 'HELD' : null;
    case 'restricted':
      return 'UNDER_REVIEW';
    case 'hidden':
    case 'removed':
      return 'MODERATED';
    case 'deleted_by_author':
      return 'DELETED_BY_AUTHOR';
  }
}

/** Number of code points, which is what Postgres char_length() counts (not UTF-16 units). */
export function charLength(value: string): number {
  return [...value].length;
}

/** Display names that look like the operator (impersonation). Substring match on the lower-cased name. */
const RESERVED_NAME_PARTS = ['admin', 'official', 'moderator', 'support', '運営', '公式', '管理者', '事務局'];

export function isReservedDisplayName(name: string): boolean {
  const lower = name.toLowerCase();
  return RESERVED_NAME_PARTS.some((part) => lower.includes(part));
}

/** Initial auto-generated display name ("ユーザー" + 4 digits). `random` is injectable for tests. */
export function generateDisplayName(random: () => number = Math.random): string {
  const n = Math.floor(random() * 10000);
  return `ユーザー${String(n).padStart(4, '0')}`;
}

// ---------------------------------------------------------------------------
// Cursor paging: (created_at, id) keyset. created_at is kept as the exact string the DB returned
// (microsecond precision) so the next page boundary is exact; it is never round-tripped through Date.
// ---------------------------------------------------------------------------

export interface CommunityCursor {
  createdAt: string;
  id: string;
}

const CURSOR_TIMESTAMP = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:\d{2})$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function encodeCursor(cursor: CommunityCursor): string {
  return Buffer.from(JSON.stringify({ c: cursor.createdAt, i: cursor.id }), 'utf8').toString('base64url');
}

/** null when the cursor is malformed (the route turns that into 422). */
export function decodeCursor(value: string): CommunityCursor | null {
  try {
    const parsed: unknown = JSON.parse(Buffer.from(value, 'base64url').toString('utf8'));
    if (typeof parsed !== 'object' || parsed === null) return null;
    const { c, i } = parsed as { c?: unknown; i?: unknown };
    if (typeof c !== 'string' || typeof i !== 'string') return null;
    if (!CURSOR_TIMESTAMP.test(c) || !UUID.test(i)) return null;
    return { createdAt: c, id: i };
  } catch {
    return null;
  }
}

/** Keyset page from `limit + 1` fetched rows: the extra row only tells whether there is a next page. */
export function pageOf<T extends { created_at: string; id: string }>(
  rows: readonly T[],
  limit: number,
): { items: T[]; nextCursor: string | null } {
  const items = rows.slice(0, limit);
  const last = items[items.length - 1];
  const nextCursor = rows.length > limit && last ? encodeCursor({ createdAt: last.created_at, id: last.id }) : null;
  return { items, nextCursor };
}

// ---------------------------------------------------------------------------
// Comment cursors. A cursor belongs to its sort: oldest (no `sort` parameter = the original list, created_at asc),
// latest (created_at desc) or popular (like_count desc, then created_at desc). Mixing them is a 422.
// ---------------------------------------------------------------------------

export const COMMENT_SORTS = ['latest', 'popular'] as const;
export type CommentSort = (typeof COMMENT_SORTS)[number];
/** What the SQL function takes: `oldest` is the list without a `sort` parameter. */
export type CommentListOrder = CommentSort | 'oldest';

export interface CommentCursor extends CommunityCursor {
  /** popular only: the like_count of the last item of the previous page. */
  likes?: number;
}

export function encodeCommentCursor(order: CommentListOrder, cursor: CommentCursor): string {
  if (order === 'oldest') return encodeCursor(cursor);
  const payload: Record<string, unknown> = { c: cursor.createdAt, i: cursor.id, s: order };
  if (order === 'popular') payload.l = cursor.likes ?? 0;
  return Buffer.from(JSON.stringify(payload), 'utf8').toString('base64url');
}

/** null = malformed, or a cursor of another sort. */
export function decodeCommentCursor(value: string, order: CommentListOrder): CommentCursor | null {
  const base = decodeCursor(value);
  if (base === null) return null;
  const parsed = JSON.parse(Buffer.from(value, 'base64url').toString('utf8')) as { s?: unknown; l?: unknown };
  if (order === 'oldest') return parsed.s === undefined && parsed.l === undefined ? base : null;
  if (parsed.s !== order) return null;
  if (order === 'latest') return parsed.l === undefined ? base : null;
  if (typeof parsed.l !== 'number' || !Number.isInteger(parsed.l) || parsed.l < 0) return null;
  return { ...base, likes: parsed.l };
}

// ---------------------------------------------------------------------------
// Response shaping
// ---------------------------------------------------------------------------

export interface CommunityAuthorSummary {
  id: string;
  handle: string | null;
  display_name: string;
  /** community_authors.bio; absent / null = none. */
  bio?: string | null;
}

/** A posts row with its joins, as the repository returns it. */
export interface CommunityPostRow {
  id: string;
  author_id: string;
  kind: 'ANALYSIS' | 'PREDICTION';
  title: string;
  body: string;
  status: CommunityContentStatus;
  fx_pair_id: string | null;
  event_id: string | null;
  like_count: number;
  comment_count: number;
  save_count: number;
  created_at: string;
  edited_at: string | null;
  author: CommunityAuthorSummary | null;
  fx_pair: { id: string; symbol: string } | null;
  event: {
    id: string;
    release_datetime: string;
    indicator: { name: string; display_name: string | null } | null;
  } | null;
  prediction: { direction: 'UP' | 'DOWN'; window_minutes: 15 | 30 | 60 } | null;
}

/** Follow numbers of one author as the viewer sees them (follow_author_stats). */
export interface AuthorFollowStats {
  follower_count: number;
  following_count: number;
  followed_by_me: boolean;
}

export interface CommunityViewerPostFlags {
  likedPostIds: ReadonlySet<string>;
  savedPostIds: ReadonlySet<string>;
  /**
   * Keyed by community_authors.id. Absent (feature off, tombstone / erased author, or not loaded) = the author object
   * carries no follow fields at all (the app treats them as optional).
   */
  authorFollow?: ReadonlyMap<string, AuthorFollowStats> | undefined;
  /** Keyed by posts.id. Absent entry = no focus price band. */
  focusBands?: ReadonlyMap<string, FocusPriceBand> | undefined;
}

/** 注目価格帯: decimal strings (no exponent, no trailing zeros), low < high. */
export interface FocusPriceBand {
  low: string;
  high: string;
}

export interface CommunityFrameItem {
  id: string;
  state: Exclude<CommunityContentState, 'PUBLISHED' | 'HELD'>;
  created_at: string;
}

export function toIso(value: string): string {
  return formatIsoSeconds(new Date(value));
}

/** null = the viewer must get 404 (someone else's held post). Frames carry no body and no author. */
export function toCommunityPostItem(
  row: CommunityPostRow,
  viewerAuthorId: string | null,
  flags: CommunityViewerPostFlags,
) {
  const isOwn = viewerAuthorId !== null && row.author_id === viewerAuthorId;
  const state = contentStateFor(row.status, isOwn);
  if (state === null) return null;
  if (state !== 'PUBLISHED' && state !== 'HELD') {
    const frame: CommunityFrameItem = { id: row.id, state, created_at: toIso(row.created_at) };
    return frame;
  }
  return {
    id: row.id,
    state,
    kind: row.kind,
    title: row.title,
    body: row.body,
    author: row.author
      ? {
          id: row.author.id,
          handle: row.author.handle,
          display_name: row.author.display_name,
          bio: row.author.bio ?? null,
          ...(flags.authorFollow?.get(row.author.id) ?? {}),
        }
      : null,
    is_mine: isOwn,
    fx_pair: row.fx_pair ? { id: row.fx_pair.id, symbol: row.fx_pair.symbol } : null,
    event: row.event
      ? {
          id: row.event.id,
          name: row.event.indicator?.display_name ?? row.event.indicator?.name ?? null,
          release_date: toIso(row.event.release_datetime),
        }
      : null,
    prediction: row.prediction
      ? {
          direction: row.prediction.direction,
          window_minutes: row.prediction.window_minutes,
          status: 'UNVERIFIED' as const,
        }
      : null,
    like_count: row.like_count,
    comment_count: row.comment_count,
    save_count: row.save_count,
    focus_price_band: flags.focusBands?.get(row.id) ?? null,
    liked_by_me: flags.likedPostIds.has(row.id),
    saved_by_me: flags.savedPostIds.has(row.id),
    created_at: toIso(row.created_at),
    edited_at: row.edited_at === null ? null : toIso(row.edited_at),
    // Phase 1: never any chart / image / price attachment.
    attachments: [] as never[],
  };
}

// ---------------------------------------------------------------------------
// Comments (one level of replies; likes on comments behind COMMUNITY_COMMENT_LIKES_ENABLED)
// ---------------------------------------------------------------------------

/** A comments row with its author, as the repository returns it. */
export interface CommunityCommentRow {
  id: string;
  post_id: string;
  author_id: string;
  body: string;
  status: CommunityContentStatus;
  created_at: string;
  author: CommunityAuthorSummary | null;
}

/** What the route adds to a comment: the parent (replies), the reply count (top-level) and the like numbers (flag ON). */
export interface CommunityCommentExtras {
  /** The parent comment's id for a reply; null / absent for a top-level comment. */
  parentCommentId?: string | null;
  /** Top-level comments only; absent = the field is not sent (replies). */
  replyCount?: number | undefined;
  /** Absent (flag OFF) = like_count / liked_by_me are not sent. */
  like?: { like_count: number; liked_by_me: boolean } | undefined;
}

/** null = the viewer must not see it at all (someone else's held comment). Frames carry no body and no author. */
export function toCommunityCommentItem(
  row: CommunityCommentRow,
  viewerAuthorId: string | null,
  extras: CommunityCommentExtras = {},
) {
  const isOwn = viewerAuthorId !== null && row.author_id === viewerAuthorId;
  const state = contentStateFor(row.status, isOwn);
  if (state === null) return null;
  const parentCommentId = extras.parentCommentId ?? null;
  const replyCount = extras.replyCount === undefined ? {} : { reply_count: extras.replyCount };
  if (state !== 'PUBLISHED' && state !== 'HELD') {
    // A frame stays minimal: the parent only for a reply, the reply count only when there are replies to reach.
    const frame: CommunityFrameItem & { parent_comment_id?: string; reply_count?: number } = {
      id: row.id,
      state,
      created_at: toIso(row.created_at),
      ...(parentCommentId === null ? {} : { parent_comment_id: parentCommentId }),
      ...(extras.replyCount ? { reply_count: extras.replyCount } : {}),
    };
    return frame;
  }
  return {
    id: row.id,
    post_id: row.post_id,
    state,
    body: row.body,
    author: row.author
      ? {
          id: row.author.id,
          handle: row.author.handle,
          display_name: row.author.display_name,
          bio: row.author.bio ?? null,
        }
      : null,
    is_mine: isOwn,
    created_at: toIso(row.created_at),
    parent_comment_id: parentCommentId,
    ...replyCount,
    ...(extras.like === undefined ? {} : { like_count: extras.like.like_count, liked_by_me: extras.like.liked_by_me }),
  };
}

// ---------------------------------------------------------------------------
// Focus price band (注目価格帯)
// ---------------------------------------------------------------------------

export const FOCUS_BAND_MAX_DECIMALS = 5;
const DECIMAL_STRING = /^\d{1,9}(\.\d{1,5})?$/;

/** Strips trailing zeros ("150.500" -> "150.5", "150.0" -> "150"). The input must be a valid decimal string. */
export function normalizeDecimalString(value: string): string {
  if (!value.includes('.')) return value.replace(/^0+(?=\d)/, '');
  return value
    .replace(/0+$/, '')
    .replace(/\.$/, '')
    .replace(/^0+(?=\d)/, '');
}

/** Scaled integer (5 decimals) so two decimal strings compare exactly. */
function scaled(value: string): bigint {
  const [whole = '0', fraction = ''] = value.split('.');
  return BigInt(whole) * 100000n + BigInt(fraction.padEnd(FOCUS_BAND_MAX_DECIMALS, '0'));
}

/**
 * Sane price range per pair, on the symbol: a JPY-quoted pair (USDJPY, EURJPY ...) 1 .. 1000, anything else
 * 0.0001 .. 100000 (also covers metals / indices). Returns null when the band is acceptable, else the reason.
 */
export function focusBandProblem(
  band: { low: string; high: string },
  symbol: string | null,
): 'FOCUS_BAND_INVALID' | 'FOCUS_BAND_OUT_OF_RANGE' | null {
  if (!DECIMAL_STRING.test(band.low) || !DECIMAL_STRING.test(band.high)) return 'FOCUS_BAND_INVALID';
  const low = scaled(band.low);
  const high = scaled(band.high);
  if (low >= high) return 'FOCUS_BAND_INVALID';
  const jpy = symbol !== null && symbol.toUpperCase().endsWith('JPY');
  const min = jpy ? 100000n : 10n; // 1 / 0.0001
  const max = jpy ? 1000n * 100000n : 100000n * 100000n;
  if (low < min || high > max) return 'FOCUS_BAND_OUT_OF_RANGE';
  return null;
}

/** numeric(14,5) as PostgREST sends it (a JSON number or a string) -> the normalized decimal string. */
export function bandValueToString(value: number | string): string {
  const text = typeof value === 'number' ? value.toFixed(FOCUS_BAND_MAX_DECIMALS) : value;
  return normalizeDecimalString(text);
}

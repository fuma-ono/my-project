import type { SupabaseClient } from '@supabase/supabase-js';
import type { FilterVocabulary } from '../domain/communityFilter.js';
import { ApiError } from '../errors/ApiError.js';

/**
 * Reports, blocks, filter vocabulary and the operator actions (service_role only; every community table is closed
 * to anon / authenticated). State changes by operators run inside SQL functions (20261202000005_community_moderation.sql)
 * so that the status change, the comment counter, the reports' state and the moderation_actions row are one transaction.
 */

/** Unique violation (reports_reporter_target_key / blocks primary key). */
const UNIQUE_VIOLATION = '23505';
/** Raised by the moderation SQL functions: target not found / the status transition is not allowed. */
const NOT_FOUND = 'P0404';
const INVALID_TRANSITION = 'P0409';
/** Raised when the actor's role may not do this (a delegate calling an owner-only operation). */
const NOT_ALLOWED = 'P0403';

interface SqlError {
  code?: string;
  hint?: string | null;
}

function mapModerationError(error: SqlError): never {
  if (error.code === NOT_FOUND) throw ApiError.notFound();
  if (error.code === NOT_ALLOWED) {
    throw new ApiError('FORBIDDEN', 'This action is not allowed for this role.', {
      reason: error.hint ?? 'OWNER_ONLY',
    });
  }
  if (error.code === INVALID_TRANSITION) {
    throw new ApiError('CONFLICT', 'This action is not possible in the current state.', {
      reason: error.hint ?? 'INVALID_TRANSITION',
    });
  }
  throw error as Error;
}

// ---------------------------------------------------------------------------
// Filter vocabulary and recent texts
// ---------------------------------------------------------------------------

/** Active NG words and URL allow-list entries (community_filter_terms). */
export async function loadFilterVocabulary(supabase: SupabaseClient): Promise<FilterVocabulary> {
  const { data, error } = await supabase.from('community_filter_terms').select('kind, term').eq('is_active', true);
  if (error) throw error;
  const rows = (data ?? []) as { kind: string; term: string }[];
  return {
    ngWords: rows.filter((row) => row.kind === 'NG_WORD').map((row) => row.term),
    urlAllow: rows.filter((row) => row.kind === 'URL_ALLOW').map((row) => row.term),
  };
}

/** The author's own post / comment texts of the last 24 hours (for the same-text-again check). At most 20 each. */
export async function listRecentAuthorTexts(
  supabase: SupabaseClient,
  authorId: string,
  kind: 'post' | 'comment',
): Promise<string[]> {
  const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  if (kind === 'post') {
    const { data, error } = await supabase
      .from('posts')
      .select('title, body')
      .eq('author_id', authorId)
      .gte('created_at', since)
      .order('created_at', { ascending: false })
      .limit(20);
    if (error) throw error;
    return ((data ?? []) as { title: string; body: string }[]).map((row) => `${row.title}\n${row.body}`);
  }
  const { data, error } = await supabase
    .from('comments')
    .select('body')
    .eq('author_id', authorId)
    .gte('created_at', since)
    .order('created_at', { ascending: false })
    .limit(20);
  if (error) throw error;
  return ((data ?? []) as { body: string }[]).map((row) => row.body);
}

/** The filter held a new post / comment: record it in moderation_actions (action 'hold', actor 'filter'). */
export async function recordHoldAction(
  supabase: SupabaseClient,
  targetType: 'post' | 'comment',
  targetId: string,
  reason: string,
): Promise<void> {
  const { error } = await supabase.from('moderation_actions').insert({
    action: 'hold',
    target_type: targetType,
    target_id: targetId,
    reason: reason.slice(0, 300),
    actor: 'filter',
  });
  if (error) throw error;
}

// ---------------------------------------------------------------------------
// Reports
// ---------------------------------------------------------------------------

export type ReportTargetType = 'post' | 'comment' | 'user';

export interface NewReport {
  reporterId: string;
  targetType: ReportTargetType;
  targetId: string;
  reason: string;
  note: string | null;
}

/** Reports the user filed in the last 24 hours (for the daily report limit). */
export async function countRecentReports(supabase: SupabaseClient, reporterId: string): Promise<number> {
  const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  const { count, error } = await supabase
    .from('reports')
    .select('id', { count: 'exact', head: true })
    .eq('reporter_id', reporterId)
    .gte('created_at', since);
  if (error) throw error;
  return count ?? 0;
}

/** Inserts a report. The same reporter reporting the same target twice -> 409 CONFLICT (details.reason ALREADY_REPORTED). */
export async function insertReport(supabase: SupabaseClient, report: NewReport): Promise<string> {
  const { data, error } = await supabase
    .from('reports')
    .insert({
      reporter_id: report.reporterId,
      target_type: report.targetType,
      target_id: report.targetId,
      reason: report.reason,
      note: report.note,
    })
    .select('id')
    .single<{ id: string }>();
  if (error) {
    if (error.code === UNIQUE_VIOLATION) {
      throw new ApiError('CONFLICT', 'You have already reported this.', { reason: 'ALREADY_REPORTED' });
    }
    throw error;
  }
  return data.id;
}

/** Auto-restriction: >= threshold distinct reporters with open reports restrict a published post / comment. */
export async function autoRestrictIfThreshold(
  supabase: SupabaseClient,
  targetType: 'post' | 'comment',
  targetId: string,
  threshold: number,
): Promise<boolean> {
  const { data, error } = await supabase.rpc('community_auto_restrict_if_threshold', {
    p_target_type: targetType,
    p_target_id: targetId,
    p_threshold: threshold,
  });
  if (error) throw error;
  return data === true;
}

// ---------------------------------------------------------------------------
// Blocks (blocks.blocker_id / blocked_id are user ids = profiles.id)
// ---------------------------------------------------------------------------

export async function addBlock(supabase: SupabaseClient, blockerId: string, blockedId: string): Promise<void> {
  const { error } = await supabase
    .from('blocks')
    .upsert(
      { blocker_id: blockerId, blocked_id: blockedId },
      { onConflict: 'blocker_id,blocked_id', ignoreDuplicates: true },
    );
  if (error) throw error;
  // A block ends any follow between the two users, in both directions (unfollow_user is idempotent; see the follow migration).
  for (const [follower, followed] of [
    [blockerId, blockedId],
    [blockedId, blockerId],
  ] as const) {
    const { error: unfollowError } = await supabase.rpc('unfollow_user', {
      p_follower_id: follower,
      p_followed_id: followed,
    });
    if (unfollowError) throw unfollowError;
  }
}

export async function removeBlock(supabase: SupabaseClient, blockerId: string, blockedId: string): Promise<void> {
  const { error } = await supabase.from('blocks').delete().eq('blocker_id', blockerId).eq('blocked_id', blockedId);
  if (error) throw error;
}

export interface BlockedAuthor {
  id: string;
  display_name: string;
  blocked_at: string;
}

/** The users the viewer blocked, newest first (community_authors.id and display name only). */
export async function listBlockedAuthors(supabase: SupabaseClient, blockerId: string): Promise<BlockedAuthor[]> {
  const { data: blocks, error } = await supabase
    .from('blocks')
    .select('blocked_id, created_at')
    .eq('blocker_id', blockerId)
    .order('created_at', { ascending: false })
    .limit(200);
  if (error) throw error;
  const rows = (blocks ?? []) as { blocked_id: string; created_at: string }[];
  if (rows.length === 0) return [];
  const { data: authors, error: authorsError } = await supabase
    .from('community_authors')
    .select('id, user_id, display_name')
    .in(
      'user_id',
      rows.map((row) => row.blocked_id),
    );
  if (authorsError) throw authorsError;
  const byUser = new Map(
    ((authors ?? []) as { id: string; user_id: string; display_name: string }[]).map((a) => [a.user_id, a]),
  );
  const result: BlockedAuthor[] = [];
  for (const row of rows) {
    const author = byUser.get(row.blocked_id);
    if (author !== undefined)
      result.push({ id: author.id, display_name: author.display_name, blocked_at: row.created_at });
  }
  return result;
}

// ---------------------------------------------------------------------------
// Operator: lists and actions
// ---------------------------------------------------------------------------

/** Open reports with the target's text and the author's history (the community_open_reports view). */
export async function listOpenReports(
  supabase: SupabaseClient,
  limit: number,
  offset: number,
): Promise<Record<string, unknown>[]> {
  const { data, error } = await supabase
    .from('community_open_reports')
    .select('*')
    .order('reported_at', { ascending: true })
    .range(offset, offset + limit - 1);
  if (error) throw error;
  return (data ?? []) as Record<string, unknown>[];
}

/** Held posts and comments waiting for an operator (oldest first). */
export async function listHeldContent(
  supabase: SupabaseClient,
  limit: number,
): Promise<{ posts: Record<string, unknown>[]; comments: Record<string, unknown>[] }> {
  const posts = await supabase
    .from('posts')
    .select('id, author_id, title, body, created_at')
    .eq('status', 'held')
    .order('created_at', { ascending: true })
    .limit(limit);
  if (posts.error) throw posts.error;
  const comments = await supabase
    .from('comments')
    .select('id, post_id, author_id, body, created_at')
    .eq('status', 'held')
    .order('created_at', { ascending: true })
    .limit(limit);
  if (comments.error) throw comments.error;
  return {
    posts: posts.data ?? [],
    comments: comments.data ?? [],
  };
}

export type ContentAction = 'hide' | 'remove' | 'restore' | 'approve' | 'auto_restrict';

export interface ContentActionResult {
  previous_status: string;
  new_status: string;
  author_id: string;
}

/** One transaction: status change, comment counter, reports' state, moderation_actions row. */
export async function applyContentAction(
  supabase: SupabaseClient,
  input: {
    action: ContentAction;
    targetType: 'post' | 'comment';
    targetId: string;
    actor: string;
    reason: string;
    reportId: string | null;
    requestId?: string | undefined;
    /** true = owner. false (default) = delegate: owner-only operations are refused by the SQL function. */
    isOwner?: boolean | undefined;
  },
): Promise<ContentActionResult> {
  const { data, error } = await supabase.rpc('community_apply_content_action', {
    p_action: input.action,
    p_target_type: input.targetType,
    p_target_id: input.targetId,
    p_actor: input.actor,
    p_reason: input.reason,
    p_report_id: input.reportId,
    p_request_id: input.requestId ?? null,
    p_is_owner: input.isOwner ?? false,
  });
  if (error) mapModerationError(error);
  const row = (Array.isArray(data) ? data[0] : data) as ContentActionResult | undefined;
  if (row === undefined) throw ApiError.internal();
  return row;
}

export type UserAction = 'warn' | 'mute' | 'suspend' | 'ban' | 'restore';

export interface UserActionResult {
  previous_status: string;
  new_status: string;
  user_id: string;
}

export async function applyUserAction(
  supabase: SupabaseClient,
  input: {
    action: UserAction;
    authorId: string;
    actor: string;
    reason: string;
    reportId: string | null;
    requestId?: string | undefined;
    isOwner?: boolean | undefined;
    /** mute / suspend only. A delegate must give 1 to 7; the owner may omit it (no expiry). */
    durationDays?: number | undefined;
  },
): Promise<UserActionResult> {
  const { data, error } = await supabase.rpc('community_apply_user_action', {
    p_action: input.action,
    p_author_id: input.authorId,
    p_actor: input.actor,
    p_reason: input.reason,
    p_report_id: input.reportId,
    p_request_id: input.requestId ?? null,
    p_is_owner: input.isOwner ?? false,
    p_duration_days: input.durationDays ?? null,
  });
  if (error) mapModerationError(error);
  const row = (Array.isArray(data) ? data[0] : data) as UserActionResult | undefined;
  if (row === undefined) throw ApiError.internal();
  return row;
}

export async function dismissReport(
  supabase: SupabaseClient,
  reportId: string,
  actor: string,
  reason: string,
  requestId?: string,
): Promise<void> {
  const { error } = await supabase.rpc('community_dismiss_report', {
    p_report_id: reportId,
    p_actor: actor,
    p_reason: reason,
    p_request_id: requestId ?? null,
  });
  if (error) mapModerationError(error);
}

/** The author of a post / comment (for the notice and for self-report checks). Null when the target does not exist. */
export async function getContentAuthor(
  supabase: SupabaseClient,
  targetType: 'post' | 'comment',
  targetId: string,
): Promise<{ author_id: string; status: string } | null> {
  const { data, error } = await supabase
    .from(targetType === 'post' ? 'posts' : 'comments')
    .select('author_id, status')
    .eq('id', targetId)
    .maybeSingle<{ author_id: string; status: string }>();
  if (error) throw error;
  return data;
}

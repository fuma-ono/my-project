import type { SupabaseClient } from '@supabase/supabase-js';
import type { CommunityWriteOperation } from '../domain/communityRouteClasses.js';
import { ApiError } from '../errors/ApiError.js';
import {
  getAuthorByUserId,
  getLatestTermsVersion,
  type CommunityAuthorRow,
} from '../repositories/communityPostsRepository.js';

/**
 * Write guard for community writes that create new content (post.create / post.edit / comment.create).
 *
 * B2 owns two checks: terms consent (403 TERMS_NOT_ACCEPTED) and account status (403 ACCOUNT_RESTRICTED).
 * Everything else (the write-mode kill switch = B5, the beta allow-list = B10b) plugs in through
 * registerCommunityWriteHook(); at shipment the hook list is EMPTY, so B2 depends on neither.
 * The dependency is one-way: B2 -> B5 / B2 -> B10b (they import this module, never the reverse).
 *
 * A hook runs after the built-in checks and before any side effect, on EVERY request (a retried request is
 * evaluated again). It denies by throwing an ApiError (e.g. 503 SERVICE_UNAVAILABLE with details.reason =
 * "WRITES_PAUSED"); returning normally allows. Only routes classified STOPPED in
 * src/domain/communityRouteClasses.ts call requireCommunityWriter().
 */

export interface CommunityWriteContext {
  operation: CommunityWriteOperation;
  userId: string;
  author: CommunityAuthorRow;
  supabase: SupabaseClient;
  /** The HTTP request id, for log lines of a hook (optional: callers outside a request omit it). */
  requestId?: string | undefined;
}

export type CommunityWriteHook = (context: CommunityWriteContext) => void | Promise<void>;

const writeHooks: CommunityWriteHook[] = [];

// ---------------------------------------------------------------------------
// Content checks (the filter, B5). Same one-way shape as the write hooks: B2 defines the registry, B5 registers.
// A check sees the text of a write (post / comment / display name) BEFORE the side effect and either throws an
// ApiError (e.g. 422 FILTER_URL) or says "hold it for review". With no check registered (B2 alone) nothing is held.
// ---------------------------------------------------------------------------

export type CommunityContentOperation = CommunityWriteOperation | 'profile.display_name';

export interface CommunityContentContext {
  operation: CommunityContentOperation;
  userId: string;
  /** null only for profile.display_name by someone who has no author row yet. */
  author: CommunityAuthorRow | null;
  supabase: SupabaseClient;
  /** The user-written texts of this write (title + body, comment body, display name). */
  texts: string[];
  requestId?: string | undefined;
}

export interface CommunityContentTarget {
  type: 'post' | 'comment';
  id: string;
}

export interface CommunityContentVerdict {
  /** 'held' = the new post / comment is created held (202) and waits for an operator. */
  status: 'published' | 'held';
  /** Runs after the row exists (e.g. to record the hold and notify the author). Must not throw. */
  afterInsert?: (target: CommunityContentTarget) => Promise<void>;
}

export type CommunityContentCheck = (context: CommunityContentContext) => Promise<CommunityContentVerdict | void>;

const contentChecks: CommunityContentCheck[] = [];

/** Registers a content check; returns a function that removes it. */
export function registerCommunityContentCheck(check: CommunityContentCheck): () => void {
  contentChecks.push(check);
  return () => {
    const index = contentChecks.indexOf(check);
    if (index >= 0) contentChecks.splice(index, 1);
  };
}

/** Number of registered content checks (0 at shipment). */
export function communityContentCheckCount(): number {
  return contentChecks.length;
}

export interface CommunityContentDecision {
  status: 'published' | 'held';
  /** Call with the created row; runs every check's afterInsert (failures are the check's own business). */
  afterInsert: (target: CommunityContentTarget) => Promise<void>;
}

/** Runs every check. Any throw denies; any 'held' verdict holds. */
export async function checkCommunityContent(context: CommunityContentContext): Promise<CommunityContentDecision> {
  let status: 'published' | 'held' = 'published';
  const followUps: NonNullable<CommunityContentVerdict['afterInsert']>[] = [];
  for (const check of [...contentChecks]) {
    const verdict = await check(context);
    if (verdict === undefined) continue;
    if (verdict.status === 'held') status = 'held';
    if (verdict.afterInsert !== undefined) followUps.push(verdict.afterInsert);
  }
  return {
    status,
    afterInsert: async (target) => {
      for (const followUp of followUps) await followUp(target);
    },
  };
}

/** Registers a hook; returns a function that removes it (used by tests). Hooks run in registration order. */
export function registerCommunityWriteHook(hook: CommunityWriteHook): () => void {
  writeHooks.push(hook);
  return () => {
    const index = writeHooks.indexOf(hook);
    if (index >= 0) writeHooks.splice(index, 1);
  };
}

/** Number of registered hooks (0 at shipment). */
export function communityWriteHookCount(): number {
  return writeHooks.length;
}

/**
 * Loads the caller's community author and enforces terms consent and account status, then runs the hooks.
 * Returns the author row for the route to use. Throws ApiError on any denial.
 */
export async function requireCommunityWriter(
  supabase: SupabaseClient,
  userId: string,
  operation: CommunityWriteOperation,
  requestId?: string,
): Promise<CommunityAuthorRow> {
  const author = await getAuthorByUserId(supabase, userId);
  if (author === null || author.terms_version === null) {
    throw new ApiError('FORBIDDEN', 'You must accept the community terms before posting.', {
      reason: 'TERMS_NOT_ACCEPTED',
    });
  }
  if (author.status !== 'active') {
    throw new ApiError('FORBIDDEN', 'Your community account is restricted.', { reason: 'ACCOUNT_RESTRICTED' });
  }
  // A newer version of the terms requires re-consent (s1_30). No terms_versions rows = no version to require.
  const latest = await getLatestTermsVersion(supabase);
  if (latest !== null && author.terms_version < latest) {
    throw new ApiError('FORBIDDEN', 'You must accept the updated community terms before posting.', {
      reason: 'TERMS_NOT_ACCEPTED',
      required_version: latest,
    });
  }

  const context: CommunityWriteContext = { operation, userId, author, supabase, requestId };
  for (const hook of [...writeHooks]) {
    await hook(context);
  }
  return author;
}

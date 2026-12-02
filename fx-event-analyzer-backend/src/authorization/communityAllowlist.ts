import type { FastifyInstance } from 'fastify';
import { COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS, communityAllowlistMode } from '../config/communityAccess.js';
import {
  canPerformWrite,
  requiresMembershipLookup,
  type CommunityAccessMode,
  type CommunityWriteOperation,
} from '../domain/communityAccess.js';
import { ApiError } from '../errors/ApiError.js';
import { isBetaMember } from '../repositories/communityAllowlistRepository.js';
import { registerCommunityWriteHook, type CommunityWriteHook } from './community.js';

/**
 * Beta allow-list (option c) as a write-guard hook for B2's registerCommunityWriteHook().
 *
 * Scope: ONLY post.create / post.edit / comment.create (COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS). Reading, voting,
 * likes, saves, reports, blocks, withdrawal and admin never reach this hook (they do not call requireCommunityWriter).
 *
 * Deny: a user who is not in community_beta_members gets 403 FORBIDDEN with details.reason = "NOT_INVITED".
 * Fail-closed: if the allow-list lookup itself fails, the write is DENIED (500 INTERNAL_ERROR; never allowed),
 * for these three writes only. Nothing else depends on the lookup.
 * Fail-safe default: the flag COMMUNITY_BETA_ALLOWLIST_ENABLED is OFF unless it is exactly 'true'. When OFF the hook is
 * not registered at all (mode 'open': no hook, no DB read).
 *
 * ORDERING CONTRACT with the kill switch (B5), which registers its own hook through the same API:
 *  - the two hooks are independent: neither imports the other, neither reads the other's state, and each only denies
 *    (throws ApiError) or allows (returns). A write is allowed only if EVERY registered hook allows it, in either order;
 *  - the built-in checks (terms consent, account status) always run before any hook;
 *  - hooks run in registration order and the first denial wins. Owner/HQ rule: when both would deny, the response is
 *    503 WRITES_PAUSED, so the kill switch is registered FIRST and this allow-list SECOND. The one composition point is
 *    routes/api.ts (registerCommunityModerationRoutes, then registerCommunityAccessRoutes);
 *    tests/routes/communityWriteGuardOrder.test.ts pins it (and shows what the reverse order would report).
 */

export interface CommunityAllowlistHookOptions {
  mode: CommunityAccessMode | null;
  controlledOperations: ReadonlySet<CommunityWriteOperation>;
  /** Defaults to reading community_beta_members. A rejection is treated as a lookup failure (fail-closed). */
  isMember?: (supabase: Parameters<typeof isBetaMember>[0], userId: string) => Promise<boolean>;
}

export function createCommunityAllowlistHook(options: CommunityAllowlistHookOptions): CommunityWriteHook {
  const lookup = options.isMember ?? isBetaMember;
  return async (context) => {
    if (!requiresMembershipLookup(options.mode, options.controlledOperations)) return;
    if (!options.controlledOperations.has(context.operation)) return;
    let isMember: boolean;
    try {
      isMember = await lookup(context.supabase, context.userId);
    } catch (error) {
      // Fail-closed: an unreadable allow-list never lets a controlled write through.
      throw error instanceof ApiError ? error : ApiError.internal('Failed to read the community allow-list.');
    }
    if (!canPerformWrite(context.operation, { ...options, isMember })) {
      throw new ApiError('FORBIDDEN', 'Posting and commenting are currently limited to invited users.', {
        reason: 'NOT_INVITED',
      });
    }
  };
}

/**
 * Registers the allow-list hook for this app when COMMUNITY_BETA_ALLOWLIST_ENABLED is 'true' (mode invite_only), and
 * removes it when the app closes. Flag OFF: registers nothing.
 */
export function registerCommunityAllowlist(app: FastifyInstance): void {
  const mode = communityAllowlistMode(app.env.COMMUNITY_BETA_ALLOWLIST_ENABLED);
  if (mode !== 'invite_only') return;
  const hook = createCommunityAllowlistHook({
    mode,
    controlledOperations: COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS,
  });
  // The hook list is process-wide; only act for requests served by THIS app (several apps can coexist, e.g. in tests).
  const remove = registerCommunityWriteHook((context) =>
    context.supabase === app.supabase ? hook(context) : undefined,
  );
  app.addHook('onClose', () => {
    remove();
  });
}

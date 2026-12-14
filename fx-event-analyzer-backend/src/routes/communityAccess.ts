import type { FastifyInstance } from 'fastify';
import { registerCommunityAllowlist } from '../authorization/communityAllowlist.js';
import { communityFeaturesFrom } from '../config/communityFeatures.js';
import { COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS, communityAllowlistMode } from '../config/communityAccess.js';
import { evaluateCommunityAccess, requiresMembershipLookup } from '../domain/communityAccess.js';
import { writeAccessFor } from '../domain/communityWriteMode.js';
import { isBetaMember } from '../repositories/communityAllowlistRepository.js';
import { getAuthorByUserId } from '../repositories/communityPostsRepository.js';

/**
 * GET /community/me/access: { mode, can_post, can_comment, reason, write_mode, features } (features = config/communityFeatures.ts, additive) (design_v2_data.txt E.4 option c + B5).
 * It combines three independent gates, in the same order of precedence for `reason`:
 *   1 write mode (kill switch, B5): WRITES_PAUSED / WRITE_MODE_UNAVAILABLE (fail-closed when it cannot be read);
 *   2 account (B2): TERMS_NOT_ACCEPTED / ACCOUNT_RESTRICTED;
 *   3 beta allow-list (B10b): NOT_INVITED, only when the flag is ON (mode 'invite_only'); mode 'open' = always allowed.
 * Only writes are controlled (can_post = post.create, can_comment = comment.create). A failed allow-list read fails the
 * request (500); it never reports "allowed".
 *
 * Registers the allow-list into B2's write-guard hook (writes -> 403 NOT_INVITED). This module must be registered
 * AFTER registerCommunityModerationRoutes (B5's kill switch) so the kill switch runs first: see routes/api.ts.
 */
export function registerCommunityAccessRoutes(app: FastifyInstance): void {
  registerCommunityAllowlist(app);
  app.get('/community/me/access', async (request) => {
    const resolution = await app.communityWriteMode.resolve();
    const write = writeAccessFor(resolution);
    const author = await getAuthorByUserId(app.supabase, request.user!.id);
    const accountReason =
      author === null || author.terms_version === null
        ? 'TERMS_NOT_ACCEPTED'
        : author.status !== 'active'
          ? 'ACCOUNT_RESTRICTED'
          : null;

    const mode = communityAllowlistMode(app.env.COMMUNITY_BETA_ALLOWLIST_ENABLED);
    const controlled = COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS;
    const isMember = requiresMembershipLookup(mode, controlled)
      ? await isBetaMember(app.supabase, request.user!.id)
      : false;
    const allowlist = evaluateCommunityAccess({ mode, controlledOperations: controlled, isMember });

    return {
      mode,
      can_post: write.canPost && accountReason === null && allowlist.can_post,
      can_comment: write.canComment && accountReason === null && allowlist.can_comment,
      reason: write.reason ?? accountReason ?? allowlist.reason,
      write_mode: write.writeMode,
      features: communityFeaturesFrom(app.env),
    };
  });
}

import type { FastifyInstance } from 'fastify';
import { registerCommunityAllowlist } from '../authorization/communityAllowlist.js';
import { COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS, communityAllowlistMode } from '../config/communityAccess.js';
import { evaluateCommunityAccess, requiresMembershipLookup } from '../domain/communityAccess.js';
import { isBetaMember } from '../repositories/communityAllowlistRepository.js';

/**
 * GET /community/me/access: { mode, can_post, can_comment, reason } (design_v2_data.txt E.4 option c). mode is
 * 'open' (flag OFF, the default: always true, no DB read) or 'invite_only' (flag ON: the allow-list is read).
 * Only writes are controlled (post.create / post.edit / comment.create); can_post = post.create, can_comment =
 * comment.create. A failed allow-list read fails the request (500), never reports "allowed".
 *
 * Also registers the allow-list into B2's write-guard hook (writes -> 403 NOT_INVITED), see
 * authorization/communityAllowlist.ts. Admin routes (/admin/community/allowlist) are B10b-2, after B5's admin auth.
 */
export function registerCommunityAccessRoutes(app: FastifyInstance): void {
  registerCommunityAllowlist(app);
  app.get('/community/me/access', async (request) => {
    const mode = communityAllowlistMode(app.env.COMMUNITY_BETA_ALLOWLIST_ENABLED);
    const controlled = COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS;
    const isMember = requiresMembershipLookup(mode, controlled)
      ? await isBetaMember(app.supabase, request.user!.id)
      : false;
    return { mode, ...evaluateCommunityAccess({ mode, controlledOperations: controlled, isMember }) };
  });
}

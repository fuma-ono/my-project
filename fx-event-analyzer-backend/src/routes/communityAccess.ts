import type { FastifyInstance } from 'fastify';
import { COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS, COMMUNITY_ALLOWLIST_MODE } from '../config/communityAccess.js';
import { evaluateCommunityAccess, requiresMembershipLookup } from '../domain/communityAccess.js';
import { isBetaMember } from '../repositories/communityAllowlistRepository.js';

/**
 * GET /community/me/access — 入力欄の可否(can_post / can_comment)と理由。B10a の骨組み:
 * 制御する操作の集合が空なので、既定では常に can_post = can_comment = true・reason = null で、DB も読まない。
 * 集合・mode の設定、mode の応答、書き込み系の 403 NOT_INVITED への配線は B10b。
 */
export function registerCommunityAccessRoutes(app: FastifyInstance): void {
  app.get('/community/me/access', async (request) => {
    const mode = COMMUNITY_ALLOWLIST_MODE;
    const controlled = COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS;
    const isMember = requiresMembershipLookup(mode, controlled)
      ? await isBetaMember(app.supabase, request.user!.id)
      : false;
    return evaluateCommunityAccess({ mode, controlledOperations: controlled, isMember });
  });
}

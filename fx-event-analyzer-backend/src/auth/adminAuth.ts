import type { FastifyInstance } from 'fastify';
import {
  delegateActor,
  hashDelegateToken,
  hashesEqual,
  looksLikeDelegateToken,
  OWNER_ACTOR,
  pepperUsable,
  RATE_LIMITS,
  tokenIsActive,
  type AdminActor,
  type RateLimiter,
} from '../domain/communityAdminRoles.js';
import { ApiError } from '../errors/ApiError.js';
import { findAdminTokenByHash, touchAdminToken } from '../repositories/communityAdminTokensRepository.js';
import { ADMIN_KEY_HEADER, configuredAdminSecrets, matchesAdminSecret } from './adminKey.js';

/**
 * Authentication of /admin/community/* with two roles (B11).
 *
 *   X-Admin-Api-Key          -> OWNER    (ADMIN_API_KEY_OWNER, or _NEXT while rotating; B5)
 *   X-Community-Admin-Token  -> DELEGATE (a "cadm_..." token; only its HMAC-SHA256 hash is in the DB)
 *
 * Neither goes in Authorization (that belongs to the JWT hook of /api/v1). If the owner header is present it alone
 * decides (a wrong owner key is 401 even if a valid delegate token is also sent). Unknown / revoked / expired /
 * malformed tokens are all the same 401. A DB failure while checking a token is NOT "allowed": it surfaces as 500.
 * Rate limits (per token 60/min, owner 120/min) apply after authentication; over the limit is 429 RATE_LIMITED.
 */

export const DELEGATE_TOKEN_HEADER = 'x-community-admin-token';

declare module 'fastify' {
  interface FastifyRequest {
    adminActor?: AdminActor;
  }
}

function headerValue(value: string | string[] | undefined): string | undefined {
  return Array.isArray(value) ? value[0] : value;
}

export function registerAdminAuth(app: FastifyInstance, limiter: RateLimiter): void {
  app.addHook('onRequest', async (request) => {
    const ownerHeader = headerValue(request.headers[ADMIN_KEY_HEADER]);
    const tokenHeader = headerValue(request.headers[DELEGATE_TOKEN_HEADER]);
    let actor: AdminActor;

    if (ownerHeader !== undefined) {
      if (!matchesAdminSecret(ownerHeader, configuredAdminSecrets(app.env))) {
        throw ApiError.unauthorized('Admin authentication required.');
      }
      actor = OWNER_ACTOR;
    } else if (tokenHeader !== undefined) {
      const pepper = app.env.ADMIN_TOKEN_PEPPER;
      if (!pepperUsable(pepper) || !looksLikeDelegateToken(tokenHeader)) {
        throw ApiError.unauthorized('Admin authentication required.');
      }
      const hash = hashDelegateToken(tokenHeader, pepper);
      const row = await findAdminTokenByHash(app.supabase, hash);
      if (row === null || !hashesEqual(row.token_hash, hash) || !tokenIsActive(row, new Date())) {
        throw ApiError.unauthorized('Admin authentication required.');
      }
      actor = delegateActor(row.id, row.scopes);
      try {
        await touchAdminToken(app.supabase, row.id);
      } catch (error) {
        // last_used_at is informational; the audit log is the record. Never log the token.
        request.log.warn(
          { event: 'community_admin_token_touch_failed', err: error instanceof Error ? error.message : 'error' },
          'could not update last_used_at',
        );
      }
    } else {
      throw ApiError.unauthorized('Admin authentication required.');
    }

    const perMinute = actor.kind === 'OWNER' ? RATE_LIMITS.ownerPerMinute : RATE_LIMITS.delegatePerMinute;
    if (!limiter.hit(`${actor.kind}:${actor.ref}:minute`, perMinute.limit, perMinute.windowMs)) {
      throw new ApiError('RATE_LIMITED', 'Too many requests. Please try again later.', { reason: 'ADMIN_RATE_LIMIT' });
    }
    request.adminActor = actor;
  });
}

/** The authenticated actor of this request (set by registerAdminAuth; a route never runs without it). */
export function adminActorOf(request: { adminActor?: AdminActor }): AdminActor {
  if (request.adminActor === undefined) throw ApiError.unauthorized('Admin authentication required.');
  return request.adminActor;
}

import { createHash, timingSafeEqual } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { ApiError } from '../errors/ApiError.js';

/**
 * Operator authentication for /admin/community/* (BASIC /admin, B5): one owner secret in the environment.
 * ADMIN_API_KEY_OWNER (+ ADMIN_API_KEY_OWNER_NEXT during rotation, both accepted) is sent in the
 * X-Admin-Api-Key header, NOT in Authorization, so it never meets the JWT hook (this context is separate from /api/v1).
 * The low-privilege delegate token (X-Community-Admin-Token) is B11 and is not handled here.
 *
 * - Unset, empty or shorter than 32 characters -> that secret is ignored; with no usable secret the admin is disabled
 *   and EVERY request is 401.
 * - Comparison is constant time (SHA-256 digests compared with timingSafeEqual). Neither secret is ever logged.
 */

export const ADMIN_KEY_HEADER = 'x-admin-api-key';
export const ADMIN_KEY_MIN_LENGTH = 32;
export const ADMIN_ACTOR_OWNER = 'owner';

function digest(value: string): Buffer {
  return createHash('sha256').update(value, 'utf8').digest();
}

/** The usable secrets of the environment (length >= 32). */
export function configuredAdminSecrets(env: {
  ADMIN_API_KEY_OWNER?: string | undefined;
  ADMIN_API_KEY_OWNER_NEXT?: string | undefined;
}): string[] {
  return [env.ADMIN_API_KEY_OWNER, env.ADMIN_API_KEY_OWNER_NEXT].filter(
    (secret): secret is string => typeof secret === 'string' && secret.length >= ADMIN_KEY_MIN_LENGTH,
  );
}

/** true when `candidate` equals one of the secrets. Always compares against every secret (no early exit). */
export function matchesAdminSecret(candidate: unknown, secrets: readonly string[]): boolean {
  if (typeof candidate !== 'string' || candidate === '' || secrets.length === 0) return false;
  const candidateDigest = digest(candidate);
  let matched = false;
  for (const secret of secrets) {
    if (timingSafeEqual(candidateDigest, digest(secret))) matched = true;
  }
  return matched;
}

/** Installs the onRequest check for the owner key in the current Fastify context. */
export function registerAdminKeyAuth(app: FastifyInstance): void {
  app.addHook('onRequest', (request, _reply, done) => {
    const secrets = configuredAdminSecrets(app.env);
    const header = request.headers[ADMIN_KEY_HEADER];
    const candidate = Array.isArray(header) ? header[0] : header;
    if (!matchesAdminSecret(candidate, secrets)) {
      done(ApiError.unauthorized('Admin authentication required.'));
      return;
    }
    done();
  });
}

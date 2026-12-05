import type { FastifyInstance } from 'fastify';
import { z } from 'zod';
import { ADMIN_ACTOR_OWNER, registerAdminKeyAuth } from '../auth/adminKey.js';
import { addBetaMember, listBetaMembers, removeBetaMember } from '../repositories/communityAllowlistRepository.js';

/**
 * Operator API for the beta allow-list (B10b-2): /admin/community/allowlist. OWNER ONLY (owner decision 2026-12-03):
 * authentication is the owner secret in X-Admin-Api-Key (registerAdminKeyAuth, as in B5); no usable secret = every
 * request is 401. The B11 delegate token (X-Community-Admin-Token) is NOT accepted here, so a delegate gets 401 and
 * the 'allowlist:edit' scope is not wired to these routes. The audit actor is always 'owner'. There is no separate
 * rate limiter (owner only; the allow-list is small and edited by hand).
 *
 * - GET: the members (user_id, added_by, note, created_at). No e-mail: users are identified by user id only.
 * - POST { user_id, note? }: adds (idempotent). The SQL function verifies the auth user exists (404 otherwise), creates
 *   the profiles row when missing (the FK target), inserts and writes the audit row (moderation_actions, action
 *   allowlist_add, target_type beta_member) in ONE transaction.
 *   { email } is NOT supported (Apple "hide my email" users cannot be looked up; the user copies their id from Settings).
 * - DELETE /:user_id: removes (idempotent), audited the same way.
 * These routes only edit the allow-list; they never create posts or comments (class ADMIN, never stopped by write_mode).
 */
// z.guid() (not z.string().uuid()): the allow-list user_id is profiles.id, which need not carry the RFC version bits (W2 precedent).
const userIdSchema = z.guid();
const addBodySchema = z
  .object({
    user_id: userIdSchema,
    note: z.string().trim().max(200).optional(),
  })
  .strict();
const removeParamsSchema = z.object({ user_id: userIdSchema }).strict();

export function registerCommunityAllowlistAdminRoutes(app: FastifyInstance): void {
  registerAdminKeyAuth(app);

  app.get('/community/allowlist', async () => ({ items: await listBetaMembers(app.supabase) }));

  app.post('/community/allowlist', async (request) => {
    const body = addBodySchema.parse(request.body);
    const added = await addBetaMember(app.supabase, {
      user_id: body.user_id,
      added_by: ADMIN_ACTOR_OWNER,
      note: body.note === undefined || body.note === '' ? null : body.note,
      request_id: request.id,
    });
    return { user_id: body.user_id, added };
  });

  app.delete('/community/allowlist/:user_id', async (request) => {
    const params = removeParamsSchema.parse(request.params);
    const removed = await removeBetaMember(app.supabase, params.user_id, ADMIN_ACTOR_OWNER, request.id);
    return { user_id: params.user_id, removed };
  });
}

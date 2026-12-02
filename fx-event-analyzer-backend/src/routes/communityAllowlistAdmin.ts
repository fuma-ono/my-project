import type { FastifyInstance } from 'fastify';
import { z } from 'zod';
import { ADMIN_ACTOR_OWNER, registerAdminKeyAuth } from '../auth/adminKey.js';
import { addBetaMember, listBetaMembers, removeBetaMember } from '../repositories/communityAllowlistRepository.js';

/**
 * Operator API for the beta allow-list (B10b-2): /admin/community/allowlist. A sibling context of the B5 admin
 * routes with the SAME authentication (owner secret in X-Admin-Api-Key; no usable secret = every request is 401).
 *
 * - GET: the members (user_id, added_by, note, created_at). No e-mail: users are identified by user id only.
 * - POST { user_id, note? }: adds (idempotent). The SQL function verifies the auth user exists (404 otherwise), creates
 *   the profiles row when missing (the FK target), inserts and writes community_allowlist_audit in ONE transaction.
 *   { email } is NOT supported (Apple "hide my email" users cannot be looked up; the user copies their id from Settings).
 * - DELETE /:user_id: removes (idempotent), audited the same way.
 * These routes only edit the allow-list; they never create posts or comments (class ADMIN, never stopped by write_mode).
 */
const userIdSchema = z.string().uuid();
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
    });
    return { user_id: body.user_id, added };
  });

  app.delete('/community/allowlist/:user_id', async (request) => {
    const params = removeParamsSchema.parse(request.params);
    const removed = await removeBetaMember(app.supabase, params.user_id, ADMIN_ACTOR_OWNER);
    return { user_id: params.user_id, removed };
  });
}

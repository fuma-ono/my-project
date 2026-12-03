import type { FastifyInstance } from 'fastify';
import { z } from 'zod';
import { adminActorOf, registerAdminAuth } from '../auth/adminAuth.js';
import { createRateLimiter, hasScope, type AdminActor } from '../domain/communityAdminRoles.js';
import { ApiError } from '../errors/ApiError.js';
import { addBetaMember, listBetaMembers, removeBetaMember } from '../repositories/communityAllowlistRepository.js';

/**
 * Operator API for the beta allow-list (B10b-2): /admin/community/allowlist. A sibling context of the B5/B11 admin
 * routes with the SAME authentication (src/auth/adminAuth.ts): the owner (X-Admin-Api-Key) or the delegate token
 * (X-Community-Admin-Token) holding the 'allowlist:edit' scope (GET included: it lists user ids). No usable credential =
 * 401; an authenticated actor without the scope = 403 FORBIDDEN_FOR_ROLE. The actor ('owner' / 'delegate:<id>') is
 * what the audit row (moderation_actions) and community_beta_members.added_by record.
 *
 * - GET: the members (user_id, added_by, note, created_at). No e-mail: users are identified by user id only.
 * - POST { user_id, note? }: adds (idempotent). The SQL function verifies the auth user exists (404 otherwise), creates
 *   the profiles row when missing (the FK target), inserts and writes the audit row (moderation_actions, action
 *   allowlist_add, target_type beta_member) in ONE transaction.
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

/** 403 unless the actor may edit the allow-list (owner: always; delegate: only with the 'allowlist:edit' scope). */
function requireAllowlistScope(request: { adminActor?: AdminActor }): AdminActor {
  const actor = adminActorOf(request);
  if (!hasScope(actor, 'allowlist:edit')) {
    throw new ApiError('FORBIDDEN', 'This action is not allowed for your role.', {
      reason: 'FORBIDDEN_FOR_ROLE',
      required_scope: 'allowlist:edit',
    });
  }
  return actor;
}

export function registerCommunityAllowlistAdminRoutes(app: FastifyInstance): void {
  registerAdminAuth(app, createRateLimiter());

  app.get('/community/allowlist', async (request) => {
    requireAllowlistScope(request);
    return { items: await listBetaMembers(app.supabase) };
  });

  app.post('/community/allowlist', async (request) => {
    const actor = requireAllowlistScope(request);
    const body = addBodySchema.parse(request.body);
    const added = await addBetaMember(app.supabase, {
      user_id: body.user_id,
      added_by: actor.actor,
      note: body.note === undefined || body.note === '' ? null : body.note,
      request_id: request.id,
    });
    return { user_id: body.user_id, added };
  });

  app.delete('/community/allowlist/:user_id', async (request) => {
    const actor = requireAllowlistScope(request);
    const params = removeParamsSchema.parse(request.params);
    const removed = await removeBetaMember(app.supabase, params.user_id, actor.actor, request.id);
    return { user_id: params.user_id, removed };
  });
}

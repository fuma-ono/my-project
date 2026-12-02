import type { FastifyInstance, FastifyRequest } from 'fastify';
import { adminActorOf, registerAdminAuth } from '../auth/adminAuth.js';
import {
  createRateLimiter,
  DEFAULT_TOKEN_TTL_DAYS,
  DELEGATE_MAX_RESTRICT_DAYS,
  DELEGATE_SCOPES,
  generateDelegateToken,
  hashDelegateToken,
  hasScope,
  pepperUsable,
  RATE_LIMITS,
  REASON_REQUIRED_ACTIONS,
  scopeForAction,
  type AdminActor,
  type AdminScope,
} from '../domain/communityAdminRoles.js';
import { buildActionReason, noticeFor } from '../domain/communityModeration.js';
import { parseWriteMode } from '../domain/communityWriteMode.js';
import { ApiError } from '../errors/ApiError.js';
import {
  createAdminToken,
  listAdminTokens,
  listAuditLog,
  recordAdminAccess,
  revokeAdminToken,
} from '../repositories/communityAdminTokensRepository.js';
import {
  applyContentAction,
  applyUserAction,
  dismissReport,
  listHeldContent,
  listOpenReports,
  type ContentAction,
  type UserAction,
} from '../repositories/communityModerationRepository.js';
import { getAuthorById } from '../repositories/communityPostsRepository.js';
import { changeWriteMode } from '../repositories/communitySettingsRepository.js';
import {
  adminActionBodySchema,
  adminListQuerySchema,
  createTokenBodySchema,
  killSwitchBodySchema,
  tokenParamsSchema,
} from '../schemas/communityModeration.js';
import { notifyAuthor } from '../services/communityModerationNotices.js';

/**
 * Operator API: /admin/community/* (B5 basic admin + B11 roles). A context of its own, outside /api/v1's JWT hook.
 * Two roles (src/auth/adminAuth.ts): the OWNER (X-Admin-Api-Key) and one DELEGATE token (X-Community-Admin-Token).
 * Without a usable credential every request is 401; a delegate calling something it may not do is 403.
 *
 * What it can do: read open reports (with the target's text and the author's history) and held content; hide /
 * remove / restore / approve a post or comment; warn / mute / suspend / ban / reinstate a user; dismiss a report;
 * change the kill switch; owner only: create / list / revoke the delegate token; read the audit log (a delegate sees
 * its own entries). Every state change is one SQL transaction that also writes moderation_actions with the actor.
 *
 * What it must NOT do: create a user's post or comment, or delete anything physically. There is no such route
 * (tests/integration/community-moderation.test.ts checks the row counts of posts / comments after every route; DELETE
 * /tokens/:id only sets revoked_at). Approving a held post and restoring are changes of an EXISTING row's status and
 * work while writes are paused.
 */

const forbidden = (scope: AdminScope): ApiError =>
  new ApiError('FORBIDDEN', 'This action is not allowed for your role.', {
    reason: 'FORBIDDEN_FOR_ROLE',
    required_scope: scope,
  });

/** 403 unless the actor has the scope. */
function requireScope(actor: AdminActor, scope: AdminScope): void {
  if (!hasScope(actor, scope)) throw forbidden(scope);
}

export function registerCommunityAdminRoutes(app: FastifyInstance): void {
  const limiter = createRateLimiter();
  registerAdminAuth(app, limiter);

  /** A delegate reading personal data (report / held texts) leaves a row in admin_access_log. Failure = no data. */
  async function logDelegateRead(request: FastifyRequest, actor: AdminActor, route: string): Promise<void> {
    if (actor.kind !== 'DELEGATE') return;
    await recordAdminAccess(app.supabase, { tokenId: actor.ref, route, requestId: request.id });
  }

  app.get('/community/reports', async (request) => {
    const actor = adminActorOf(request);
    requireScope(actor, 'reports:read');
    const query = adminListQuerySchema.parse(request.query);
    await logDelegateRead(request, actor, 'GET /community/reports');
    return { items: await listOpenReports(app.supabase, query.limit, query.offset) };
  });

  app.get('/community/held', async (request) => {
    const actor = adminActorOf(request);
    requireScope(actor, 'reports:read');
    const query = adminListQuerySchema.parse(request.query);
    await logDelegateRead(request, actor, 'GET /community/held');
    return listHeldContent(app.supabase, query.limit);
  });

  app.post('/community/actions', async (request) => {
    const actor = adminActorOf(request);
    const body = adminActionBodySchema.parse(request.body);
    const invalid = (message: string, reason = 'INVALID_ACTION_TARGET') =>
      new ApiError('VALIDATION_ERROR', message, { reason });

    // 1 permission (403), 2 required fields (422), 3 rate limit for restrictions (429), 4 the action
    requireScope(actor, scopeForAction(body.action, body.target_type));
    if (REASON_REQUIRED_ACTIONS.includes(body.action) && body.reason_code === undefined) {
      throw invalid('reason_code is required for this action.', 'REASON_REQUIRED');
    }
    const isRestriction = body.action === 'mute' || body.action === 'suspend';
    if (body.duration_days !== undefined && !isRestriction) {
      throw invalid('duration_days applies to mute and suspend only.', 'DURATION_NOT_APPLICABLE');
    }
    if (actor.kind === 'DELEGATE' && isRestriction) {
      if (body.duration_days === undefined) {
        throw invalid('A restriction by a delegate needs duration_days (1 to 7).', 'DURATION_REQUIRED');
      }
      if (body.duration_days > DELEGATE_MAX_RESTRICT_DAYS) {
        throw invalid(
          `A restriction by a delegate is at most ${DELEGATE_MAX_RESTRICT_DAYS} days.`,
          'DURATION_TOO_LONG',
        );
      }
      const perHour = RATE_LIMITS.delegateRestrictPerHour;
      if (!limiter.hit(`DELEGATE:${actor.ref}:restrict`, perHour.limit, perHour.windowMs)) {
        throw new ApiError('RATE_LIMITED', 'Too many restrictions. Please try again later.', {
          reason: 'ADMIN_RESTRICT_RATE_LIMIT',
        });
      }
    }

    const reason = buildActionReason(body.reason_code, body.note);
    const reportId = body.report_id ?? null;
    const isOwner = actor.kind === 'OWNER';

    if (body.action === 'dismiss_report') {
      if (body.report_id === undefined) throw invalid('report_id is required.');
      await dismissReport(app.supabase, body.report_id, actor.actor, reason, request.id);
      return { action: body.action, report_id: body.report_id };
    }

    if (body.target_id === undefined || body.target_type === undefined)
      throw invalid('target_type and target_id are required.');
    const noticeReason =
      body.action === 'restore' || body.action === 'approve' ? undefined : (body.reason_code ?? 'other');

    // posts and comments
    if (body.target_type === 'post' || body.target_type === 'comment') {
      if (!['hide', 'remove', 'restore', 'approve'].includes(body.action)) throw invalid('This action is for users.');
      const result = await applyContentAction(app.supabase, {
        action: body.action as ContentAction,
        targetType: body.target_type,
        targetId: body.target_id,
        actor: actor.actor,
        reason,
        reportId,
        requestId: request.id,
        isOwner,
      });
      const author = await getAuthorById(app.supabase, result.author_id);
      const noticeSent =
        author === null || !author.user_id
          ? false
          : await notifyAuthor(
              app.supabase,
              request.log,
              author.user_id, // the AUTH user id (profiles.id), not community_authors.id
              noticeFor(body.action, body.target_type, noticeReason),
              body.target_id,
            );
      return {
        action: body.action,
        previous_status: result.previous_status,
        new_status: result.new_status,
        notice_sent: noticeSent,
      };
    }

    // users: body.target_id is the author's public id (community_authors.id)
    if (!['warn', 'mute', 'suspend', 'ban', 'restore'].includes(body.action))
      throw invalid('This action is for posts and comments.');
    const result = await applyUserAction(app.supabase, {
      action: body.action as UserAction,
      authorId: body.target_id,
      actor: actor.actor,
      reason,
      reportId,
      requestId: request.id,
      isOwner,
      durationDays: body.duration_days,
    });
    const noticeSent = await notifyAuthor(
      app.supabase,
      request.log,
      result.user_id, // the AUTH user id
      noticeFor(body.action, 'user', noticeReason),
      body.target_id,
    );
    return {
      action: body.action,
      previous_status: result.previous_status,
      new_status: result.new_status,
      notice_sent: noticeSent,
    };
  });

  // ----- kill switch ---------------------------------------------------------------------------------------------
  app.get('/community/kill-switch', async () => {
    const resolution = await app.communityWriteMode.resolve();
    if (resolution.kind === 'unavailable') return { state: 'unavailable', reason: resolution.reason, write_mode: null };
    return { state: 'ok', write_mode: resolution.mode, source: resolution.source };
  });

  app.post('/community/kill-switch', async (request) => {
    const actor = adminActorOf(request);
    const body = killSwitchBodySchema.parse(request.body);
    // pause = kill-switch:pause (owner and delegate); resume (open) = owner only
    requireScope(actor, body.write_mode === 'open' ? 'kill-switch:resume' : 'kill-switch:pause');
    let previous: string | null;
    try {
      previous = await changeWriteMode(app.supabase, body.write_mode, actor.actor, request.id);
    } catch (error) {
      if (error instanceof ApiError) throw error;
      request.log.error(
        { event: 'community_write_mode_change_failed', err: error instanceof Error ? error.message : 'error' },
        'could not change write_mode',
      );
      throw new ApiError(
        'INTERNAL_ERROR',
        'Could not change write_mode. As a last resort set COMMUNITY_WRITE_ENABLED=false on the server and restart it.',
        { reason: 'WRITE_MODE_CHANGE_FAILED' },
      );
    }
    app.communityWriteMode.invalidate();
    return { write_mode: body.write_mode, previous_write_mode: parseWriteMode(previous) };
  });

  // ----- delegate token (owner only) -----------------------------------------------------------------------------
  app.post('/community/tokens', async (request, reply) => {
    const actor = adminActorOf(request);
    requireScope(actor, 'tokens:manage');
    const body = createTokenBodySchema.parse(request.body);
    const pepper = app.env.ADMIN_TOKEN_PEPPER;
    if (!pepperUsable(pepper)) {
      throw new ApiError('SERVICE_UNAVAILABLE', 'Delegate tokens are not configured on this server.', {
        reason: 'ADMIN_TOKEN_PEPPER_MISSING',
      });
    }
    const token = generateDelegateToken();
    const expiresAt = new Date(Date.now() + (body.expires_in_days ?? DEFAULT_TOKEN_TTL_DAYS) * 24 * 60 * 60 * 1000);
    const created = await createAdminToken(app.supabase, {
      label: body.label,
      tokenHash: hashDelegateToken(token, pepper),
      scopes: DELEGATE_SCOPES,
      expiresAt,
      createdBy: actor.actor,
      requestId: request.id,
    });
    // The plain token is in this response ONCE. It is not stored and not logged; only its hash is in the DB.
    void reply.header('Cache-Control', 'no-store').code(201);
    return {
      id: created.id,
      label: body.label,
      scopes: [...DELEGATE_SCOPES],
      expires_at: created.expires_at,
      token,
    };
  });

  app.get('/community/tokens', async (request) => {
    requireScope(adminActorOf(request), 'tokens:manage');
    return { items: await listAdminTokens(app.supabase, 50) };
  });

  app.delete('/community/tokens/:id', async (request) => {
    const actor = adminActorOf(request);
    requireScope(actor, 'tokens:manage');
    const params = tokenParamsSchema.parse(request.params);
    await revokeAdminToken(app.supabase, params.id, actor.actor, request.id);
    return { id: params.id, revoked: true };
  });

  // ----- audit log (owner: all; delegate: its own entries) -------------------------------------------------------
  app.get('/community/audit-log', async (request) => {
    const actor = adminActorOf(request);
    const query = adminListQuerySchema.parse(request.query);
    const items = await listAuditLog(app.supabase, {
      actorRef: actor.kind === 'DELEGATE' ? actor.ref : undefined,
      limit: query.limit,
      offset: query.offset,
    });
    return { items };
  });
}

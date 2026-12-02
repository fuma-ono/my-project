import type { FastifyInstance } from 'fastify';
import { ADMIN_ACTOR_OWNER, registerAdminKeyAuth } from '../auth/adminKey.js';
import { buildActionReason, noticeFor } from '../domain/communityModeration.js';
import { parseWriteMode } from '../domain/communityWriteMode.js';
import { ApiError } from '../errors/ApiError.js';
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
import { adminActionBodySchema, adminListQuerySchema, killSwitchBodySchema } from '../schemas/communityModeration.js';
import { notifyAuthor } from '../services/communityModerationNotices.js';

/**
 * BASIC operator API: /admin/community/* (B5). A context of its own, outside /api/v1's JWT hook: the only credential
 * is the owner secret (ADMIN_API_KEY_OWNER, + _NEXT while rotating) in the X-Admin-Api-Key header; without a usable
 * secret in the environment the admin is disabled and every request is 401. The delegate token is B11.
 *
 * What it can do: read open reports (with the target's text and the author's history) and held content; hide /
 * remove / restore / approve a post or comment; warn / mute / suspend / ban / reinstate a user; dismiss a report;
 * change the kill switch. Every state change is one SQL transaction that also writes moderation_actions.
 *
 * What it must NOT do: create a user's post or comment, or delete anything physically. There is no such route
 * (tests/integration/community-moderation.test.ts checks the row counts of posts / comments after every route).
 * Approving a held post and restoring are changes of an EXISTING row's status and work while writes are paused.
 */
export function registerCommunityAdminRoutes(app: FastifyInstance): void {
  registerAdminKeyAuth(app);

  app.get('/community/reports', async (request) => {
    const query = adminListQuerySchema.parse(request.query);
    return { items: await listOpenReports(app.supabase, query.limit, query.offset) };
  });

  app.get('/community/held', async (request) => {
    const query = adminListQuerySchema.parse(request.query);
    return listHeldContent(app.supabase, query.limit);
  });

  app.post('/community/actions', async (request) => {
    const body = adminActionBodySchema.parse(request.body);
    const reason = buildActionReason(body.reason_code, body.note);
    const reportId = body.report_id ?? null;
    const invalid = (message: string) => new ApiError('VALIDATION_ERROR', message, { reason: 'INVALID_ACTION_TARGET' });

    if (body.action === 'dismiss_report') {
      if (body.report_id === undefined) throw invalid('report_id is required.');
      await dismissReport(app.supabase, body.report_id, ADMIN_ACTOR_OWNER, reason);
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
        actor: ADMIN_ACTOR_OWNER,
        reason,
        reportId,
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
      actor: ADMIN_ACTOR_OWNER,
      reason,
      reportId,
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
    const body = killSwitchBodySchema.parse(request.body);
    let previous: string | null;
    try {
      previous = await changeWriteMode(app.supabase, body.write_mode, ADMIN_ACTOR_OWNER);
    } catch (error) {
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
}

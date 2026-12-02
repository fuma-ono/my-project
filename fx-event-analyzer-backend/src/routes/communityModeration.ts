import type { FastifyInstance } from 'fastify';
import { registerCommunityContentCheck, registerCommunityWriteHook } from '../authorization/community.js';
import { AUTO_RESTRICT_THRESHOLD, REPORT_DAILY_LIMIT } from '../domain/communityModeration.js';
import { toIso } from '../domain/communityPosts.js';
import { assertOperationAllowed, writeAccessFor } from '../domain/communityWriteMode.js';
import { ApiError } from '../errors/ApiError.js';
import {
  addBlock,
  autoRestrictIfThreshold,
  countRecentReports,
  getContentAuthor,
  insertReport,
  listBlockedAuthors,
  removeBlock,
} from '../repositories/communityModerationRepository.js';
import { getAuthorById, getAuthorByUserId } from '../repositories/communityPostsRepository.js';
import { blockParamsSchema, createReportBodySchema } from '../schemas/communityModeration.js';
import { createCommunityContentCheck } from '../services/communityContentFilter.js';

/**
 * Reports, blocks and the access / write-mode view (B5). Registered inside /api/v1 (JWT required).
 *
 * - POST /community/reports, PUT/DELETE /community/blocks/:user_id never create posts or comments and are never
 *   stopped by write_mode (NOT_STOPPED in src/domain/communityRouteClasses.ts).
 * - This module also registers the kill switch into B2's write-guard hook (registerCommunityWriteHook). B2 imports
 *   nothing of this module; the hook is removed when the app closes.
 */
export function registerCommunityModerationRoutes(app: FastifyInstance): void {
  // ----- kill switch: B2's hook for post.create / post.edit / comment.create ---------------------------------------
  const unregisterWriteModeHook = registerCommunityWriteHook(async (context) => {
    // The hook list is process-wide; only act for requests served by THIS app (matters when several apps coexist, e.g. in tests).
    if (context.supabase !== app.supabase) return;
    const resolution = await app.communityWriteMode.resolve();
    if (resolution.kind === 'unavailable') {
      app.log.error(
        {
          event: 'community_write_mode_unavailable',
          request_id: context.requestId,
          operation: context.operation,
          cause: resolution.reason,
        },
        'write_mode could not be read; failing closed',
      );
    }
    assertOperationAllowed(resolution, context.operation);
  });

  // ----- filter: B2's content-check registry (422 reject / held) ----------------------------------------------------
  const contentCheck = createCommunityContentCheck(app.log);
  const unregisterContentCheck = registerCommunityContentCheck((context) =>
    context.supabase === app.supabase ? contentCheck(context) : Promise.resolve(undefined),
  );

  app.addHook('onClose', (_instance, done) => {
    unregisterWriteModeHook();
    unregisterContentCheck();
    done();
  });

  // ----- what the viewer may do right now (the screen replaces the input with a notice) ---------------------------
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
    return {
      can_post: write.canPost && accountReason === null,
      can_comment: write.canComment && accountReason === null,
      reason: write.reason ?? accountReason,
      write_mode: write.writeMode,
    };
  });

  // ----- reports -----------------------------------------------------------------------------------------------
  app.post('/community/reports', async (request, reply) => {
    const userId = request.user!.id;
    const body = createReportBodySchema.parse(request.body);

    if ((await countRecentReports(app.supabase, userId)) >= REPORT_DAILY_LIMIT) {
      throw new ApiError('RATE_LIMITED', 'Too many requests. Please try again later.', { reason: 'DAILY_LIMIT' });
    }

    // The target must exist and be visible (a published post / comment, or a user); others look like missing.
    let targetAuthorId: string;
    if (body.target_type === 'user') {
      targetAuthorId = body.target_id;
    } else {
      const content = await getContentAuthor(app.supabase, body.target_type, body.target_id);
      if (content === null || content.status !== 'published') throw ApiError.notFound('Target not found.');
      targetAuthorId = content.author_id;
    }
    const targetAuthor = await getAuthorById(app.supabase, targetAuthorId);
    if (targetAuthor === null) throw ApiError.notFound('Target not found.');
    if (targetAuthor.user_id === userId) {
      throw new ApiError('VALIDATION_ERROR', 'You cannot report your own content.', { reason: 'CANNOT_REPORT_OWN' });
    }

    const id = await insertReport(app.supabase, {
      reporterId: userId,
      targetType: body.target_type,
      targetId: body.target_id,
      reason: body.reason,
      note: body.note === undefined || body.note === '' ? null : body.note,
    });
    // Auto-restriction: >= 3 distinct reporters restrict a published post / comment (state "under review"). The reporter
    // is told nothing about it, and a failure here never fails the report (the next report evaluates again).
    if (body.target_type !== 'user') {
      try {
        await autoRestrictIfThreshold(app.supabase, body.target_type, body.target_id, AUTO_RESTRICT_THRESHOLD);
      } catch (error) {
        request.log.warn(
          { event: 'community_auto_restrict_failed', err: error instanceof Error ? error.message : 'error' },
          'auto-restriction check failed',
        );
      }
    }
    reply.status(201);
    return { id, status: 'open' };
  });

  // ----- blocks (the :user_id is the author's public id, community_authors.id) ------------------------------------
  async function resolveBlockTarget(viewerUserId: string, authorId: string): Promise<string> {
    const target = await getAuthorById(app.supabase, authorId);
    if (target === null || !target.user_id) throw ApiError.notFound('User not found.');
    if (target.user_id === viewerUserId) {
      throw new ApiError('VALIDATION_ERROR', 'You cannot block yourself.', { reason: 'CANNOT_BLOCK_SELF' });
    }
    return target.user_id;
  }

  app.put('/community/blocks/:user_id', async (request) => {
    const { user_id: authorId } = blockParamsSchema.parse(request.params);
    const blockedUserId = await resolveBlockTarget(request.user!.id, authorId);
    await addBlock(app.supabase, request.user!.id, blockedUserId);
    return { blocked: true };
  });

  app.delete('/community/blocks/:user_id', async (request) => {
    const { user_id: authorId } = blockParamsSchema.parse(request.params);
    const blockedUserId = await resolveBlockTarget(request.user!.id, authorId);
    await removeBlock(app.supabase, request.user!.id, blockedUserId);
    return { blocked: false };
  });

  app.get('/community/me/blocks', async (request) => {
    const items = await listBlockedAuthors(app.supabase, request.user!.id);
    return {
      items: items.map((item) => ({
        id: item.id,
        display_name: item.display_name,
        blocked_at: toIso(item.blocked_at),
      })),
    };
  });
}

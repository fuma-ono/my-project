import type { FastifyInstance } from 'fastify';
import { toNoticeItem } from '../domain/communityNotices.js';
import { formatIsoSeconds } from '../domain/notifications.js';
import { ApiError } from '../errors/ApiError.js';
import {
  countUnreadModerationNotices,
  listModerationNotices,
  markModerationNoticeRead,
} from '../repositories/communityNoticesRepository.js';
import { listNoticesQuerySchema, noticeParamsSchema } from '../schemas/communityNotices.js';

/**
 * 運営からのお知らせ (s1_26)。本人の分だけ。本文は返さず、定型文のキー (notice_key) を返す (文言は端末側)。
 * 他人の ID・存在しない ID は区別せず 404 NOT_FOUND。
 */
export function registerCommunityNoticeRoutes(app: FastifyInstance): void {
  app.get('/community/me/notices', async (request) => {
    const userId = request.user!.id;
    const query = listNoticesQuerySchema.parse(request.query);
    const [{ rows, hasMore }, unreadCount] = await Promise.all([
      listModerationNotices(app.supabase, userId, {
        limit: query.limit,
        offset: query.offset,
        unreadOnly: query.unread_only,
      }),
      countUnreadModerationNotices(app.supabase, userId),
    ]);
    return {
      items: rows.map(toNoticeItem),
      unread_count: unreadCount,
      has_more: hasMore,
      next_offset: hasMore ? query.offset + query.limit : null,
    };
  });

  app.put('/community/me/notices/:id/read', async (request) => {
    const userId = request.user!.id;
    const { id } = noticeParamsSchema.parse(request.params);
    const result = await markModerationNoticeRead(app.supabase, userId, id, new Date().toISOString());
    if (!result) {
      throw ApiError.notFound('Notice not found.');
    }
    return { id: result.id, read_at: formatIsoSeconds(new Date(result.read_at)) };
  });
}

import { z } from 'zod';

/** GET /community/me/notices: 新しい順。limit / offset のページング (1〜50、既定 20)。 */
export const listNoticesQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(50).default(20),
  offset: z.coerce.number().int().min(0).max(10_000).default(0),
  unread_only: z
    .enum(['true', 'false'])
    .default('false')
    .transform((value) => value === 'true'),
});

/** PUT /community/me/notices/:id/read。z.guid() は他のルートと同じ。 */
export const noticeParamsSchema = z.object({
  id: z.guid(),
});

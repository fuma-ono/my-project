import { z } from 'zod';
import { RANKING_PAGE_DEFAULT, RANKING_PAGE_MAX } from '../domain/communityRankings.js';

/** GET /community/rankings query. Unknown fields are rejected (422), like the other community routes. */
export const rankingsQuerySchema = z
  .object({
    type: z.enum(['popularity', 'streak', 'accuracy']).default('popularity'),
    limit: z.coerce.number().int().min(1).max(RANKING_PAGE_MAX).default(RANKING_PAGE_DEFAULT),
  })
  .strict();

/** Ids use z.guid() (DEV / seed ids lack the RFC version bits). */
export const authorIdParamsSchema = z.object({ id: z.guid() }).strict();

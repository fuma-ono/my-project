import { z } from 'zod';

/** GET /community/polls query. */
export const listPollsQuerySchema = z
  .object({
    status: z.enum(['open', 'closed']).default('open'),
  })
  .strict();

/**
 * POST /community/polls/:id/vote body. Unknown fields are rejected.
 * Ids use z.guid() (not z.string().uuid()): seed / DEV ids lack the RFC version bits and would be rejected.
 */
export const votePollBodySchema = z
  .object({
    option_id: z.guid(),
  })
  .strict();

export const pollIdSchema = z.guid();

export type VotePollBody = z.infer<typeof votePollBodySchema>;

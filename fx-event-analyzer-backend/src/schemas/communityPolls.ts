import { z } from 'zod';

/** GET /community/polls query. */
export const listPollsQuerySchema = z
  .object({
    status: z.enum(['open', 'closed']).default('open'),
  })
  .strict();

/** POST /community/polls/:id/vote body. Unknown fields are rejected. */
export const votePollBodySchema = z
  .object({
    option_id: z.string().uuid(),
  })
  .strict();

export const pollIdSchema = z.string().uuid();

export type VotePollBody = z.infer<typeof votePollBodySchema>;

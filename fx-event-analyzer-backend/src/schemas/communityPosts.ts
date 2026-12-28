import { z } from 'zod';
import {
  charLength,
  COMMUNITY_BODY_MAX_CHARS,
  COMMUNITY_COMMENT_MAX_CHARS,
  COMMUNITY_DISPLAY_NAME_MAX_CHARS,
  COMMUNITY_PAGE_DEFAULT_LIMIT,
  COMMUNITY_PAGE_MAX_LIMIT,
  COMMUNITY_TITLE_MAX_CHARS,
  decodeCursor,
  isReservedDisplayName,
} from '../domain/communityPosts.js';
import { decodeRecommendedCursor } from '../domain/communityFollows.js';
import { PREDICTION_DIRECTIONS } from '../domain/communityPredictions.js';

const uuid = z.guid();

/** Trimmed, non-empty, at most `max` code points (what the DB CHECK counts). */
export function communityText(max: number) {
  return z
    .string()
    .trim()
    .min(1)
    .refine((value) => charLength(value) <= max, { message: `must be at most ${max} characters` });
}

const title = communityText(COMMUNITY_TITLE_MAX_CHARS);
const body = communityText(COMMUNITY_BODY_MAX_CHARS);

/** Opaque cursor; a malformed one is a 422. */
export const cursorParam = z
  .string()
  .min(1)
  .refine((value) => decodeCursor(value) !== null, { message: 'invalid cursor' });

/** Integer query value from a string ("10"), within 1..max. */
export function limitParam(max: number = COMMUNITY_PAGE_MAX_LIMIT, fallback: number = COMMUNITY_PAGE_DEFAULT_LIMIT) {
  return z.coerce.number().int().min(1).max(max).default(fallback);
}

export const communityIdParamsSchema = z.object({ id: uuid }).strict();

/**
 * GET /community/posts. `feed` picks the list: latest (default, newest first), following (posts by followed users, newest
 * first) or recommended (engagement score, see src/domain/communityFollows.ts). The cursor is opaque and belongs to the
 * feed it came from; a malformed one is a 422. fx_pair_id / event_id / kind narrow every feed.
 */
export const listPostsQuerySchema = z
  .object({
    tab: z.literal('new').default('new'),
    feed: z.enum(['latest', 'following', 'recommended']).default('latest'),
    fx_pair_id: uuid.optional(),
    event_id: uuid.optional(),
    kind: z.enum(['analysis', 'prediction']).optional(),
    cursor: z.string().min(1).optional(),
    limit: limitParam(),
  })
  .strict()
  .superRefine((value, ctx) => {
    if (value.cursor === undefined) return;
    const valid = value.feed === 'recommended' ? decodeRecommendedCursor(value.cursor) : decodeCursor(value.cursor);
    if (valid === null) ctx.addIssue({ code: 'custom', path: ['cursor'], message: 'invalid cursor' });
  });

/** PUT / DELETE /community/follows/:author_id (community_authors.id). */
export const followParamsSchema = z.object({ author_id: uuid }).strict();

/** The prediction part of POST /community/posts (B4): direction + window only. The pair and the event are the post's own. */
export const predictionInputSchema = z
  .object({
    direction: z.enum(PREDICTION_DIRECTIONS),
    window_minutes: z.union([z.literal(15), z.literal(30), z.literal(60)]),
  })
  .strict();

/**
 * POST /community/posts. Without `prediction` it is an ANALYSIS post (fx_pair_id / event_id are optional tags).
 * With `prediction` (B4) it is a PREDICTION post: fx_pair_id and event_id are required, kind may be omitted or
 * 'PREDICTION'. Price / pips / result / status fields are not accepted (.strict). Deadline, EXACT and uniqueness
 * are checked by the route and the DB, not here.
 */
export const createPostBodySchema = z
  .object({
    kind: z.enum(['ANALYSIS', 'PREDICTION']).optional(),
    title,
    body,
    fx_pair_id: uuid.nullish(),
    event_id: uuid.nullish(),
    prediction: predictionInputSchema.optional(),
  })
  .strict()
  .superRefine((value, ctx) => {
    if (value.prediction === undefined) {
      if (value.kind === 'PREDICTION') {
        ctx.addIssue({ code: 'custom', path: ['prediction'], message: 'prediction is required for kind PREDICTION' });
      }
      return;
    }
    if (value.kind === 'ANALYSIS') {
      ctx.addIssue({ code: 'custom', path: ['kind'], message: 'kind ANALYSIS cannot carry a prediction' });
    }
    if (!value.fx_pair_id) {
      ctx.addIssue({ code: 'custom', path: ['fx_pair_id'], message: 'fx_pair_id is required with a prediction' });
    }
    if (!value.event_id) {
      ctx.addIssue({ code: 'custom', path: ['event_id'], message: 'event_id is required with a prediction' });
    }
  });

/** PATCH /community/posts/:id. Only the title / body can change; kind, pair, event and prediction fields are immutable. */
export const editPostBodySchema = z
  .object({
    title: title.optional(),
    body: body.optional(),
  })
  .strict()
  .refine((value) => value.title !== undefined || value.body !== undefined, {
    message: 'title or body is required',
  });

/** Cursor + limit only (GET comments, GET /community/me/saves). */
const pageQuerySchema = z
  .object({
    cursor: cursorParam.optional(),
    limit: limitParam(),
  })
  .strict();

/** GET /community/posts/:id/comments (oldest first). */
export const listCommentsQuerySchema = pageQuerySchema;

/** GET /community/me/saves (most recently saved first). */
export const listSavesQuerySchema = pageQuerySchema;

/** POST /community/posts/:id/comments. One level only: no parent_id (replies), no likes on comments in phase 1. */
export const createCommentBodySchema = z.object({ body: communityText(COMMUNITY_COMMENT_MAX_CHARS) }).strict();

/** POST /community/terms/accept. */
export const acceptTermsBodySchema = z.object({ version: z.number().int().min(1) }).strict();

/** PUT /community/me. Only the display name is editable in phase 1 (handle / bio are not exposed). */
export const putMeBodySchema = z
  .object({
    display_name: z
      .string()
      .trim()
      .min(1)
      .refine((value) => charLength(value) <= COMMUNITY_DISPLAY_NAME_MAX_CHARS, {
        message: `must be at most ${COMMUNITY_DISPLAY_NAME_MAX_CHARS} characters`,
      })
      .refine((value) => !isReservedDisplayName(value), { message: 'this display name is not available' }),
  })
  .strict();

export type CreatePostBody = z.infer<typeof createPostBodySchema>;
export type EditPostBody = z.infer<typeof editPostBodySchema>;
export type ListPostsQuery = z.infer<typeof listPostsQuerySchema>;

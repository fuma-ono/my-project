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

const uuid = z.string().uuid();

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

/** GET /community/posts. tab=popular is a phase 2 feature (no popularity ranking in phase 1). */
export const listPostsQuerySchema = z
  .object({
    tab: z.literal('new').default('new'),
    fx_pair_id: uuid.optional(),
    event_id: uuid.optional(),
    kind: z.enum(['analysis', 'prediction']).optional(),
    cursor: cursorParam.optional(),
    limit: limitParam(),
  })
  .strict();

/**
 * POST /community/posts. Phase 1 B2 creates ANALYSIS posts only; creating a prediction (the `prediction`
 * object, direction + exact event + window) is B4, which extends this schema. fx_pair_id / event_id are optional tags.
 */
export const createPostBodySchema = z
  .object({
    kind: z.literal('ANALYSIS').default('ANALYSIS'),
    title,
    body,
    fx_pair_id: uuid.nullish(),
    event_id: uuid.nullish(),
  })
  .strict();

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

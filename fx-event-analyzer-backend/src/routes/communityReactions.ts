import type { FastifyInstance } from 'fastify';
import { decodeCursor, pageOf, toCommunityPostItem } from '../domain/communityPosts.js';
import { ApiError } from '../errors/ApiError.js';
import {
  getAuthorByUserId,
  getPostById,
  getViewerPostFlags,
  listBlockedAuthorIds,
  listSavedPosts,
  setReaction,
  type ReactionKind,
} from '../repositories/communityPostsRepository.js';
import { communityIdParamsSchema, listSavesQuerySchema } from '../schemas/communityPosts.js';

/**
 * Likes, saves and the saved list (B2c). Registered from registerCommunityPostRoutes (same context, JWT required).
 * PUT / DELETE are idempotent and create no new content, so all four are classified NOT_STOPPED in
 * src/domain/communityRouteClasses.ts and never call the write-guard hooks. No popularity ranking.
 */
export function registerCommunityReactionRoutes(app: FastifyInstance): void {
  /** PUT: the post must be published and not by an author the user blocked; otherwise 404. */
  async function add(userId: string, postId: string, kind: ReactionKind) {
    const post = await getPostById(app.supabase, postId);
    if (post === null || post.status !== 'published') throw ApiError.notFound('Post not found.');
    if ((await listBlockedAuthorIds(app.supabase, userId)).includes(post.author_id)) {
      throw ApiError.notFound('Post not found.');
    }
    await setReaction(app.supabase, kind, postId, userId, true);
    return counts(userId, postId, kind, true);
  }

  /** DELETE: allowed whatever the post's state (an unlike / unsave must always be possible); 404 only if it is gone. */
  async function remove(userId: string, postId: string, kind: ReactionKind) {
    const post = await getPostById(app.supabase, postId);
    if (post === null) throw ApiError.notFound('Post not found.');
    await setReaction(app.supabase, kind, postId, userId, false);
    return counts(userId, postId, kind, false);
  }

  async function counts(userId: string, postId: string, kind: ReactionKind, on: boolean) {
    const row = await getPostById(app.supabase, postId);
    if (row === null) throw ApiError.notFound('Post not found.');
    return kind === 'like' ? { liked: on, like_count: row.like_count } : { saved: on, save_count: row.save_count };
  }

  app.put('/community/posts/:id/like', async (request) => {
    const { id } = communityIdParamsSchema.parse(request.params);
    return add(request.user!.id, id, 'like');
  });

  app.delete('/community/posts/:id/like', async (request) => {
    const { id } = communityIdParamsSchema.parse(request.params);
    return remove(request.user!.id, id, 'like');
  });

  app.put('/community/posts/:id/save', async (request) => {
    const { id } = communityIdParamsSchema.parse(request.params);
    return add(request.user!.id, id, 'save');
  });

  app.delete('/community/posts/:id/save', async (request) => {
    const { id } = communityIdParamsSchema.parse(request.params);
    return remove(request.user!.id, id, 'save');
  });

  /** Most recently saved first. Posts by blocked authors are skipped; moderated / deleted ones come back as frames. */
  app.get('/community/me/saves', async (request) => {
    const userId = request.user!.id;
    const query = listSavesQuerySchema.parse(request.query);
    const viewer = await getAuthorByUserId(app.supabase, userId);
    const blocked = await listBlockedAuthorIds(app.supabase, userId);
    const entries = await listSavedPosts(app.supabase, {
      userId,
      cursor: query.cursor === undefined ? undefined : (decodeCursor(query.cursor) ?? undefined),
      limit: query.limit,
    });
    const { items, nextCursor } = pageOf(entries, query.limit);
    const posts = items.flatMap((entry) =>
      entry.post !== null && !blocked.includes(entry.post.author_id) ? [entry.post] : [],
    );
    const flags = await getViewerPostFlags(
      app.supabase,
      userId,
      posts.map((post) => post.id),
    );
    return {
      items: posts.map((post) => toCommunityPostItem(post, viewer?.id ?? null, flags)).filter((item) => item !== null),
      next_cursor: nextCursor,
    };
  });
}

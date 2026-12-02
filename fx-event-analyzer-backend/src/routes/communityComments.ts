import type { FastifyInstance } from 'fastify';
import { checkCommunityContent, requireCommunityWriter } from '../authorization/community.js';
import { decodeCursor, pageOf, toCommunityCommentItem, type CommunityPostRow } from '../domain/communityPosts.js';
import { ApiError } from '../errors/ApiError.js';
import {
  deleteComment,
  getAuthorById,
  getAuthorByUserId,
  getCommentById,
  getPostById,
  hasBlocked,
  insertComment,
  listBlockedAuthorIds,
  listComments,
} from '../repositories/communityPostsRepository.js';
import {
  communityIdParamsSchema,
  createCommentBodySchema,
  listCommentsQuerySchema,
} from '../schemas/communityPosts.js';

/**
 * Comments on community posts (B2b). Registered from registerCommunityPostRoutes (same context, JWT required).
 * POST creates new content, so it is classified STOPPED (comment.create) and calls requireCommunityWriter() before
 * any side effect; deleting one's own comment is NOT_STOPPED. One level only: no replies, no likes on comments.
 */
export function registerCommunityCommentRoutes(app: FastifyInstance): void {
  /** The post as the viewer may see it: published, or the viewer's own held post; and not by a blocked author. */
  function isPostViewable(row: CommunityPostRow, viewerAuthorId: string | null, blockedAuthorIds: string[]): boolean {
    if (blockedAuthorIds.includes(row.author_id)) return false;
    if (row.status === 'published') return true;
    return row.status === 'held' && viewerAuthorId !== null && row.author_id === viewerAuthorId;
  }

  app.get('/community/posts/:id/comments', async (request) => {
    const userId = request.user!.id;
    const { id } = communityIdParamsSchema.parse(request.params);
    const query = listCommentsQuerySchema.parse(request.query);
    const viewer = await getAuthorByUserId(app.supabase, userId);
    const blocked = await listBlockedAuthorIds(app.supabase, userId);
    const post = await getPostById(app.supabase, id);
    if (post === null || !isPostViewable(post, viewer?.id ?? null, blocked)) {
      throw ApiError.notFound('Post not found.');
    }
    const rows = await listComments(app.supabase, {
      postId: id,
      viewerAuthorId: viewer?.id ?? null,
      excludeAuthorIds: blocked,
      cursor: query.cursor === undefined ? undefined : (decodeCursor(query.cursor) ?? undefined),
      limit: query.limit,
    });
    const { items, nextCursor } = pageOf(rows, query.limit);
    return {
      items: items.map((row) => toCommunityCommentItem(row, viewer?.id ?? null)).filter((item) => item !== null),
      next_cursor: nextCursor,
    };
  });

  app.post('/community/posts/:id/comments', async (request, reply) => {
    const userId = request.user!.id;
    // Guard first: a retried request is evaluated again, before any side effect.
    const author = await requireCommunityWriter(app.supabase, userId, 'comment.create', request.id);
    const { id } = communityIdParamsSchema.parse(request.params);
    const body = createCommentBodySchema.parse(request.body);
    const decision = await checkCommunityContent({
      operation: 'comment.create',
      userId,
      author,
      supabase: app.supabase,
      texts: [body.body],
      requestId: request.id,
    });

    const post = await getPostById(app.supabase, id);
    // Commenting is for published posts only. A post whose author blocked the commenter looks like a missing post
    // (the block is not revealed); so does a post by an author the commenter blocked.
    if (post === null || post.status !== 'published') throw ApiError.notFound('Post not found.');
    const blocked = await listBlockedAuthorIds(app.supabase, userId);
    if (blocked.includes(post.author_id)) throw ApiError.notFound('Post not found.');
    const postAuthor = await getAuthorById(app.supabase, post.author_id);
    if (postAuthor !== null && (await hasBlocked(app.supabase, postAuthor.user_id, userId))) {
      throw ApiError.notFound('Post not found.');
    }

    const commentId = await insertComment(app.supabase, id, author.id, body.body, decision.status);
    await decision.afterInsert({ type: 'comment', id: commentId });
    const row = await getCommentById(app.supabase, commentId);
    if (row === null) throw ApiError.internal();
    reply.status(row.status === 'held' ? 202 : 201);
    return toCommunityCommentItem(row, author.id);
  });

  app.delete('/community/comments/:id', async (request, reply) => {
    const { id } = communityIdParamsSchema.parse(request.params);
    const author = await getAuthorByUserId(app.supabase, request.user!.id);
    if (author === null) throw ApiError.notFound('Comment not found.');
    await deleteComment(app.supabase, id, author.id);
    return reply.status(204).send();
  });
}

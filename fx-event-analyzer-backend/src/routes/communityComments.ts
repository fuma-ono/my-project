import type { FastifyInstance } from 'fastify';
import { checkCommunityContent, requireCommunityWriter } from '../authorization/community.js';
import {
  decodeCommentCursor,
  encodeCommentCursor,
  toCommunityCommentItem,
  type CommentListOrder,
  type CommunityCommentRow,
  type CommunityPostRow,
} from '../domain/communityPosts.js';
import { ApiError } from '../errors/ApiError.js';
import {
  deleteComment,
  getAuthorById,
  getAuthorByUserId,
  getCommentById,
  getPostById,
  hasBlocked,
  getCommentLikeStats,
  getReplyCounts,
  insertComment,
  insertReply,
  listBlockedAuthorIds,
  listComments,
  setCommentLike,
  type ListedComment,
} from '../repositories/communityPostsRepository.js';
import {
  communityIdParamsSchema,
  createCommentBodySchema,
  listCommentsQuerySchema,
  listRepliesQuerySchema,
} from '../schemas/communityPosts.js';

/**
 * Comments on community posts (B2b). Registered from registerCommunityPostRoutes (same context, JWT required).
 * POST creates new content, so it is classified STOPPED (comment.create) and calls requireCommunityWriter() before
 * any side effect; deleting one's own comment is NOT_STOPPED. Replies are one level deep (parent_comment_id, a top-level comment
 * of the same post); the post's list returns top-level comments with reply_count and the replies come from
 * GET /community/comments/:id/replies. Likes on comments (PUT / DELETE /community/comments/:id/like, NOT_STOPPED like the post
 * reactions) are behind COMMUNITY_COMMENT_LIKES_ENABLED.
 */
export function registerCommunityCommentRoutes(app: FastifyInstance): void {
  /** The post as the viewer may see it: published, or the viewer's own held post; and not by a blocked author. */
  function isPostViewable(row: CommunityPostRow, viewerAuthorId: string | null, blockedAuthorIds: string[]): boolean {
    if (blockedAuthorIds.includes(row.author_id)) return false;
    if (row.status === 'published') return true;
    return row.status === 'held' && viewerAuthorId !== null && row.author_id === viewerAuthorId;
  }

  /**
   * Shapes a page: reply_count on top-level comments, like_count / liked_by_me (flag ON), parent_comment_id on replies.
   * Held comments of others never get here (the SQL filters them); frames come out as frames.
   */
  async function shapeComments(
    rows: readonly CommunityCommentRow[],
    userId: string,
    viewerAuthorId: string | null,
    excludeAuthorIds: readonly string[],
    parentId: string | null,
  ) {
    const ids = rows.map((row) => row.id);
    const likes = app.env.COMMUNITY_COMMENT_LIKES_ENABLED
      ? ((await getCommentLikeStats(app.supabase, ids, userId)) ?? new Map())
      : null;
    const replyCounts =
      parentId === null
        ? ((await getReplyCounts(app.supabase, ids, viewerAuthorId, excludeAuthorIds)) ?? new Map<string, number>())
        : null;
    return rows
      .map((row) =>
        toCommunityCommentItem(row, viewerAuthorId, {
          parentCommentId: parentId,
          replyCount: replyCounts === null ? undefined : (replyCounts.get(row.id) ?? 0),
          like: likes === null ? undefined : (likes.get(row.id) ?? { like_count: 0, liked_by_me: false }),
        }),
      )
      .filter((item) => item !== null);
  }

  /** Keyset page: the extra row only tells whether there is a next page; the cursor belongs to the order. */
  function pageOfComments(rows: readonly ListedComment[], limit: number, order: CommentListOrder) {
    const items = rows.slice(0, limit);
    const last = items[items.length - 1];
    const nextCursor =
      rows.length > limit && last
        ? encodeCommentCursor(order, { createdAt: last.created_at, id: last.id, likes: last.sort_like_count })
        : null;
    return { items, nextCursor };
  }

  app.get('/community/posts/:id/comments', async (request) => {
    const userId = request.user!.id;
    const { id } = communityIdParamsSchema.parse(request.params);
    const query = listCommentsQuerySchema.parse(request.query);
    if (query.sort === 'popular' && !app.env.COMMUNITY_COMMENT_LIKES_ENABLED) {
      throw new ApiError('VALIDATION_ERROR', 'Sorting by likes is not available right now.', {
        reason: 'SORT_DISABLED',
      });
    }
    const order: CommentListOrder = query.sort ?? 'oldest';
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
      parentId: null,
      order,
      cursor: query.cursor === undefined ? undefined : (decodeCommentCursor(query.cursor, order) ?? undefined),
      limit: query.limit,
    });
    const { items, nextCursor } = pageOfComments(rows, query.limit, order);
    return {
      items: await shapeComments(items, userId, viewer?.id ?? null, blocked, null),
      next_cursor: nextCursor,
    };
  });

  /** The comment as the viewer may see it: its post is viewable and its author is not blocked; otherwise 404. */
  async function viewableComment(commentId: string, userId: string) {
    const comment = await getCommentById(app.supabase, commentId);
    if (comment === null) throw ApiError.notFound('Comment not found.');
    const viewer = await getAuthorByUserId(app.supabase, userId);
    const blocked = await listBlockedAuthorIds(app.supabase, userId);
    const post = await getPostById(app.supabase, comment.post_id);
    if (
      post === null ||
      !isPostViewable(post, viewer?.id ?? null, blocked) ||
      blocked.includes(comment.author_id) ||
      (comment.status === 'held' && comment.author_id !== viewer?.id)
    ) {
      throw ApiError.notFound('Comment not found.');
    }
    return { comment, viewer, blocked };
  }

  /** The replies of one top-level comment, oldest first (the same keyset paging as the list; no `sort`). */
  app.get('/community/comments/:id/replies', async (request) => {
    const userId = request.user!.id;
    const { id } = communityIdParamsSchema.parse(request.params);
    const query = listRepliesQuerySchema.parse(request.query);
    const { comment, viewer, blocked } = await viewableComment(id, userId);
    const rows = await listComments(app.supabase, {
      postId: comment.post_id,
      viewerAuthorId: viewer?.id ?? null,
      excludeAuthorIds: blocked,
      parentId: id,
      order: 'oldest',
      cursor: query.cursor === undefined ? undefined : (decodeCommentCursor(query.cursor, 'oldest') ?? undefined),
      limit: query.limit,
    });
    const { items, nextCursor } = pageOfComments(rows, query.limit, 'oldest');
    return {
      items: await shapeComments(items, userId, viewer?.id ?? null, blocked, id),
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

    const parentId = body.parent_comment_id ?? null;
    if (parentId !== null) {
      // A reply to a comment of someone who blocked the replier (or whom the replier blocked) looks like a missing comment.
      const parent = await getCommentById(app.supabase, parentId);
      if (parent === null || blocked.includes(parent.author_id)) throw ApiError.notFound('Comment not found.');
      const parentAuthor = await getAuthorById(app.supabase, parent.author_id);
      if (parentAuthor?.user_id && (await hasBlocked(app.supabase, parentAuthor.user_id, userId))) {
        throw ApiError.notFound('Comment not found.');
      }
    }
    const commentId =
      parentId === null
        ? await insertComment(app.supabase, id, author.id, body.body, decision.status)
        : await insertReply(app.supabase, id, author.id, parentId, body.body, decision.status);
    await decision.afterInsert({ type: 'comment', id: commentId });
    const row = await getCommentById(app.supabase, commentId);
    if (row === null) throw ApiError.internal();
    reply.status(row.status === 'held' ? 202 : 201);
    return toCommunityCommentItem(row, author.id, {
      parentCommentId: parentId,
      replyCount: parentId === null ? 0 : undefined,
      like: app.env.COMMUNITY_COMMENT_LIKES_ENABLED ? { like_count: 0, liked_by_me: false } : undefined,
    });
  });

  // ----- likes on comments (idempotent, like the post likes) -----------------------------------------------

  function requireLikesEnabled(): void {
    if (!app.env.COMMUNITY_COMMENT_LIKES_ENABLED) {
      throw new ApiError('FORBIDDEN', 'Liking comments is not available right now.', {
        reason: 'COMMENT_LIKES_DISABLED',
      });
    }
  }

  async function likeState(commentId: string, userId: string, liked: boolean) {
    const stats = (await getCommentLikeStats(app.supabase, [commentId], userId))?.get(commentId);
    return { liked, like_count: stats?.like_count ?? 0 };
  }

  /** PUT: a published comment the viewer can see (post viewable, nobody blocked either way); otherwise 404. */
  app.put('/community/comments/:id/like', async (request) => {
    const userId = request.user!.id;
    const { id } = communityIdParamsSchema.parse(request.params);
    requireLikesEnabled();
    const { comment } = await viewableComment(id, userId);
    if (comment.status !== 'published') throw ApiError.notFound('Comment not found.');
    const commentAuthor = await getAuthorById(app.supabase, comment.author_id);
    if (commentAuthor?.user_id && (await hasBlocked(app.supabase, commentAuthor.user_id, userId))) {
      throw ApiError.notFound('Comment not found.');
    }
    await setCommentLike(app.supabase, id, userId, true);
    return likeState(id, userId, true);
  });

  /** DELETE: an unlike is always possible while the comment exists. */
  app.delete('/community/comments/:id/like', async (request) => {
    const userId = request.user!.id;
    const { id } = communityIdParamsSchema.parse(request.params);
    requireLikesEnabled();
    if ((await getCommentById(app.supabase, id)) === null) throw ApiError.notFound('Comment not found.');
    await setCommentLike(app.supabase, id, userId, false);
    return likeState(id, userId, false);
  });

  app.delete('/community/comments/:id', async (request, reply) => {
    const { id } = communityIdParamsSchema.parse(request.params);
    const author = await getAuthorByUserId(app.supabase, request.user!.id);
    if (author === null) throw ApiError.notFound('Comment not found.');
    await deleteComment(app.supabase, id, author.id);
    return reply.status(204).send();
  });
}

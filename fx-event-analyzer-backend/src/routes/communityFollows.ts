import type { FastifyInstance } from 'fastify';
import { generateDisplayName, toIso, type CommunityPostRow } from '../domain/communityPosts.js';
import { ApiError } from '../errors/ApiError.js';
import {
  countOwnFollows,
  followUser,
  getFollowerCount,
  listFollowedAuthors,
  unfollowUser,
} from '../repositories/communityFollowsRepository.js';
import {
  ensureAuthor,
  getAuthorById,
  getViewerPostFlags,
  hasBlocked,
} from '../repositories/communityPostsRepository.js';
import { followParamsSchema } from '../schemas/communityPosts.js';

/**
 * The viewer's like / save flags for the given posts plus (follow feature ON) the follow numbers of their authors.
 * Shared by the post list / detail and the saved list so every card carries the same author fields.
 */
export function viewerFlagsFor(app: FastifyInstance, userId: string, rows: readonly CommunityPostRow[]) {
  const postIds = rows.map((row) => row.id);
  if (!app.env.COMMUNITY_FOLLOW_ENABLED) return getViewerPostFlags(app.supabase, userId, postIds);
  return getViewerPostFlags(
    app.supabase,
    userId,
    postIds,
    rows.map((row) => row.author_id),
  );
}

/**
 * Follow / unfollow an author and the list of who the viewer follows. Registered from registerCommunityPostRoutes (JWT required).
 * The :author_id is the author's public id (community_authors.id), like the block routes.
 *
 * Both write routes are NOT_STOPPED (communityRouteClasses.ts): they create no post or comment. Follow is refused while
 * COMMUNITY_FOLLOW_ENABLED is off (403 FOLLOW_DISABLED); unfollow always works. Follow needs an active or muted author
 * (suspended / banned -> 403 ACCOUNT_RESTRICTED, same rule as poll votes), not terms consent. It is not part of the beta
 * allow-list's controlled set (posts and comments only). Blocked users (either direction), withdrawn users and yourself
 * cannot be followed.
 */
export function registerCommunityFollowRoutes(app: FastifyInstance): void {
  async function resolveTarget(authorId: string) {
    const target = await getAuthorById(app.supabase, authorId);
    if (target === null || !target.user_id) throw ApiError.notFound('User not found.');
    return target;
  }

  app.put('/community/follows/:author_id', async (request) => {
    const userId = request.user!.id;
    const { author_id: authorId } = followParamsSchema.parse(request.params);
    if (!app.env.COMMUNITY_FOLLOW_ENABLED) {
      throw new ApiError('FORBIDDEN', 'Following is not available right now.', { reason: 'FOLLOW_DISABLED' });
    }
    const viewer = await ensureAuthor(app.supabase, userId, generateDisplayName());
    if (viewer.status === 'suspended' || viewer.status === 'banned') {
      throw new ApiError('FORBIDDEN', 'Your community account is restricted.', { reason: 'ACCOUNT_RESTRICTED' });
    }
    const target = await resolveTarget(authorId);
    if (target.erased_at) throw ApiError.notFound('User not found.');
    if (target.user_id === userId) {
      throw new ApiError('VALIDATION_ERROR', 'You cannot follow yourself.', { reason: 'CANNOT_FOLLOW_SELF' });
    }
    // A block in either direction looks like a missing user (the blocked side is never told).
    if (
      (await hasBlocked(app.supabase, userId, target.user_id)) ||
      (await hasBlocked(app.supabase, target.user_id, userId))
    ) {
      throw ApiError.notFound('User not found.');
    }
    await followUser(app.supabase, userId, target.user_id);
    return { following: true, follower_count: await getFollowerCount(app.supabase, target.id, userId) };
  });

  app.delete('/community/follows/:author_id', async (request) => {
    const userId = request.user!.id;
    const { author_id: authorId } = followParamsSchema.parse(request.params);
    const target = await resolveTarget(authorId);
    await unfollowUser(app.supabase, userId, target.user_id);
    return { following: false, follower_count: await getFollowerCount(app.supabase, target.id, userId) };
  });

  /** Who the viewer follows (newest first, at most 100) and the viewer's own numbers. Blocked users are never listed. */
  app.get('/community/me/follows', async (request) => {
    const userId = request.user!.id;
    const [items, counts] = await Promise.all([
      listFollowedAuthors(app.supabase, userId),
      countOwnFollows(app.supabase, userId),
    ]);
    return {
      follower_count: counts.follower_count,
      following_count: counts.following_count,
      items: items.map((item) => ({
        id: item.id,
        display_name: item.display_name,
        followed_at: toIso(item.followed_at),
      })),
    };
  });
}

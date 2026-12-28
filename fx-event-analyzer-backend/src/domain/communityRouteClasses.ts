/**
 * Write-path classification registry for the community API (first_batch_task_cards.txt, "write-path guard
 * coverage"). Every non-GET route under /api/v1/community/* (and /admin/community/*) MUST be listed here, with a
 * class and a reason. tests/routes/communityWriteGuardCoverage.test.ts fails for an unclassified route (deny by
 * default) and for a registry entry that no longer exists.
 *
 *   STOPPED      - creates new content; must call requireCommunityWriter() (which runs the write-guard hooks that the
 *                  kill switch / allow-list register later). Only post.create, post.edit, comment.create.
 *   NOT_STOPPED  - never stopped by write_mode (reason is mandatory).
 *   ADMIN        - operator route; never stopped; requires operator authentication. Must not create user posts/comments.
 *
 * Key = "METHOD /path" without the /api/v1 prefix, with the Fastify parameter syntax (":id").
 * Whoever adds a write route (B3 polls, B5 reports/blocks/admin, B8 notices, phase 2 follows) adds it here in the same PR.
 */

export type CommunityRouteClass = 'STOPPED' | 'NOT_STOPPED' | 'ADMIN';

/** The only operations the write-mode kill switch may stop. */
export type CommunityWriteOperation = 'post.create' | 'post.edit' | 'comment.create';

export interface CommunityRouteClassEntry {
  class: CommunityRouteClass;
  /** STOPPED only: the guard operation name. */
  operation?: CommunityWriteOperation;
  reason: string;
}

export const COMMUNITY_ROUTE_CLASSES: Readonly<Record<string, CommunityRouteClassEntry>> = {
  'POST /community/posts': {
    class: 'STOPPED',
    operation: 'post.create',
    reason:
      'A new post, including one that carries a prediction (B4: same route, same guard). Stopped by paused_posts / paused_all.',
  },
  'PATCH /community/posts/:id': {
    class: 'STOPPED',
    operation: 'post.edit',
    reason: 'An edit creates new content. Stopped by paused_posts / paused_all.',
  },
  'POST /community/posts/:id/comments': {
    class: 'STOPPED',
    operation: 'comment.create',
    reason: 'A new comment. Stopped by paused_comments / paused_all.',
  },
  'DELETE /community/comments/:id': {
    class: 'NOT_STOPPED',
    reason: "Deleting one's own comment reduces harm; works while writes are paused.",
  },
  'DELETE /community/posts/:id': {
    class: 'NOT_STOPPED',
    reason: "Deleting one's own post reduces harm; works while writes are paused.",
  },
  'PUT /community/posts/:id/like': { class: 'NOT_STOPPED', reason: 'Idempotent; creates no new content.' },
  'DELETE /community/posts/:id/like': { class: 'NOT_STOPPED', reason: 'Idempotent; creates no new content.' },
  'PUT /community/posts/:id/save': { class: 'NOT_STOPPED', reason: 'Idempotent; creates no new content.' },
  'DELETE /community/posts/:id/save': { class: 'NOT_STOPPED', reason: 'Idempotent; creates no new content.' },
  'PUT /community/comments/:id/like': {
    class: 'NOT_STOPPED',
    reason:
      'Idempotent like on a comment; creates no new content (same class as the post likes). Switched off by COMMUNITY_COMMENT_LIKES_ENABLED (403).',
  },
  'DELETE /community/comments/:id/like': {
    class: 'NOT_STOPPED',
    reason:
      'Idempotent unlike; creates no new content. Switched off together with the like (COMMUNITY_COMMENT_LIKES_ENABLED, 403).',
  },
  'PUT /community/follows/:author_id': {
    class: 'NOT_STOPPED',
    reason:
      'Following an author creates no post or comment (idempotent, rate-limited in follow_user, switched off by COMMUNITY_FOLLOW_ENABLED). ' +
      'Not an allow-list controlled operation (posts and comments only); a suspended / banned author gets 403 ACCOUNT_RESTRICTED.',
  },
  'DELETE /community/follows/:author_id': {
    class: 'NOT_STOPPED',
    reason:
      'Unfollowing reduces nothing but a relation; creates no content and always works (also while paused / flag off).',
  },
  'PUT /community/me': {
    class: 'NOT_STOPPED',
    reason: 'Display name change; the owner must be able to fix an inappropriate name while paused.',
  },
  'POST /community/terms/accept': { class: 'NOT_STOPPED', reason: 'Records consent.' },
  'PUT /community/me/notices/:id/read': {
    class: 'NOT_STOPPED',
    reason: 'Idempotent read receipt; creates no new content.',
  },
  'POST /community/reports': {
    class: 'NOT_STOPPED',
    reason: 'Reporting is a required safety feature (1.2); it creates no post or comment and works while paused.',
  },
  'PUT /community/blocks/:user_id': {
    class: 'NOT_STOPPED',
    reason: 'Blocking is a required safety feature (1.2); it creates no post or comment and works while paused.',
  },
  'DELETE /community/blocks/:user_id': {
    class: 'NOT_STOPPED',
    reason: 'Unblocking; creates no content and works while paused.',
  },
  'POST /admin/community/actions': {
    class: 'ADMIN',
    reason:
      'Operator actions (hide / remove / restore / approve a held post, warn / restrict / reinstate a user, dismiss a report). ' +
      'Run while writes are paused. They change the status of an EXISTING row only (approving a held post publishes ' +
      'content that already exists); they never create a user post or comment. Requires the owner secret.',
  },
  'POST /admin/community/kill-switch': {
    class: 'ADMIN',
    reason:
      'Changes write_mode. The owner stops and resumes; a delegate token may only stop (resume = 403). Works while ' +
      'paused (it is how writes resume).',
  },
  'POST /admin/community/tokens': {
    class: 'ADMIN',
    reason:
      'B11: creates the one delegate token (owner secret only; a delegate gets 403). Creates no post or comment; ' +
      'the plain token is returned once, only its hash is stored.',
  },
  'DELETE /admin/community/tokens/:id': {
    class: 'ADMIN',
    reason:
      'B11: revokes the delegate token (owner secret only). Sets revoked_at; it deletes no row and no user content.',
  },
  'POST /community/polls/:id/vote': {
    class: 'NOT_STOPPED',
    reason:
      'An official-poll vote is not user-authored content (one vote per poll, no text). Tentative plan A: no terms consent, ' +
      'not behind requireCommunityWriter(); the author row is created by ensureAuthor and a non-active author gets 403 ACCOUNT_RESTRICTED.',
  },
  'POST /admin/community/allowlist': {
    class: 'ADMIN',
    reason:
      'Adds a user to the beta allow-list (B10b-2). Owner secret required; creates no post or comment and works while writes are paused.',
  },
  'DELETE /admin/community/allowlist/:user_id': {
    class: 'ADMIN',
    reason: 'Removes a user from the beta allow-list (B10b-2). Owner secret required; creates no post or comment.',
  },
};

export function routeKey(method: string, path: string): string {
  return `${method.toUpperCase()} ${path}`;
}

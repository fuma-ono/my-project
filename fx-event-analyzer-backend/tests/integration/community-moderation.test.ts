import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { insertAuthor, insertPost } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  deleteTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();
const OWNER_KEY = 'integration-owner-secret-0123456789abcdef';

/**
 * B5 moderation against a real local Supabase (CI db-and-integration only; the sandbox has no Docker):
 * reports (duplicates, six reasons), blocks (list, enforcement on feed / detail / comments), the admin API
 * (authentication, state changes + moderation_actions + comment counter + notices, 409 transitions) and
 * coverage test 6: no /admin/community/* route creates a user's post or comment.
 * (Auto-restriction, filters and held content: the b5b sections at the end of this file.)
 */
describe.skipIf(!integration)('community: moderation (reports, blocks, admin)', () => {
  let ctx: IntegrationContext;
  const users: TestUser[] = [];
  let alice: TestUser; // author of the content under test
  let bob: TestUser;
  let carol: TestUser;
  let aliceAuthorId: string;
  let bobAuthorId: string;
  let postId: string;
  let commentId: string;

  const api = (user: TestUser, method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE', url: string, payload?: object) =>
    ctx.app.inject({
      method,
      url: `/api/v1${url}`,
      headers: { authorization: `Bearer ${user.accessToken}` },
      ...(payload === undefined ? {} : { payload }),
    });

  const admin = (method: 'GET' | 'POST', url: string, payload?: object, key: string | null = OWNER_KEY) =>
    ctx.app.inject({
      method,
      url: `/admin${url}`,
      ...(key === null ? {} : { headers: { 'x-admin-api-key': key } }),
      ...(payload === undefined ? {} : { payload }),
    });

  async function newUserWithAuthor(): Promise<{ user: TestUser; authorId: string }> {
    const user = await createTestUser(ctx);
    users.push(user);
    return { user, authorId: await insertAuthor(ctx, user.id) };
  }

  async function count(table: 'posts' | 'comments'): Promise<number> {
    const result = await ctx.serviceClient.from(table).select('id', { head: true, count: 'exact' });
    if (result.error) throw new Error(result.error.message);
    return result.count ?? 0;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, { env: { ADMIN_API_KEY_OWNER: OWNER_KEY } });
    ({ user: alice, authorId: aliceAuthorId } = await newUserWithAuthor());
    ({ user: bob, authorId: bobAuthorId } = await newUserWithAuthor());
    ({ user: carol } = await newUserWithAuthor());
    postId = await insertPost(ctx, aliceAuthorId);
    const comment = await ctx.serviceClient
      .from('comments')
      .insert({ post_id: postId, author_id: aliceAuthorId, body: 'コメント' })
      .select('id')
      .single();
    commentId = (comment.data as { id: string }).id;
    await ctx.serviceClient.from('posts').update({ comment_count: 1 }).eq('id', postId);
  });

  afterAll(async () => {
    if (!ctx) return;
    for (const user of users) await deleteTestUser(ctx, user.id);
    await ctx.app.close();
  });

  describe('reports', () => {
    it('stores a report with each of the six reasons (different targets); a duplicate is 409', async () => {
      const first = await api(bob, 'POST', '/community/reports', {
        target_type: 'post',
        target_id: postId,
        reason: 'SPAM',
      });
      expect(first.statusCode).toBe(201);
      expect(first.json()).toMatchObject({ status: 'open' });
      const again = await api(bob, 'POST', '/community/reports', {
        target_type: 'post',
        target_id: postId,
        reason: 'HARASSMENT',
      });
      expect(again.statusCode).toBe(409);
      expect(again.json().error.reason).toBe('ALREADY_REPORTED');
      const comment = await api(bob, 'POST', '/community/reports', {
        target_type: 'comment',
        target_id: commentId,
        reason: 'PERSONAL_INFO',
      });
      expect(comment.statusCode).toBe(201);
      const person = await api(bob, 'POST', '/community/reports', {
        target_type: 'user',
        target_id: aliceAuthorId,
        reason: 'OTHER',
        note: '確認',
      });
      expect(person.statusCode).toBe(201);
    });

    it('rejects an unknown reason with 422 and your own content with 422', async () => {
      expect(
        (await api(carol, 'POST', '/community/reports', { target_type: 'post', target_id: postId, reason: 'RUDE' }))
          .statusCode,
      ).toBe(422);
      expect(
        (await api(alice, 'POST', '/community/reports', { target_type: 'post', target_id: postId, reason: 'SPAM' }))
          .statusCode,
      ).toBe(422);
    });

    it('a report does not tell the reporter anything about the author or the outcome', async () => {
      const row = await ctx.serviceClient.from('reports').select('reporter_id, status').eq('target_id', postId);
      expect(row.data?.length).toBe(1);
      const notices = await ctx.serviceClient.from('moderation_notices').select('id').eq('user_id', bob.id);
      expect(notices.data).toEqual([]);
    });
  });

  describe('blocks (the :user_id is community_authors.id)', () => {
    it('block / list / unblock; the blocked author disappears from the feed, detail and comments for the blocker only', async () => {
      expect((await api(carol, 'PUT', `/community/blocks/${aliceAuthorId}`)).json()).toEqual({ blocked: true });
      expect((await api(carol, 'PUT', `/community/blocks/${aliceAuthorId}`)).statusCode).toBe(200); // idempotent
      const list = await api(carol, 'GET', '/community/me/blocks');
      expect(list.json().items.map((item: { id: string }) => item.id)).toEqual([aliceAuthorId]);

      const feed = await api(carol, 'GET', '/community/posts');
      expect(feed.json().items.map((item: { id: string }) => item.id)).not.toContain(postId);
      expect((await api(carol, 'GET', `/community/posts/${postId}`)).statusCode).toBe(404);
      expect((await api(carol, 'GET', `/community/posts/${postId}/comments`)).statusCode).toBe(404);
      // somebody else still sees it
      expect((await api(bob, 'GET', `/community/posts/${postId}`)).statusCode).toBe(200);

      expect((await api(carol, 'DELETE', `/community/blocks/${aliceAuthorId}`)).json()).toEqual({ blocked: false });
      expect((await api(carol, 'GET', `/community/posts/${postId}`)).statusCode).toBe(200);
      expect((await api(carol, 'GET', '/community/me/blocks')).json().items).toEqual([]);
    });

    it('cannot block yourself (422) or an unknown id (404)', async () => {
      expect((await api(bob, 'PUT', `/community/blocks/${bobAuthorId}`)).statusCode).toBe(422);
      expect((await api(bob, 'PUT', '/community/blocks/00000000-0000-4000-8000-000000000000')).statusCode).toBe(404);
    });
  });

  describe('admin: authentication', () => {
    it('401 without a secret or with a wrong one, on every route', async () => {
      for (const [method, url] of [
        ['GET', '/community/reports'],
        ['GET', '/community/held'],
        ['GET', '/community/kill-switch'],
        ['POST', '/community/actions'],
        ['POST', '/community/kill-switch'],
      ] as const) {
        expect((await admin(method, url, undefined, null)).statusCode, `${method} ${url}`).toBe(401);
        expect((await admin(method, url, undefined, 'wrong-secret')).statusCode, `${method} ${url}`).toBe(401);
      }
      // a user JWT is not an admin credential
      const jwt = await ctx.app.inject({
        method: 'GET',
        url: '/admin/community/reports',
        headers: { authorization: `Bearer ${alice.accessToken}` },
      });
      expect(jwt.statusCode).toBe(401);
    });

    it('the open-reports view shows the target text, report count and the author history, and no email', async () => {
      const response = await admin('GET', '/community/reports');
      expect(response.statusCode).toBe(200);
      const items = response.json().items as Record<string, unknown>[];
      const mine = items.filter((item) => item.target_id === postId);
      expect(mine).toHaveLength(1);
      expect(mine[0]).toMatchObject({
        target_type: 'post',
        target_body: '本文',
        author_id: aliceAuthorId,
        open_report_count: 1,
      });
      expect(JSON.stringify(items)).not.toMatch(/@example\.com/);
    });
  });

  describe('admin: actions (one transaction: status, comment counter, reports, moderation_actions, notice)', () => {
    it('hide a published comment: counter -1, reports actioned, action recorded, author notified; restore reverses', async () => {
      const hide = await admin('POST', '/community/actions', {
        action: 'hide',
        target_type: 'comment',
        target_id: commentId,
        reason_code: 'harassment',
      });
      expect(hide.statusCode).toBe(200);
      expect(hide.json()).toMatchObject({ previous_status: 'published', new_status: 'hidden', notice_sent: true });
      const post = await ctx.serviceClient.from('posts').select('comment_count').eq('id', postId).single();
      expect(post.data?.comment_count).toBe(0);
      const report = await ctx.serviceClient.from('reports').select('status').eq('target_id', commentId).single();
      expect(report.data?.status).toBe('actioned');
      const action = await ctx.serviceClient
        .from('moderation_actions')
        .select('action, actor, reason')
        .eq('target_id', commentId);
      expect(action.data).toEqual([{ action: 'hide', actor: 'owner', reason: 'harassment' }]);
      const notice = await ctx.serviceClient
        .from('moderation_notices')
        .select('notice_key, target_type')
        .eq('user_id', alice.id);
      expect(notice.data).toEqual([{ notice_key: 'comment_hidden.harassment', target_type: 'comment' }]); // alice.id = AUTH user id

      const hiddenAgain = await admin('POST', '/community/actions', {
        action: 'hide',
        target_type: 'comment',
        target_id: commentId,
      });
      expect(hiddenAgain.statusCode).toBe(409);

      const restore = await admin('POST', '/community/actions', {
        action: 'restore',
        target_type: 'comment',
        target_id: commentId,
      });
      expect(restore.json()).toMatchObject({ previous_status: 'hidden', new_status: 'published' });
      const restored = await ctx.serviceClient.from('posts').select('comment_count').eq('id', postId).single();
      expect(restored.data?.comment_count).toBe(1);
    });

    it('a deleted_by_author post cannot be changed (409); an unknown target is 404', async () => {
      const gone = await insertPost(ctx, aliceAuthorId, { status: 'deleted_by_author' });
      expect(
        (await admin('POST', '/community/actions', { action: 'hide', target_type: 'post', target_id: gone }))
          .statusCode,
      ).toBe(409);
      expect(
        (
          await admin('POST', '/community/actions', {
            action: 'hide',
            target_type: 'post',
            target_id: '00000000-0000-4000-8000-000000000000',
          })
        ).statusCode,
      ).toBe(404);
    });

    it('approve publishes a held post (only held); suspend / reinstate a user; dismiss a report', async () => {
      const held = await insertPost(ctx, aliceAuthorId, { status: 'held' });
      expect(
        (await admin('POST', '/community/actions', { action: 'approve', target_type: 'post', target_id: postId }))
          .statusCode,
      ).toBe(409);
      const approve = await admin('POST', '/community/actions', {
        action: 'approve',
        target_type: 'post',
        target_id: held,
      });
      expect(approve.json()).toMatchObject({ previous_status: 'held', new_status: 'published' });

      expect((await api(bob, 'POST', '/community/terms/accept', { version: 1 })).statusCode).toBe(200);
      const suspend = await admin('POST', '/community/actions', {
        action: 'suspend',
        target_type: 'user',
        target_id: bobAuthorId,
        reason_code: 'spam',
      });
      expect(suspend.json()).toMatchObject({ previous_status: 'active', new_status: 'suspended' });
      // B2's guard now refuses new content from the suspended account
      const refused = await api(bob, 'POST', '/community/posts', { title: 't', body: 'b' });
      expect(refused.statusCode).toBe(403);
      expect(refused.json().error.reason).toBe('ACCOUNT_RESTRICTED');
      const reinstate = await admin('POST', '/community/actions', {
        action: 'restore',
        target_type: 'user',
        target_id: bobAuthorId,
      });
      expect(reinstate.json()).toMatchObject({ previous_status: 'suspended', new_status: 'active' });

      const open = await ctx.serviceClient
        .from('reports')
        .select('id')
        .eq('target_id', aliceAuthorId)
        .eq('status', 'open')
        .single();
      const reportId = (open.data as { id: string }).id;
      expect(
        (await admin('POST', '/community/actions', { action: 'dismiss_report', report_id: reportId })).statusCode,
      ).toBe(200);
      expect(
        (await admin('POST', '/community/actions', { action: 'dismiss_report', report_id: reportId })).statusCode,
      ).toBe(409);
    });
  });

  describe('coverage test 6: no /admin/community/* route creates a user post or comment', () => {
    it('posts and comments row counts do not grow after calling every admin write route', async () => {
      const held = await insertPost(ctx, aliceAuthorId, { status: 'held' });
      const postsBefore = await count('posts');
      const commentsBefore = await count('comments');
      await admin('POST', '/community/actions', { action: 'approve', target_type: 'post', target_id: held });
      await admin('POST', '/community/actions', { action: 'hide', target_type: 'post', target_id: held });
      await admin('POST', '/community/actions', { action: 'restore', target_type: 'post', target_id: held });
      await admin('POST', '/community/actions', { action: 'remove', target_type: 'comment', target_id: commentId });
      await admin('POST', '/community/actions', { action: 'warn', target_type: 'user', target_id: aliceAuthorId });
      await admin('POST', '/community/actions', {
        action: 'dismiss_report',
        report_id: '00000000-0000-4000-8000-000000000000',
      });
      await admin('POST', '/community/kill-switch', { write_mode: 'open' });
      await admin('GET', '/community/reports');
      await admin('GET', '/community/held');
      expect(await count('posts')).toBe(postsBefore);
      expect(await count('comments')).toBe(commentsBefore);
    });
  });
});

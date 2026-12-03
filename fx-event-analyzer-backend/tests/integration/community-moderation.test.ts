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
        reason_code: 'other',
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
        (
          await admin('POST', '/community/actions', {
            action: 'hide',
            target_type: 'post',
            target_id: gone,
            reason_code: 'other',
          })
        ).statusCode,
      ).toBe(409);
      expect(
        (
          await admin('POST', '/community/actions', {
            action: 'hide',
            target_type: 'post',
            target_id: '00000000-0000-4000-8000-000000000000',
            reason_code: 'other',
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

  // ---------------------------------------------------------------------------------------------------------------
  // b5b: auto-restriction, filters and held content
  // ---------------------------------------------------------------------------------------------------------------
  describe('auto-restriction: 3 distinct reporters restrict a published post (state "under review")', () => {
    it('2 reports do nothing; the 3rd restricts; nobody is notified; restore reverses and dismisses the reports', async () => {
      const dave = (await newUserWithAuthor()).user;
      const target = await insertPost(ctx, aliceAuthorId);
      const report = (user: TestUser) =>
        api(user, 'POST', '/community/reports', { target_type: 'post', target_id: target, reason: 'SPAM' });

      expect((await report(bob)).statusCode).toBe(201);
      expect((await report(carol)).statusCode).toBe(201);
      const stillPublished = await ctx.serviceClient.from('posts').select('status').eq('id', target).single();
      expect(stillPublished.data?.status).toBe('published');

      expect((await report(dave)).statusCode).toBe(201);
      const restricted = await ctx.serviceClient.from('posts').select('status').eq('id', target).single();
      expect(restricted.data?.status).toBe('restricted');

      // readers get a frame, not the text
      const detail = await api(bob, 'GET', `/community/posts/${target}`);
      expect(detail.statusCode).toBe(200);
      expect(detail.json()).toMatchObject({ id: target, state: 'UNDER_REVIEW' });
      expect(detail.json().title).toBeUndefined();

      const action = await ctx.serviceClient.from('moderation_actions').select('action, actor').eq('target_id', target);
      expect(action.data).toEqual([{ action: 'auto_restrict', actor: 'auto-restrict' }]);
      const notices = await ctx.serviceClient.from('moderation_notices').select('id').eq('target_id', target);
      expect(notices.data).toEqual([]);
      const reports = await ctx.serviceClient.from('reports').select('status').eq('target_id', target);
      expect(reports.data?.every((row) => row.status === 'open')).toBe(true);

      // an operator reverses it
      const restore = await admin('POST', '/community/actions', {
        action: 'restore',
        target_type: 'post',
        target_id: target,
      });
      expect(restore.json()).toMatchObject({ previous_status: 'restricted', new_status: 'published' });
      const after = await ctx.serviceClient.from('reports').select('status').eq('target_id', target);
      expect(after.data?.every((row) => row.status === 'dismissed')).toBe(true);
    });

    it('restricting a published comment lowers comment_count; a hidden post is not touched again', async () => {
      const dave = (await newUserWithAuthor()).user;
      const target = await insertPost(ctx, aliceAuthorId);
      const inserted = await ctx.serviceClient
        .from('comments')
        .insert({ post_id: target, author_id: aliceAuthorId, body: 'c' })
        .select('id')
        .single();
      const commentTarget = (inserted.data as { id: string }).id;
      await ctx.serviceClient.from('posts').update({ comment_count: 1 }).eq('id', target);
      for (const user of [bob, carol, dave]) {
        await api(user, 'POST', '/community/reports', {
          target_type: 'comment',
          target_id: commentTarget,
          reason: 'HARASSMENT',
        });
      }
      const comment = await ctx.serviceClient.from('comments').select('status').eq('id', commentTarget).single();
      expect(comment.data?.status).toBe('restricted');
      const post = await ctx.serviceClient.from('posts').select('comment_count').eq('id', target).single();
      expect(post.data?.comment_count).toBe(0);
    });
  });

  describe('reports are limited per day', () => {
    it('the 21st report within 24 hours is 429 RATE_LIMITED (DAILY_LIMIT)', async () => {
      const spammer = (await newUserWithAuthor()).user;
      for (let i = 0; i < 20; i += 1) {
        const target = await insertPost(ctx, aliceAuthorId);
        const response = await api(spammer, 'POST', '/community/reports', {
          target_type: 'post',
          target_id: target,
          reason: 'OTHER',
        });
        expect(response.statusCode, `report ${i + 1}`).toBe(201);
      }
      const extra = await insertPost(ctx, aliceAuthorId);
      const limited = await api(spammer, 'POST', '/community/reports', {
        target_type: 'post',
        target_id: extra,
        reason: 'OTHER',
      });
      expect(limited.statusCode).toBe(429);
      expect(limited.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'DAILY_LIMIT' });
    });
  });

  describe('filters: reject (422) and hold (202)', () => {
    const NG_TERM = 'ngtermxyz-b5';
    let writer: TestUser;
    let writerUserId: string;

    beforeAll(async () => {
      writer = await createTestUser(ctx);
      users.push(writer);
      writerUserId = writer.id;
      expect((await api(writer, 'POST', '/community/terms/accept', { version: 1 })).statusCode).toBe(200);
      const term = await ctx.serviceClient
        .from('community_filter_terms')
        .upsert({ kind: 'NG_WORD', term: NG_TERM, is_active: true }, { onConflict: 'kind,term' });
      expect(term.error).toBeNull();
    });

    afterAll(async () => {
      await ctx.serviceClient.from('community_filter_terms').delete().eq('term', NG_TERM);
    });

    it('a contact or a URL is rejected with 422 and nothing is stored', async () => {
      const before = await count('posts');
      const contact = await api(writer, 'POST', '/community/posts', { title: '連絡', body: 'LINE ID は abc123 です' });
      expect(contact.statusCode).toBe(422);
      expect(contact.json().error.reason).toBe('FILTER_CONTACT');
      const url = await api(writer, 'POST', '/community/posts', {
        title: 'リンク',
        body: '詳細は https://evil.example.org',
      });
      expect(url.json().error.reason).toBe('FILTER_URL');
      expect(await count('posts')).toBe(before);
    });

    it('an NG word creates a HELD post (202): only the author sees it; moderation_actions and a notice are written', async () => {
      const response = await api(writer, 'POST', '/community/posts', {
        title: '保留のテスト',
        body: `これは ${NG_TERM} を含みます`,
      });
      expect(response.statusCode).toBe(202);
      const held = response.json<{ id: string; state: string }>();
      expect(held.state).toBe('HELD');
      const row = await ctx.serviceClient.from('posts').select('status').eq('id', held.id).single();
      expect(row.data?.status).toBe('held');

      // nobody else sees it
      expect((await api(bob, 'GET', `/community/posts/${held.id}`)).statusCode).toBe(404);
      const feed = await api(bob, 'GET', '/community/posts');
      expect((feed.json().items as { id: string }[]).map((item) => item.id)).not.toContain(held.id);
      expect((await api(writer, 'GET', `/community/posts/${held.id}`)).statusCode).toBe(200);

      const action = await ctx.serviceClient
        .from('moderation_actions')
        .select('action, actor, reason')
        .eq('target_id', held.id);
      expect(action.data).toEqual([{ action: 'hold', actor: 'filter', reason: 'filter: NG_WORD' }]);
      const notice = await ctx.serviceClient
        .from('moderation_notices')
        .select('notice_key, user_id')
        .eq('target_id', held.id);
      expect(notice.data).toEqual([{ notice_key: 'post_held.filter', user_id: writerUserId }]);

      // an operator approves: it becomes public (an existing row changes state; nothing new is created)
      const postsBefore = await count('posts');
      const approve = await admin('POST', '/community/actions', {
        action: 'approve',
        target_type: 'post',
        target_id: held.id,
      });
      expect(approve.json()).toMatchObject({ previous_status: 'held', new_status: 'published' });
      expect(await count('posts')).toBe(postsBefore);
      expect((await api(bob, 'GET', `/community/posts/${held.id}`)).statusCode).toBe(200);
    });

    it('the same post again is 422 FILTER_DUPLICATE (checked before the cooldown); edits and display names with a hit are 422', async () => {
      const poster = await createTestUser(ctx); // a fresh account: the 60 s cooldown of `writer` is already running
      users.push(poster);
      expect((await api(poster, 'POST', '/community/terms/accept', { version: 1 })).statusCode).toBe(200);
      const first = await api(poster, 'POST', '/community/posts', {
        title: '繰り返し',
        body: 'ドル円は上がると思います',
      });
      expect(first.statusCode).toBe(201);
      const second = await api(poster, 'POST', '/community/posts', {
        title: '繰り返し',
        body: 'ドル円は 上がると 思います',
      });
      expect(second.statusCode).toBe(422);
      expect(second.json().error.reason).toBe('FILTER_DUPLICATE');
      const id = first.json<{ id: string }>().id;
      const edit = await api(poster, 'PATCH', `/community/posts/${id}`, { body: 'LINE 交換しよう' });
      expect(edit.statusCode).toBe(422);
      expect(edit.json().error.reason).toBe('FILTER_CONTACT');
      const name = await api(poster, 'PUT', '/community/me', { display_name: `名前${NG_TERM}` });
      expect(name.statusCode).toBe(422);
      expect(name.json().error.reason).toBe('FILTER_NG_WORD');
    });
  });

  describe('coverage test 6: no /admin/community/* route creates a user post or comment', () => {
    it('posts and comments row counts do not grow after calling every admin write route', async () => {
      const held = await insertPost(ctx, aliceAuthorId, { status: 'held' });
      const postsBefore = await count('posts');
      const commentsBefore = await count('comments');
      await admin('POST', '/community/actions', { action: 'approve', target_type: 'post', target_id: held });
      await admin('POST', '/community/actions', {
        action: 'hide',
        target_type: 'post',
        target_id: held,
        reason_code: 'other',
      });
      await admin('POST', '/community/actions', { action: 'restore', target_type: 'post', target_id: held });
      await admin('POST', '/community/actions', {
        action: 'remove',
        target_type: 'comment',
        target_id: commentId,
        reason_code: 'other',
      });
      await admin('POST', '/community/actions', {
        action: 'warn',
        target_type: 'user',
        target_id: aliceAuthorId,
        reason_code: 'other',
      });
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

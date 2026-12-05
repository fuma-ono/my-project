import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  communityApi,
  insertComment,
  insertConsentedAuthor,
  insertPost,
  recountComments,
  seedCommunityWorld,
  WORLD_TITLES,
  type CommunityWorld,
} from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  deleteTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';
import { createModerationNotice } from '../../src/repositories/communityNoticesRepository.js';

const integration = loadIntegrationEnv();
const OWNER_KEY = 'integration-owner-secret-0123456789abcdef';

/**
 * B6 permission matrix against a real local Supabase (CI db-and-integration only; the sandbox has no Docker, so this
 * file has been written but NOT RUN locally). The cast is the fixed fictional world of communityFixtures.ts:
 * A = owner of the posts under test, B / C = other users, guest = no JWT, D = a user without a community profile.
 *
 * Rows: guest / other user / owner  x  posts, comments, likes, saves, reports, blocks, notices.
 * Rule under test: someone else's resource is 404 (never 403, never a leak); a missing consent or a restricted account is 403.
 */
describe.skipIf(!integration)('community: permission matrix (guest / other user / owner)', () => {
  let ctx: IntegrationContext;
  let world: CommunityWorld;
  let guestUserD: TestUser;
  const extraUsers: TestUser[] = [];

  const A = () => world.users.A;
  const B = () => world.users.B;
  const C = () => world.users.C;
  const api = (
    user: TestUser | null,
    method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
    url: string,
    payload?: object,
  ) => communityApi(ctx, user, method, url, payload);

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, { env: { ADMIN_API_KEY_OWNER: OWNER_KEY } });
    world = await seedCommunityWorld(ctx);
    guestUserD = await createTestUser(ctx); // has a profile row but no community_authors row
    extraUsers.push(guestUserD);
  });

  afterAll(async () => {
    if (!ctx) return;
    for (const user of [...extraUsers, ...(world ? Object.values(world.users) : [])]) {
      await deleteTestUser(ctx, user.id);
    }
    await ctx.app.close();
  });

  describe('guest (no JWT): 401 everywhere', () => {
    it('every community route', async () => {
      const { posts, comments, authors } = world;
      const routes: ['GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE', string, object?][] = [
        ['GET', '/community/me'],
        ['GET', '/community/posts'],
        ['GET', `/community/posts/${posts.aPublished}`],
        ['GET', `/community/posts/${posts.aPublished}/comments`],
        ['GET', '/community/me/saves'],
        ['GET', '/community/me/notices'],
        ['GET', '/community/me/blocks'],
        ['POST', '/community/posts', { title: 't', body: 'b' }],
        ['PATCH', `/community/posts/${posts.aPublished}`, { body: 'x' }],
        ['DELETE', `/community/posts/${posts.aPublished}`],
        ['POST', `/community/posts/${posts.aPublished}/comments`, { body: 'c' }],
        ['DELETE', `/community/comments/${comments.bOnAPublished}`],
        ['PUT', `/community/posts/${posts.aPublished}/like`],
        ['PUT', `/community/posts/${posts.aPublished}/save`],
        ['POST', '/community/reports', { target_type: 'post', target_id: posts.aPublished, reason: 'SPAM' }],
        ['PUT', `/community/blocks/${authors.A}`],
        ['PUT', `/community/me/notices/${randomUUID()}/read`],
      ];
      for (const [method, url, payload] of routes) {
        expect((await api(null, method, url, payload)).statusCode, `${method} ${url}`).toBe(401);
      }
    });

    it('the operator routes do not accept a user JWT', async () => {
      const response = await ctx.app.inject({
        method: 'GET',
        url: '/admin/community/reports',
        headers: { authorization: `Bearer ${A().accessToken}` },
      });
      expect(response.statusCode).toBe(401);
    });
  });

  describe('posts', () => {
    it('a published post is readable by the owner and by others; is_mine differs', async () => {
      const owner = await api(A(), 'GET', `/community/posts/${world.posts.aPublished}`);
      const other = await api(B(), 'GET', `/community/posts/${world.posts.aPublished}`);
      expect(owner.statusCode).toBe(200);
      expect(other.statusCode).toBe(200);
      expect(owner.json()).toMatchObject({ title: WORLD_TITLES.aPublished, is_mine: true, state: 'PUBLISHED' });
      expect(other.json()).toMatchObject({ title: WORLD_TITLES.aPublished, is_mine: false, state: 'PUBLISHED' });
    });

    it('a held post: HELD for the owner, 404 for another user (detail, comments, like, save)', async () => {
      const id = world.posts.aHeld;
      expect((await api(A(), 'GET', `/community/posts/${id}`)).json()).toMatchObject({ state: 'HELD', is_mine: true });
      for (const [method, url] of [
        ['GET', `/community/posts/${id}`],
        ['GET', `/community/posts/${id}/comments`],
        ['PUT', `/community/posts/${id}/like`],
        ['PUT', `/community/posts/${id}/save`],
      ] as const) {
        expect((await api(B(), method, url)).statusCode, `${method} ${url}`).toBe(404);
      }
      expect((await api(B(), 'POST', `/community/posts/${id}/comments`, { body: 'x' })).statusCode).toBe(404);
    });

    it.each([
      ['aHidden', 'MODERATED'],
      ['aRestricted', 'UNDER_REVIEW'],
      ['aDeletedByAuthor', 'DELETED_BY_AUTHOR'],
    ] as const)('%s is a frame (id, state, created_at only) for the owner and for others', async (key, state) => {
      for (const viewer of [A(), B(), C()]) {
        const response = await api(viewer, 'GET', `/community/posts/${world.posts[key]}`);
        expect(response.statusCode).toBe(200);
        expect(Object.keys(response.json<object>()).sort()).toEqual(['created_at', 'id', 'state']);
        expect(response.json()).toMatchObject({ id: world.posts[key], state });
      }
    });

    it('another user cannot edit or delete: 404 (not 403), and the post is unchanged', async () => {
      const id = world.posts.aPublished;
      expect((await api(B(), 'PATCH', `/community/posts/${id}`, { body: '乗っ取り' })).statusCode).toBe(404);
      expect((await api(B(), 'DELETE', `/community/posts/${id}`)).statusCode).toBe(404);
      const row = await ctx.serviceClient.from('posts').select('title, body, status').eq('id', id).single();
      expect(row.data).toMatchObject({ title: WORLD_TITLES.aPublished, status: 'published' });
      expect(row.data?.body).not.toBe('乗っ取り');
      const revisions = await ctx.serviceClient
        .from('post_revisions')
        .select('id', { count: 'exact', head: true })
        .eq('post_id', id);
      expect(revisions.count).toBe(0);
    });

    it('the owner can edit (inside the window) and delete their own post', async () => {
      const fresh = await insertPost(ctx, world.authors.A, { title: '自分の投稿(架空)', body: '本文' });
      expect((await api(A(), 'PATCH', `/community/posts/${fresh}`, { body: '直した' })).statusCode).toBe(200);
      expect((await api(A(), 'DELETE', `/community/posts/${fresh}`)).statusCode).toBe(204);
      const row = await ctx.serviceClient.from('posts').select('status').eq('id', fresh).single();
      expect(row.data?.status).toBe('deleted_by_author');
    });

    it('a user without consent can read but not post (403 TERMS_NOT_ACCEPTED); deleting is 404', async () => {
      expect((await api(guestUserD, 'GET', '/community/posts')).statusCode).toBe(200);
      const post = await api(guestUserD, 'POST', '/community/posts', { title: 't', body: 'b' });
      expect(post.statusCode).toBe(403);
      expect(post.json().error.reason).toBe('TERMS_NOT_ACCEPTED');
      expect((await api(guestUserD, 'DELETE', `/community/posts/${world.posts.bPublished}`)).statusCode).toBe(404);
    });

    it('a suspended author cannot post or comment (403 ACCOUNT_RESTRICTED) but can still read and like', async () => {
      const user = await createTestUser(ctx);
      extraUsers.push(user);
      const authorId = await insertConsentedAuthor(ctx, user.id, 'テスト停止');
      await ctx.serviceClient.from('community_authors').update({ status: 'suspended' }).eq('id', authorId);
      const post = await api(user, 'POST', '/community/posts', { title: 't', body: 'b' });
      const comment = await api(user, 'POST', `/community/posts/${world.posts.aPublished}/comments`, { body: 'c' });
      expect([post.statusCode, comment.statusCode]).toEqual([403, 403]);
      expect(post.json().error.reason).toBe('ACCOUNT_RESTRICTED');
      expect((await api(user, 'GET', '/community/posts')).statusCode).toBe(200);
      // like は status を見ない(停止中でも可)。後続のテストが bPublished の likes を数えるので、専用の投稿に対して行う。
      const likeTarget = await insertPost(ctx, world.authors.B, { title: '停止中のいいね確認(架空)' });
      expect((await api(user, 'PUT', `/community/posts/${likeTarget}/like`)).statusCode).toBe(200);
    });
  });

  describe('comments', () => {
    it('another user cannot delete a comment: 404, the comment stays published', async () => {
      expect((await api(C(), 'DELETE', `/community/comments/${world.comments.bOnAPublished}`)).statusCode).toBe(404);
      const row = await ctx.serviceClient
        .from('comments')
        .select('status')
        .eq('id', world.comments.bOnAPublished)
        .single();
      expect(row.data?.status).toBe('published');
    });

    it('the owner deletes their own comment (204) and the counter drops once', async () => {
      const post = await insertPost(ctx, world.authors.A, { title: 'コメント削除(架空)' });
      const commentId = await insertComment(ctx, post, world.authors.B);
      await recountComments(ctx, post);
      expect((await api(B(), 'DELETE', `/community/comments/${commentId}`)).statusCode).toBe(204);
      expect((await api(B(), 'DELETE', `/community/comments/${commentId}`)).statusCode).toBe(204);
      const row = await ctx.serviceClient.from('posts').select('comment_count').eq('id', post).single();
      expect(row.data?.comment_count).toBe(0);
    });

    it('a hidden comment is a frame for everyone; a held comment is visible to its author only', async () => {
      const post = await insertPost(ctx, world.authors.A, { title: 'コメント可視性(架空)' });
      const hidden = await insertComment(ctx, post, world.authors.B, { status: 'hidden' });
      const held = await insertComment(ctx, post, world.authors.C, { status: 'held', body: 'C の保留(架空)' });
      const visible = async (viewer: TestUser) =>
        (await api(viewer, 'GET', `/community/posts/${post}/comments`)).json<{
          items: { id: string; state: string; body?: string }[];
        }>().items;
      for (const viewer of [A(), B(), C()]) {
        const frame = (await visible(viewer)).find((item) => item.id === hidden);
        expect(frame).toMatchObject({ state: 'MODERATED' });
        expect(frame?.body).toBeUndefined();
      }
      expect((await visible(C())).map((item) => item.id)).toContain(held);
      expect((await visible(A())).map((item) => item.id)).not.toContain(held);
      expect((await visible(B())).map((item) => item.id)).not.toContain(held);
    });

    it('comments on a hidden post are 404 for another user', async () => {
      expect((await api(B(), 'GET', `/community/posts/${world.posts.aHidden}/comments`)).statusCode).toBe(404);
      expect(
        (await api(B(), 'POST', `/community/posts/${world.posts.aHidden}/comments`, { body: 'x' })).statusCode,
      ).toBe(404);
    });
  });

  describe('likes and saves belong to the user who made them', () => {
    it('A likes and saves B post: A sees the flags, C does not, and the saved list is per user', async () => {
      const id = world.posts.bPublished;
      expect((await api(A(), 'PUT', `/community/posts/${id}/like`)).json()).toMatchObject({ liked: true });
      expect((await api(A(), 'PUT', `/community/posts/${id}/save`)).json()).toMatchObject({ saved: true });
      const mine = (await api(A(), 'GET', `/community/posts/${id}`)).json();
      const theirs = (await api(C(), 'GET', `/community/posts/${id}`)).json();
      expect(mine).toMatchObject({ liked_by_me: true, saved_by_me: true });
      expect(theirs).toMatchObject({ liked_by_me: false, saved_by_me: false });
      const aSaves = (await api(A(), 'GET', '/community/me/saves')).json<{ items: { id: string }[] }>().items;
      const cSaves = (await api(C(), 'GET', '/community/me/saves')).json<{ items: { id: string }[] }>().items;
      expect(aSaves.map((item) => item.id)).toContain(id);
      expect(cSaves.map((item) => item.id)).not.toContain(id);
    });

    it('an unlike by C does not remove A like (the counter drops only for the one who unliked)', async () => {
      const id = world.posts.bPublished;
      expect((await api(C(), 'PUT', `/community/posts/${id}/like`)).statusCode).toBe(200);
      expect((await api(C(), 'DELETE', `/community/posts/${id}/like`)).statusCode).toBe(200);
      const likes = await ctx.serviceClient.from('likes').select('user_id').eq('post_id', id);
      expect(likes.data?.map((row) => row.user_id as string)).toEqual([A().id]);
    });

    it('liking or saving a hidden / held / restricted / deleted post is 404', async () => {
      for (const key of ['aHidden', 'aHeld', 'aRestricted', 'aDeletedByAuthor'] as const) {
        expect((await api(C(), 'PUT', `/community/posts/${world.posts[key]}/like`)).statusCode, key).toBe(404);
        expect((await api(C(), 'PUT', `/community/posts/${world.posts[key]}/save`)).statusCode, key).toBe(404);
      }
    });
  });

  describe('reports', () => {
    it('B can report A post once (duplicate 409); A cannot report own content (422); hidden / held targets are 404', async () => {
      const post = await insertPost(ctx, world.authors.A, { title: '通報対象(架空)' });
      const first = await api(B(), 'POST', '/community/reports', {
        target_type: 'post',
        target_id: post,
        reason: 'SPAM',
      });
      expect(first.statusCode).toBeLessThan(300);
      expect(
        (await api(B(), 'POST', '/community/reports', { target_type: 'post', target_id: post, reason: 'SPAM' }))
          .statusCode,
      ).toBe(409);
      const own = await api(A(), 'POST', '/community/reports', {
        target_type: 'post',
        target_id: post,
        reason: 'SPAM',
      });
      expect(own.statusCode).toBe(422);
      for (const key of ['aHidden', 'aHeld'] as const) {
        const response = await api(C(), 'POST', '/community/reports', {
          target_type: 'post',
          target_id: world.posts[key],
          reason: 'SPAM',
        });
        expect(response.statusCode, key).toBe(404);
      }
    });

    it('the reporter never learns the outcome: the response is only the report id and open', async () => {
      const post = await insertPost(ctx, world.authors.A, { title: '通報の応答(架空)' });
      const response = await api(C(), 'POST', '/community/reports', {
        target_type: 'post',
        target_id: post,
        reason: 'OTHER',
      });
      expect(response.statusCode).toBe(201);
      expect(response.json()).toEqual({ id: expect.any(String), status: 'open' });
    });
  });

  describe('blocks', () => {
    it('A blocks B: A no longer sees B posts, B still sees A posts, C is unaffected; unblock restores', async () => {
      // 一覧の limit の上限は COMMUNITY_PAGE_MAX_LIMIT(20)。超えると 422 になる。
      const scoped = `/community/posts?event_id=${world.eventId}&limit=20`;
      const idsFor = async (viewer: TestUser) =>
        (await api(viewer, 'GET', scoped)).json<{ items: { id: string }[] }>().items.map((item) => item.id);
      expect(await idsFor(A())).toContain(world.posts.bPublished);
      try {
        expect((await api(A(), 'PUT', `/community/blocks/${world.authors.B}`)).json()).toEqual({ blocked: true });
        expect(await idsFor(A())).not.toContain(world.posts.bPublished);
        expect((await api(A(), 'GET', `/community/posts/${world.posts.bPublished}`)).statusCode).toBe(404);
        expect(await idsFor(B())).toContain(world.posts.aPublished); // one-directional for reading
        expect(await idsFor(C())).toContain(world.posts.bPublished);
        const mine = (await api(A(), 'GET', '/community/me/blocks')).json<{ items: { id: string }[] }>().items;
        const theirs = (await api(B(), 'GET', '/community/me/blocks')).json<{ items: { id: string }[] }>().items;
        expect(mine.map((item) => item.id)).toEqual([world.authors.B]);
        expect(theirs).toEqual([]);
        // B cannot comment on A post (the block is not revealed: 404).
        expect(
          (await api(B(), 'POST', `/community/posts/${world.posts.aPublished}/comments`, { body: 'x' })).statusCode,
        ).toBe(404);
      } finally {
        expect((await api(A(), 'DELETE', `/community/blocks/${world.authors.B}`)).json()).toEqual({ blocked: false });
      }
      expect(await idsFor(A())).toContain(world.posts.bPublished);
    });

    it('cannot block yourself (422) or an unknown author (404)', async () => {
      expect((await api(A(), 'PUT', `/community/blocks/${world.authors.A}`)).statusCode).toBe(422);
      expect((await api(A(), 'PUT', `/community/blocks/${randomUUID()}`)).statusCode).toBe(404);
    });
  });

  describe('notices', () => {
    it('each user sees only their own notices; another users notice id is 404 and stays unread', async () => {
      const aNotice = await createModerationNotice(ctx.serviceClient, {
        userId: A().id,
        noticeKey: 'post_hidden',
        targetType: 'post',
        targetId: world.posts.aHidden,
      });
      const bNotice = await createModerationNotice(ctx.serviceClient, { userId: B().id, noticeKey: 'user_warned' });
      const ids = async (viewer: TestUser) =>
        (await api(viewer, 'GET', '/community/me/notices'))
          .json<{ items: { id: string }[] }>()
          .items.map((item) => item.id);
      expect(await ids(A())).toContain(aNotice);
      expect(await ids(A())).not.toContain(bNotice);
      expect(await ids(B())).toEqual([bNotice]);
      expect(await ids(C())).toEqual([]);
      expect((await api(A(), 'PUT', `/community/me/notices/${bNotice}/read`)).statusCode).toBe(404);
      const stored = await ctx.serviceClient.from('moderation_notices').select('read_at').eq('id', bNotice).single();
      expect(stored.data?.read_at).toBeNull();
      expect((await api(B(), 'PUT', `/community/me/notices/${bNotice}/read`)).statusCode).toBe(200);
    });
  });
});

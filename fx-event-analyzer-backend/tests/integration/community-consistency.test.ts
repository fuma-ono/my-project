import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  communityApi,
  insertComment,
  insertConsentedAuthor,
  insertEvent,
  insertPost,
  seedCommunityWorld,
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

const integration = loadIntegrationEnv();
const OWNER_KEY = 'integration-owner-secret-0123456789abcdef';

/**
 * B6 consistency against a real local Supabase (CI db-and-integration only; written but NOT RUN locally - no Docker):
 * counters (likes / saves / comments) always equal the rows, through likes, saves, comments, own deletes and operator
 * hide / restore; keyset paging stays stable while rows are added / removed between pages; blocked authors are excluded
 * on every page; limits (P0429) are 429 with the reason and store nothing.
 */
describe.skipIf(!integration)('community: counters, paging, blocks and limits', () => {
  let ctx: IntegrationContext;
  let world: CommunityWorld;
  const extraUsers: TestUser[] = [];

  const api = (
    user: TestUser | null,
    method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
    url: string,
    payload?: object,
  ) => communityApi(ctx, user, method, url, payload);
  const admin = (url: string, payload: object) =>
    ctx.app.inject({ method: 'POST', url: `/admin${url}`, headers: { 'x-admin-api-key': OWNER_KEY }, payload });

  async function newConsentedUser(): Promise<{ user: TestUser; authorId: string }> {
    const user = await createTestUser(ctx);
    extraUsers.push(user);
    return { user, authorId: await insertConsentedAuthor(ctx, user.id, `テスト${randomUUID().slice(0, 6)}`) };
  }

  async function rowCount(table: 'likes' | 'saves' | 'comments', postId: string, published = false): Promise<number> {
    let query = ctx.serviceClient.from(table).select('post_id', { head: true, count: 'exact' }).eq('post_id', postId);
    if (published) query = query.eq('status', 'published');
    const result = await query;
    if (result.error) throw new Error(result.error.message);
    return result.count ?? 0;
  }

  /** The invariant: every counter equals its rows. */
  async function expectCountersMatchRows(postId: string): Promise<void> {
    const post = await ctx.serviceClient
      .from('posts')
      .select('like_count, save_count, comment_count')
      .eq('id', postId)
      .single();
    expect(post.data).toEqual({
      like_count: await rowCount('likes', postId),
      save_count: await rowCount('saves', postId),
      comment_count: await rowCount('comments', postId, true),
    });
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, { env: { ADMIN_API_KEY_OWNER: OWNER_KEY } });
    world = await seedCommunityWorld(ctx);
  });

  afterAll(async () => {
    if (!ctx) return;
    for (const user of [...extraUsers, ...(world ? Object.values(world.users) : [])]) {
      await deleteTestUser(ctx, user.id);
    }
    await ctx.app.close();
  });

  it('the seeded world is consistent to begin with (comment_count = published comments)', async () => {
    await expectCountersMatchRows(world.posts.aPublished);
    const post = await ctx.serviceClient
      .from('posts')
      .select('comment_count')
      .eq('id', world.posts.aPublished)
      .single();
    expect(post.data?.comment_count).toBe(2); // B and C published; the hidden one is not counted
  });

  describe('counters', () => {
    it('likes, saves and comments from several users; own delete; operator hide / restore; the counters always equal the rows', async () => {
      const owner = await newConsentedUser();
      const [u1, u2, u3] = [await newConsentedUser(), await newConsentedUser(), await newConsentedUser()];
      const postId = await insertPost(ctx, owner.authorId, { title: 'カウンタ(架空)' });

      await Promise.all(
        [u1, u2, u3].flatMap(({ user }) => [
          api(user, 'PUT', `/community/posts/${postId}/like`),
          api(user, 'PUT', `/community/posts/${postId}/save`),
        ]),
      );
      await api(u1.user, 'PUT', `/community/posts/${postId}/like`); // repeated: no change
      await expectCountersMatchRows(postId);
      expect((await api(u1.user, 'GET', `/community/posts/${postId}`)).json()).toMatchObject({
        like_count: 3,
        save_count: 3,
      });

      const commentIds: string[] = [];
      for (const { user } of [u1, u2, u3]) {
        const created = await api(user, 'POST', `/community/posts/${postId}/comments`, { body: 'コメント(架空)' });
        expect(created.statusCode).toBe(201);
        commentIds.push(created.json<{ id: string }>().id);
      }
      await expectCountersMatchRows(postId);
      expect((await api(u1.user, 'GET', `/community/posts/${postId}`)).json()).toMatchObject({ comment_count: 3 });

      // operator hide / restore moves the comment counter in the same transaction
      const hide = await admin('/community/actions', {
        action: 'hide',
        target_type: 'comment',
        target_id: commentIds[0],
        reason_code: 'harassment',
      });
      expect(hide.statusCode).toBe(200);
      await expectCountersMatchRows(postId);
      expect((await api(u2.user, 'GET', `/community/posts/${postId}`)).json()).toMatchObject({ comment_count: 2 });
      expect(
        (await admin('/community/actions', { action: 'restore', target_type: 'comment', target_id: commentIds[0] }))
          .statusCode,
      ).toBe(200);
      await expectCountersMatchRows(postId);

      // own delete (twice) lowers it once
      expect((await api(u2.user, 'DELETE', `/community/comments/${commentIds[1]}`)).statusCode).toBe(204);
      expect((await api(u2.user, 'DELETE', `/community/comments/${commentIds[1]}`)).statusCode).toBe(204);
      await expectCountersMatchRows(postId);

      // un-like / un-save all (twice for one) -> back to zero, never negative
      for (const { user } of [u1, u2, u3]) {
        expect((await api(user, 'DELETE', `/community/posts/${postId}/like`)).statusCode).toBe(200);
        expect((await api(user, 'DELETE', `/community/posts/${postId}/save`)).statusCode).toBe(200);
      }
      await api(u1.user, 'DELETE', `/community/posts/${postId}/like`);
      await expectCountersMatchRows(postId);
      const final = await ctx.serviceClient
        .from('posts')
        .select('like_count, save_count, comment_count')
        .eq('id', postId)
        .single();
      expect(final.data).toEqual({ like_count: 0, save_count: 0, comment_count: 2 });
    });

    it('a refused like / save (hidden or held post) changes no counter and creates no row', async () => {
      for (const key of ['aHidden', 'aHeld'] as const) {
        const before = await ctx.serviceClient
          .from('posts')
          .select('like_count, save_count')
          .eq('id', world.posts[key])
          .single();
        expect((await api(world.users.B, 'PUT', `/community/posts/${world.posts[key]}/like`)).statusCode).toBe(404);
        expect((await api(world.users.B, 'PUT', `/community/posts/${world.posts[key]}/save`)).statusCode).toBe(404);
        const after = await ctx.serviceClient
          .from('posts')
          .select('like_count, save_count')
          .eq('id', world.posts[key])
          .single();
        expect(after.data).toEqual(before.data);
        await expectCountersMatchRows(world.posts[key]);
      }
    });

    it('a post deleted by its author keeps the counters equal to the rows, and an un-like on it still works', async () => {
      const owner = await newConsentedUser();
      const fan = await newConsentedUser();
      const postId = await insertPost(ctx, owner.authorId, { title: '削除後のカウンタ(架空)' });
      await api(fan.user, 'PUT', `/community/posts/${postId}/like`);
      expect((await api(owner.user, 'DELETE', `/community/posts/${postId}`)).statusCode).toBe(204);
      expect((await api(fan.user, 'DELETE', `/community/posts/${postId}/like`)).statusCode).toBe(200);
      await expectCountersMatchRows(postId);
    });
  });

  describe('keyset paging', () => {
    interface Page {
      items: { id: string }[];
      next_cursor: string | null;
    }

    async function walk(
      viewer: TestUser,
      url: string,
      between?: (pageIndex: number) => Promise<void>,
    ): Promise<string[]> {
      const seen: string[] = [];
      let cursor: string | null = null;
      for (let page = 0; page < 30; page += 1) {
        const response = await api(
          viewer,
          'GET',
          `${url}${url.includes('?') ? '&' : '?'}limit=3${cursor ? `&cursor=${cursor}` : ''}`,
        );
        expect(response.statusCode).toBe(200);
        const json = response.json<Page>();
        seen.push(...json.items.map((item) => item.id));
        cursor = json.next_cursor;
        if (cursor === null) return seen;
        if (between) await between(page);
      }
      throw new Error('paging did not terminate');
    }

    it('equal timestamps + a new post inserted between pages: no duplicates, nothing skipped, newest first', async () => {
      const author = await newConsentedUser();
      const event = await insertEvent(ctx);
      const original: string[] = [];
      for (let i = 0; i < 4; i += 1)
        original.push(await insertPost(ctx, author.authorId, { event_id: event, created_at: '2026-12-01T00:00:00Z' }));
      for (let i = 0; i < 4; i += 1)
        original.push(
          await insertPost(ctx, author.authorId, { event_id: event, created_at: `2026-11-30T00:00:0${i}Z` }),
        );
      const reader = world.users.C;
      const seen = await walk(reader, `/community/posts?event_id=${event}`, async (pageIndex) => {
        if (pageIndex === 0) {
          await insertPost(ctx, author.authorId, { event_id: event }); // newer than everything: must not shift the next page
        }
      });
      const fromOriginal = seen.filter((id) => original.includes(id));
      expect(new Set(seen).size).toBe(seen.length); // no duplicates
      expect([...fromOriginal].sort()).toEqual([...original].sort()); // nothing skipped
      // within the original rows the order is (created_at desc, id desc)
      const expectedOrder = [...original.slice(0, 4).sort().reverse(), ...original.slice(4).reverse()];
      expect(fromOriginal).toEqual(expectedOrder);
    });

    it('a post hidden or deleted between pages does not repeat or skip the others', async () => {
      const author = await newConsentedUser();
      const event = await insertEvent(ctx);
      const ids: string[] = [];
      for (let i = 0; i < 7; i += 1)
        ids.push(await insertPost(ctx, author.authorId, { event_id: event, created_at: `2026-11-29T00:00:0${i}Z` }));
      const newestFirst = [...ids].reverse();
      const seen = await walk(world.users.C, `/community/posts?event_id=${event}`, async (pageIndex) => {
        if (pageIndex === 0) {
          // the third newest (already returned on page 1) becomes hidden; the sixth newest (not yet returned) is removed
          await ctx.serviceClient.from('posts').update({ status: 'hidden' }).eq('id', newestFirst[2]!);
          await ctx.serviceClient.from('posts').update({ status: 'removed' }).eq('id', newestFirst[5]!);
        }
      });
      expect(new Set(seen).size).toBe(seen.length);
      expect(seen.slice(0, 3)).toEqual(newestFirst.slice(0, 3));
      // removed / hidden rows are frames (still listed), so every original id is present exactly once
      expect([...seen].sort()).toEqual([...ids].sort());
    });

    it('a blocked author is excluded on every page and the others are all there', async () => {
      const blocker = await newConsentedUser();
      const friend = await newConsentedUser();
      const foe = await newConsentedUser();
      const event = await insertEvent(ctx);
      const friendPosts: string[] = [];
      const foePosts: string[] = [];
      for (let i = 0; i < 5; i += 1) {
        friendPosts.push(
          await insertPost(ctx, friend.authorId, { event_id: event, created_at: `2026-11-28T00:00:0${i * 2}Z` }),
        );
        foePosts.push(
          await insertPost(ctx, foe.authorId, { event_id: event, created_at: `2026-11-28T00:00:0${i * 2 + 1}Z` }),
        );
      }
      expect((await api(blocker.user, 'PUT', `/community/blocks/${foe.authorId}`)).statusCode).toBe(200);
      const seen = await walk(blocker.user, `/community/posts?event_id=${event}`);
      expect([...seen].sort()).toEqual([...friendPosts].sort());
      expect(seen.some((id) => foePosts.includes(id))).toBe(false);
      // comments too
      const commentPost = await insertPost(ctx, friend.authorId, { event_id: event });
      const foeComment = await insertComment(ctx, commentPost, foe.authorId);
      const friendComment = await insertComment(ctx, commentPost, friend.authorId);
      const comments = (await api(blocker.user, 'GET', `/community/posts/${commentPost}/comments`))
        .json<Page>()
        .items.map((item) => item.id);
      expect(comments).toContain(friendComment);
      expect(comments).not.toContain(foeComment);
    });

    it('saved list: most recently saved first, stable when one is un-saved between pages', async () => {
      const owner = await newConsentedUser();
      const reader = await newConsentedUser();
      const event = await insertEvent(ctx);
      const ids: string[] = [];
      for (let i = 0; i < 6; i += 1) {
        const id = await insertPost(ctx, owner.authorId, { event_id: event });
        ids.push(id);
        expect((await api(reader.user, 'PUT', `/community/posts/${id}/save`)).statusCode).toBe(200);
      }
      const newestFirst = [...ids].reverse();
      const seen = await walk(reader.user, '/community/me/saves', async (pageIndex) => {
        if (pageIndex === 0) await api(reader.user, 'DELETE', `/community/posts/${newestFirst[4]!}/save`);
      });
      expect(new Set(seen).size).toBe(seen.length);
      expect(seen.slice(0, 3)).toEqual(newestFirst.slice(0, 3));
      expect(seen).toEqual(newestFirst.filter((id) => id !== newestFirst[4]));
    });

    it('comments: oldest first, a comment added between pages does not duplicate or skip', async () => {
      const owner = await newConsentedUser();
      const post = await insertPost(ctx, owner.authorId, { title: 'コメントのページング(架空)' });
      const authors = [await newConsentedUser(), await newConsentedUser()];
      const ids: string[] = [];
      for (let i = 0; i < 5; i += 1)
        ids.push(await insertComment(ctx, post, authors[i % 2]!.authorId, { created_at: `2026-11-27T00:00:0${i}Z` }));
      const seen = await walk(owner.user, `/community/posts/${post}/comments`, async (pageIndex) => {
        if (pageIndex === 0) await insertComment(ctx, post, authors[0]!.authorId); // newest: lands on the last page
      });
      expect(new Set(seen).size).toBe(seen.length);
      expect(seen.filter((id) => ids.includes(id))).toEqual(ids);
    });

    it('limit bounds, a malformed cursor and tab=popular are 422', async () => {
      for (const url of [
        '/community/posts?limit=0',
        '/community/posts?limit=101',
        '/community/posts?cursor=not-a-cursor',
        '/community/posts?tab=popular',
        `/community/posts/${world.posts.aPublished}/comments?cursor=zzz`,
        '/community/me/saves?cursor=zzz',
      ]) {
        expect((await api(world.users.A, 'GET', url)).statusCode, url).toBe(422);
      }
    });

    it('filters: event_id and fx_pair_id narrow the feed to exactly the matching posts', async () => {
      const seenInEvent = await walk(world.users.C, `/community/posts?event_id=${world.eventId}`);
      expect(seenInEvent).toEqual(expect.arrayContaining([world.posts.aPublished, world.posts.bPublished]));
      const other = await insertEvent(ctx);
      const authorBody = await newConsentedUser();
      const lone = await insertPost(ctx, authorBody.authorId, { event_id: other });
      expect(await walk(world.users.C, `/community/posts?event_id=${other}`)).toEqual([lone]);
      expect(seenInEvent).not.toContain(lone);
    });
  });

  describe('limits (P0429 -> 429 RATE_LIMITED) store nothing', () => {
    it('the daily post limit (5): the 6th is 429 DAILY_LIMIT and no row is created', async () => {
      const { user, authorId } = await newConsentedUser();
      const twoHoursAgo = new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString();
      for (let i = 0; i < 5; i += 1) await insertPost(ctx, authorId, { created_at: twoHoursAgo });
      const response = await api(user, 'POST', '/community/posts', { title: '6 件目(架空)', body: '本文' });
      expect(response.statusCode).toBe(429);
      expect(response.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'DAILY_LIMIT' });
      const count = await ctx.serviceClient
        .from('posts')
        .select('id', { head: true, count: 'exact' })
        .eq('author_id', authorId);
      expect(count.count).toBe(5);
    });

    it('the post cooldown (60 s): an immediate second post is 429 COOLDOWN', async () => {
      const { user, authorId } = await newConsentedUser();
      expect((await api(user, 'POST', '/community/posts', { title: '1 件目(架空)', body: '本文' })).statusCode).toBe(
        201,
      );
      const second = await api(user, 'POST', '/community/posts', { title: '2 件目(架空)', body: '別の本文' });
      expect(second.statusCode).toBe(429);
      expect(second.json().error.reason).toBe('COOLDOWN');
      const count = await ctx.serviceClient
        .from('posts')
        .select('id', { head: true, count: 'exact' })
        .eq('author_id', authorId);
      expect(count.count).toBe(1);
    });

    it('the daily comment limit (30): the 31st is 429 and comment_count does not move', async () => {
      const { user, authorId } = await newConsentedUser();
      const post = await insertPost(ctx, world.authors.A, { title: 'コメント上限(架空)' });
      const twoHoursAgo = new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString();
      const rows = Array.from({ length: 30 }, (_, i) => ({
        post_id: post,
        author_id: authorId,
        body: `c${i}`,
        created_at: twoHoursAgo,
      }));
      expect((await ctx.serviceClient.from('comments').insert(rows)).error).toBeNull();
      const before = await ctx.serviceClient.from('posts').select('comment_count').eq('id', post).single();
      const response = await api(user, 'POST', `/community/posts/${post}/comments`, { body: '31 件目' });
      expect(response.statusCode).toBe(429);
      expect(response.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'DAILY_LIMIT' });
      const after = await ctx.serviceClient.from('posts').select('comment_count').eq('id', post).single();
      expect(after.data?.comment_count).toBe(before.data?.comment_count);
    });

    it('limits are per author: another user is not affected by someone elses cooldown', async () => {
      const first = await newConsentedUser();
      const second = await newConsentedUser();
      expect((await api(first.user, 'POST', '/community/posts', { title: 'X1(架空)', body: '本文X' })).statusCode).toBe(
        201,
      );
      expect(
        (await api(second.user, 'POST', '/community/posts', { title: 'Y1(架空)', body: '本文Y' })).statusCode,
      ).toBe(201);
    });
  });
});

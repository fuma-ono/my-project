import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { insertAuthor, insertPost } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

/**
 * B2c: likes / saves against a real local Supabase (CI db-and-integration only; the sandbox has no Docker).
 * Idempotent PUT / DELETE, counters equal the rows, concurrent likes from different users, saved list order,
 * the 404 rules, and that a (simulated) paused write mode is not applicable to likes / saves (no hooks registered here).
 */
describe.skipIf(!integration)('community: likes and saves API', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let bob: TestUser;
  let aliceAuthorId: string;

  async function api(user: TestUser, method: 'GET' | 'PUT' | 'DELETE', url: string) {
    return ctx.app.inject({
      method,
      url: `/api/v1${url}`,
      headers: { authorization: `Bearer ${user.accessToken}` },
    });
  }

  async function counters(postId: string) {
    const row = await ctx.serviceClient.from('posts').select('like_count, save_count').eq('id', postId).single();
    return row.data as { like_count: number; save_count: number };
  }

  async function rowCount(table: 'likes' | 'saves', postId: string): Promise<number> {
    const result = await ctx.serviceClient
      .from(table)
      .select('post_id', { count: 'exact', head: true })
      .eq('post_id', postId);
    return result.count ?? -1;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    alice = await createTestUser(ctx);
    bob = await createTestUser(ctx);
    aliceAuthorId = await insertAuthor(ctx, alice.id);
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('PUT like twice counts once; DELETE twice decrements once; the counter equals the rows', async () => {
    const postId = await insertPost(ctx, aliceAuthorId);
    expect((await api(bob, 'PUT', `/community/posts/${postId}/like`)).json()).toEqual({ liked: true, like_count: 1 });
    expect((await api(bob, 'PUT', `/community/posts/${postId}/like`)).json()).toEqual({ liked: true, like_count: 1 });
    expect(await rowCount('likes', postId)).toBe(1);
    expect((await api(bob, 'DELETE', `/community/posts/${postId}/like`)).json()).toEqual({
      liked: false,
      like_count: 0,
    });
    expect((await api(bob, 'DELETE', `/community/posts/${postId}/like`)).json()).toEqual({
      liked: false,
      like_count: 0,
    });
    expect(await rowCount('likes', postId)).toBe(0);
    expect(await counters(postId)).toEqual({ like_count: 0, save_count: 0 });
  });

  it('concurrent likes from many users and a concurrent double PUT keep the counter equal to the rows', async () => {
    const postId = await insertPost(ctx, aliceAuthorId);
    const users = await Promise.all([
      createTestUser(ctx),
      createTestUser(ctx),
      createTestUser(ctx),
      createTestUser(ctx),
    ]);
    const results = await Promise.all([
      ...users.map((user) => api(user, 'PUT', `/community/posts/${postId}/like`)),
      api(users[0], 'PUT', `/community/posts/${postId}/like`),
      api(users[1], 'PUT', `/community/posts/${postId}/like`),
    ]);
    expect(results.every((response) => response.statusCode === 200)).toBe(true);
    expect(await rowCount('likes', postId)).toBe(4);
    expect((await counters(postId)).like_count).toBe(4);
  });

  it('saves and lists: most recently saved first, flags on the feed, frames for deleted posts, unsave removes', async () => {
    const first = await insertPost(ctx, aliceAuthorId);
    const second = await insertPost(ctx, aliceAuthorId);
    const third = await insertPost(ctx, aliceAuthorId);
    for (const id of [first, second, third]) {
      expect((await api(bob, 'PUT', `/community/posts/${id}/save`)).statusCode).toBe(200);
    }
    expect((await counters(first)).save_count).toBe(1);

    const detail = (await api(bob, 'GET', `/community/posts/${second}`)).json<{
      saved_by_me: boolean;
      save_count: number;
    }>();
    expect(detail).toMatchObject({ saved_by_me: true, save_count: 1 });

    await ctx.serviceClient.from('posts').update({ status: 'deleted_by_author' }).eq('id', second);
    const page1 = (await api(bob, 'GET', '/community/me/saves?limit=2')).json<{
      items: { id: string; state: string }[];
      next_cursor: string | null;
    }>();
    expect(page1.items.map((item) => item.id)).toEqual([third, second]);
    expect(page1.items[1]!.state).toBe('DELETED_BY_AUTHOR');
    expect(page1.next_cursor).not.toBeNull();
    const page2 = (await api(bob, 'GET', `/community/me/saves?limit=2&cursor=${page1.next_cursor}`)).json<{
      items: { id: string }[];
      next_cursor: string | null;
    }>();
    expect(page2.items.map((item) => item.id)).toEqual([first]);
    expect(page2.next_cursor).toBeNull();

    // Unsaving a deleted post still works and the counter returns to 0.
    expect((await api(bob, 'DELETE', `/community/posts/${second}/save`)).statusCode).toBe(200);
    expect((await counters(second)).save_count).toBe(0);
    expect(await rowCount('saves', second)).toBe(0);
  });

  it('404 for liking a hidden / held / unknown post; blocked author posts are not likeable or listed in saves', async () => {
    const hidden = await insertPost(ctx, aliceAuthorId, { status: 'hidden' });
    const held = await insertPost(ctx, aliceAuthorId, { status: 'held' });
    expect((await api(bob, 'PUT', `/community/posts/${hidden}/like`)).statusCode).toBe(404);
    expect((await api(bob, 'PUT', `/community/posts/${held}/save`)).statusCode).toBe(404);
    expect((await api(bob, 'PUT', '/community/posts/00000000-0000-4000-8000-00000000dead/like')).statusCode).toBe(404);

    const visible = await insertPost(ctx, aliceAuthorId);
    expect((await api(bob, 'PUT', `/community/posts/${visible}/save`)).statusCode).toBe(200);
    await ctx.serviceClient.from('blocks').insert({ blocker_id: bob.id, blocked_id: alice.id });
    expect((await api(bob, 'PUT', `/community/posts/${visible}/like`)).statusCode).toBe(404);
    const saves = (await api(bob, 'GET', '/community/me/saves?limit=20')).json<{ items: unknown[] }>();
    expect(saves.items).toEqual([]);
    await ctx.serviceClient.from('blocks').delete().eq('blocker_id', bob.id);
  });
});

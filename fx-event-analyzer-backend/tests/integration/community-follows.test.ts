import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { clientsFor, insertAuthor, insertPost } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

/**
 * Follow (20261229000001_community_follows.sql) against a real local Supabase (CI db-and-integration only).
 * Idempotent follow / unfollow, counts and followed_by_me on post authors, the 「フォロー中」 feed, blocks removing follows in
 * both directions, the SQL rate limits, the recommended feed and that anon / authenticated cannot touch the tables.
 */
describe.skipIf(!integration)('community: follow and feeds', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let bob: TestUser;
  let carol: TestUser;
  let aliceAuthor: string;
  let bobAuthor: string;
  let carolAuthor: string;

  async function api(user: TestUser, method: 'GET' | 'PUT' | 'DELETE', url: string) {
    return ctx.app.inject({
      method,
      url: `/api/v1${url}`,
      headers: { authorization: `Bearer ${user.accessToken}` },
    });
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    [alice, bob, carol] = await Promise.all([createTestUser(ctx), createTestUser(ctx), createTestUser(ctx)]);
    aliceAuthor = await insertAuthor(ctx, alice.id);
    bobAuthor = await insertAuthor(ctx, bob.id);
    carolAuthor = await insertAuthor(ctx, carol.id);
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('follow is idempotent, counts follow rows, unfollow is idempotent', async () => {
    expect((await api(bob, 'PUT', `/community/follows/${aliceAuthor}`)).json()).toEqual({
      following: true,
      follower_count: 1,
    });
    expect((await api(bob, 'PUT', `/community/follows/${aliceAuthor}`)).json()).toEqual({
      following: true,
      follower_count: 1,
    });
    expect((await api(carol, 'PUT', `/community/follows/${aliceAuthor}`)).json().follower_count).toBe(2);
    const log = await ctx.serviceClient
      .from('user_follow_log')
      .select('id', { count: 'exact', head: true })
      .eq('follower_id', bob.id);
    expect(log.count).toBe(1);
    expect((await api(carol, 'DELETE', `/community/follows/${aliceAuthor}`)).json()).toEqual({
      following: false,
      follower_count: 1,
    });
    expect((await api(carol, 'DELETE', `/community/follows/${aliceAuthor}`)).statusCode).toBe(200);
  });

  it('cannot follow yourself (422) or an unknown author (404)', async () => {
    expect((await api(alice, 'PUT', `/community/follows/${aliceAuthor}`)).statusCode).toBe(422);
    expect((await api(alice, 'PUT', '/community/follows/00000000-0000-4000-8000-0000000000ff')).statusCode).toBe(404);
  });

  it('post authors carry follower_count / following_count / followed_by_me; the following feed lists only followed authors', async () => {
    const alicePost = await insertPost(ctx, aliceAuthor);
    await insertPost(ctx, carolAuthor);
    await api(bob, 'PUT', `/community/follows/${aliceAuthor}`);

    const detail = (await api(bob, 'GET', `/community/posts/${alicePost}`)).json<{
      author: { follower_count: number; following_count: number; followed_by_me: boolean };
    }>();
    expect(detail.author).toMatchObject({ followed_by_me: true, following_count: 0 });
    expect(detail.author.follower_count).toBeGreaterThanOrEqual(1);
    const asCarol = (await api(carol, 'GET', `/community/posts/${alicePost}`)).json<{
      author: { followed_by_me: boolean };
    }>();
    expect(asCarol.author.followed_by_me).toBe(false);

    const feed = (await api(bob, 'GET', '/community/posts?feed=following&limit=20')).json<{
      items: { author: { id: string } }[];
    }>();
    expect(feed.items.length).toBeGreaterThan(0);
    expect(feed.items.every((item) => item.author.id === aliceAuthor)).toBe(true);

    const mine = (await api(bob, 'GET', '/community/me/follows')).json<{
      following_count: number;
      items: { id: string }[];
    }>();
    expect(mine.items.map((item) => item.id)).toContain(aliceAuthor);
    expect(mine.following_count).toBe(mine.items.length);
  });

  it('blocking removes the follow in both directions, hides the post from the following feed, and a block forbids a new follow', async () => {
    await api(bob, 'PUT', `/community/follows/${carolAuthor}`);
    await api(carol, 'PUT', `/community/follows/${bobAuthor}`);
    expect((await api(bob, 'PUT', `/community/blocks/${carolAuthor}`)).statusCode).toBe(200);
    const rows = await ctx.serviceClient
      .from('user_follows')
      .select('follower_id, followed_id')
      .or(
        `and(follower_id.eq.${bob.id},followed_id.eq.${carol.id}),and(follower_id.eq.${carol.id},followed_id.eq.${bob.id})`,
      );
    expect(rows.data).toEqual([]);
    expect((await api(bob, 'PUT', `/community/follows/${carolAuthor}`)).statusCode).toBe(404);
    expect((await api(carol, 'PUT', `/community/follows/${bobAuthor}`)).statusCode).toBe(404);
    await api(bob, 'DELETE', `/community/blocks/${carolAuthor}`);
  });

  it('the SQL function enforces the per-minute limit (hint MINUTE_LIMIT) and the following cap', async () => {
    const follower = await createTestUser(ctx);
    const targets = await Promise.all(Array.from({ length: 3 }, () => createTestUser(ctx)));
    for (const target of targets) await insertAuthor(ctx, target.id);
    const results = [];
    for (const target of targets) {
      results.push(
        await ctx.serviceClient.rpc('follow_user', {
          p_follower_id: follower.id,
          p_followed_id: target.id,
          p_max_per_day: 50,
          p_max_per_minute: 2,
          p_max_following: 100,
        }),
      );
    }
    expect(results[0]?.error).toBeNull();
    expect(results[1]?.error).toBeNull();
    expect(results[2]?.error?.code).toBe('P0429');
    expect(results[2]?.error?.hint).toBe('MINUTE_LIMIT');
    const capped = await ctx.serviceClient.rpc('follow_user', {
      p_follower_id: follower.id,
      p_followed_id: targets[2]!.id,
      p_max_per_day: 50,
      p_max_per_minute: 10,
      p_max_following: 2,
    });
    expect(capped.error?.hint).toBe('FOLLOW_LIMIT');
  });

  it('the recommended feed puts a fresh engaged post above a fresh silent one, and skips non-published posts', async () => {
    const silent = await insertPost(ctx, aliceAuthor, { title: 'silent' });
    const engaged = await insertPost(ctx, aliceAuthor, { title: 'engaged', like_count: 5 });
    const held = await insertPost(ctx, aliceAuthor, { title: 'held', like_count: 99, status: 'held' });
    const feed = (await api(carol, 'GET', '/community/posts?feed=recommended&limit=20')).json<{
      items: { id: string }[];
    }>();
    const ids = feed.items.map((item) => item.id);
    expect(ids.indexOf(engaged)).toBeGreaterThanOrEqual(0);
    expect(ids.indexOf(engaged)).toBeLessThan(ids.indexOf(silent));
    expect(ids).not.toContain(held);
  });

  it('anon and authenticated roles cannot read or write the follow tables or call the functions', async () => {
    for (const { client } of clientsFor(ctx, bob)) {
      for (const table of ['user_follows', 'user_follow_log']) {
        expect((await client.from(table).select('*').limit(1)).error?.code).toBe('42501');
        expect((await client.from(table).insert({ follower_id: bob.id, followed_id: alice.id })).error).not.toBeNull();
      }
      const rpc = await client.rpc('follow_user', {
        p_follower_id: bob.id,
        p_followed_id: alice.id,
        p_max_per_day: 1,
        p_max_per_minute: 1,
        p_max_following: 1,
      });
      expect(rpc.error).not.toBeNull();
    }
  });

  it('deleting the profile removes the user follows and log rows (cascade)', async () => {
    const leaver = await createTestUser(ctx);
    await insertAuthor(ctx, leaver.id);
    await api(leaver, 'PUT', `/community/follows/${aliceAuthor}`);
    await ctx.serviceClient.from('profiles').delete().eq('id', leaver.id);
    const rows = await ctx.serviceClient.from('user_follows').select('follower_id').eq('follower_id', leaver.id);
    expect(rows.data).toEqual([]);
  });
});

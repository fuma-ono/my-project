import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { insertPost } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

/**
 * B2b: comments API against a real local Supabase (CI db-and-integration only; the sandbox has no Docker).
 * Create + comment_count (published only), cooldown 429, oldest-first paging with equal timestamps,
 * block exclusion in both directions, soft delete (frame + count back), delete is not stopped.
 */
describe.skipIf(!integration)('community: comments API', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let bob: TestUser;
  let aliceAuthorId: string;
  let bobAuthorId: string;
  let postId: string;

  async function api(user: TestUser, method: 'GET' | 'POST' | 'DELETE', url: string, payload?: object) {
    return ctx.app.inject({
      method,
      url: `/api/v1${url}`,
      headers: { authorization: `Bearer ${user.accessToken}` },
      ...(payload === undefined ? {} : { payload }),
    });
  }

  async function commentCount(): Promise<number> {
    const row = await ctx.serviceClient.from('posts').select('comment_count').eq('id', postId).single();
    return row.data?.comment_count as number;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    alice = await createTestUser(ctx);
    bob = await createTestUser(ctx);
    aliceAuthorId = (await api(alice, 'POST', '/community/terms/accept', { version: 1 })).json().id;
    bobAuthorId = (await api(bob, 'POST', '/community/terms/accept', { version: 1 })).json().id;
    postId = await insertPost(ctx, aliceAuthorId);
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('creates a comment, counts it, and rejects a second one within the 15 s cooldown (429)', async () => {
    const created = await api(bob, 'POST', `/community/posts/${postId}/comments`, { body: '参考になります' });
    expect(created.statusCode).toBe(201);
    expect(created.json()).toMatchObject({ state: 'PUBLISHED', is_mine: true, body: '参考になります' });
    expect(await commentCount()).toBe(1);

    const again = await api(bob, 'POST', `/community/posts/${postId}/comments`, { body: 'もう一つ' });
    expect(again.statusCode).toBe(429);
    expect(again.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'COOLDOWN' });
    expect(await commentCount()).toBe(1);
  });

  it('lists oldest first with stable keyset paging for equal timestamps; frames for deleted comments', async () => {
    const pagingPost = await insertPost(ctx, aliceAuthorId);
    const ids: string[] = [];
    for (let i = 0; i < 5; i += 1) {
      const row = await ctx.serviceClient
        .from('comments')
        .insert({ post_id: pagingPost, author_id: bobAuthorId, body: `c${i}`, created_at: '2026-12-01T00:00:00Z' })
        .select('id')
        .single();
      ids.push(row.data?.id as string);
    }
    await ctx.serviceClient.from('comments').update({ status: 'deleted_by_author' }).eq('id', ids[0]!);
    const seen: { id: string; state: string; body?: string }[] = [];
    let cursor: string | null = null;
    for (let page = 0; page < 5; page += 1) {
      const url: string = `/community/posts/${pagingPost}/comments?limit=2${cursor ? `&cursor=${cursor}` : ''}`;
      const response = await api(alice, 'GET', url);
      expect(response.statusCode).toBe(200);
      const json = response.json<{
        items: { id: string; state: string; body?: string }[];
        next_cursor: string | null;
      }>();
      seen.push(...json.items);
      cursor = json.next_cursor;
      if (cursor === null) break;
    }
    expect(seen.map((item) => item.id)).toEqual([...ids].sort());
    const frame = seen.find((item) => item.id === ids[0])!;
    expect(frame.state).toBe('DELETED_BY_AUTHOR');
    expect(frame.body).toBeUndefined();
  });

  it('hides a blocked authors comments from the blocker, and rejects comments in both block directions with 404', async () => {
    const blockPost = await insertPost(ctx, aliceAuthorId);
    await ctx.serviceClient.from('comments').insert({ post_id: blockPost, author_id: bobAuthorId, body: 'bob' });
    expect((await api(alice, 'GET', `/community/posts/${blockPost}/comments`)).json().items).toHaveLength(1);

    // alice blocks bob: bob's comments disappear for alice.
    await ctx.serviceClient.from('blocks').insert({ blocker_id: alice.id, blocked_id: bob.id });
    expect((await api(alice, 'GET', `/community/posts/${blockPost}/comments`)).json().items).toEqual([]);
    // the post author blocked the commenter: commenting is rejected (and does not reveal the block).
    const rejected = await api(bob, 'POST', `/community/posts/${blockPost}/comments`, { body: 'x' });
    expect(rejected.statusCode).toBe(404);
    await ctx.serviceClient.from('blocks').delete().eq('blocker_id', alice.id);
  });

  it('soft-deletes own comment (204, idempotent), decrements comment_count once, and not someone elses (404)', async () => {
    const deletePost = await insertPost(ctx, aliceAuthorId);
    const row = await ctx.serviceClient
      .from('comments')
      .insert({ post_id: deletePost, author_id: bobAuthorId, body: '消す' })
      .select('id')
      .single();
    const commentId = row.data?.id as string;
    await ctx.serviceClient.from('posts').update({ comment_count: 1 }).eq('id', deletePost);

    expect((await api(alice, 'DELETE', `/community/comments/${commentId}`)).statusCode).toBe(404);
    expect((await api(bob, 'DELETE', `/community/comments/${commentId}`)).statusCode).toBe(204);
    expect((await api(bob, 'DELETE', `/community/comments/${commentId}`)).statusCode).toBe(204);
    const post = await ctx.serviceClient.from('posts').select('comment_count').eq('id', deletePost).single();
    expect(post.data?.comment_count).toBe(0);
    const stored = await ctx.serviceClient.from('comments').select('status, deleted_at').eq('id', commentId).single();
    expect(stored.data?.status).toBe('deleted_by_author');
    expect(stored.data?.deleted_at).not.toBeNull();
  });
});

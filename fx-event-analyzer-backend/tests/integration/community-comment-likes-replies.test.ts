import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { clientsFor, insertPost, USDJPY_FX_PAIR_ID } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

/**
 * 20261231000001_community_comment_likes_replies.sql against a real local Supabase (CI db-and-integration only):
 * comment likes, one-level replies, comment sorts with keyset paging, the focus price band (create / edit / read) and the bio.
 */
describe.skipIf(!integration)('community: comment likes, replies, sorts, focus band, bio', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let bob: TestUser;
  let carol: TestUser;
  let aliceAuthorId: string;
  let bobAuthorId: string;
  let postId: string;
  const commentIds: string[] = [];

  async function api(
    user: TestUser,
    method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
    url: string,
    payload?: object,
  ) {
    return ctx.app.inject({
      method,
      url: `/api/v1${url}`,
      headers: { authorization: `Bearer ${user.accessToken}` },
      ...(payload === undefined ? {} : { payload }),
    });
  }

  async function pageAll(
    user: TestUser,
    query: string,
  ): Promise<{ id: string; like_count?: number; reply_count?: number }[]> {
    const all: { id: string; like_count?: number; reply_count?: number }[] = [];
    let cursor: string | null = null;
    for (let page = 0; page < 6; page += 1) {
      const response = await api(
        user,
        'GET',
        `/community/posts/${postId}/comments?${query}&limit=1${cursor ? `&cursor=${cursor}` : ''}`,
      );
      expect(response.statusCode).toBe(200);
      const json = response.json();
      all.push(...json.items);
      cursor = json.next_cursor;
      if (cursor === null) break;
    }
    return all;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    [alice, bob, carol] = await Promise.all([createTestUser(ctx), createTestUser(ctx), createTestUser(ctx)]);
    aliceAuthorId = (await api(alice, 'POST', '/community/terms/accept', { version: 1 })).json().id;
    bobAuthorId = (await api(bob, 'POST', '/community/terms/accept', { version: 1 })).json().id;
    await api(carol, 'POST', '/community/terms/accept', { version: 1 });
    postId = await insertPost(ctx, aliceAuthorId, { fx_pair_id: USDJPY_FX_PAIR_ID });
    for (let i = 0; i < 3; i += 1) {
      const row = await ctx.serviceClient
        .from('comments')
        .insert({ post_id: postId, author_id: bobAuthorId, body: `c${i}`, created_at: `2026-12-01T00:0${i}:00Z` })
        .select('id')
        .single();
      commentIds.push(row.data?.id as string);
    }
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('likes are idempotent per user and counted; unlike is idempotent', async () => {
    const [c0, c1] = commentIds as [string, string, string];
    for (const user of [alice, carol]) {
      expect((await api(user, 'PUT', `/community/comments/${c1}/like`)).json()).toMatchObject({ liked: true });
    }
    const again = await api(alice, 'PUT', `/community/comments/${c1}/like`);
    expect(again.json()).toEqual({ liked: true, like_count: 2 });
    expect((await api(alice, 'PUT', `/community/comments/${c0}/like`)).json()).toEqual({ liked: true, like_count: 1 });
    const off = await api(carol, 'DELETE', `/community/comments/${c1}/like`);
    expect(off.json()).toEqual({ liked: false, like_count: 1 });
    expect((await api(carol, 'DELETE', `/community/comments/${c1}/like`)).json()).toEqual({
      liked: false,
      like_count: 1,
    });
    await api(carol, 'PUT', `/community/comments/${c1}/like`);
    expect((await api(alice, 'PUT', '/community/comments/00000000-0000-4000-8000-000000000000/like')).statusCode).toBe(
      404,
    );
  });

  it('a block (either direction) makes the like a 404', async () => {
    const [, , c2] = commentIds as [string, string, string];
    const blocker = await createTestUser(ctx);
    await api(blocker, 'POST', '/community/terms/accept', { version: 1 });
    expect((await api(blocker, 'PUT', `/community/blocks/${bobAuthorId}`)).statusCode).toBeLessThan(300);
    expect((await api(blocker, 'PUT', `/community/comments/${c2}/like`)).statusCode).toBe(404);
    expect((await api(bob, 'PUT', `/community/comments/${commentIds[0]}/like`)).statusCode).toBe(200);
  });

  it('replies: one level, parent of the same post, counted for the parent, listed by the replies route', async () => {
    const [c0, c1] = commentIds as [string, string, string];
    const created = await api(bob, 'POST', `/community/posts/${postId}/comments`, {
      body: '補足です',
      parent_comment_id: c1,
    });
    expect(created.statusCode).toBe(201);
    const reply = created.json();
    expect(reply).toMatchObject({ parent_comment_id: c1, like_count: 0 });

    // A reply to a reply, a parent of another post and a missing parent are refused.
    const nested = await api(carol, 'POST', `/community/posts/${postId}/comments`, {
      body: 'x',
      parent_comment_id: reply.id,
    });
    expect(nested.statusCode).toBe(422);
    expect(nested.json().error.reason).toBe('PARENT_IS_REPLY');
    const otherPost = await insertPost(ctx, aliceAuthorId);
    const wrongPost = await api(carol, 'POST', `/community/posts/${otherPost}/comments`, {
      body: 'x',
      parent_comment_id: c1,
    });
    expect(wrongPost.statusCode).toBe(422);
    expect(wrongPost.json().error.reason).toBe('INVALID_PARENT_COMMENT');
    const missing = await api(carol, 'POST', `/community/posts/${postId}/comments`, {
      body: 'x',
      parent_comment_id: '00000000-0000-4000-8000-000000000000',
    });
    expect(missing.statusCode).toBe(404);

    // The top-level list has no replies; the parent has reply_count 1; the replies route returns it.
    const top = (await api(alice, 'GET', `/community/posts/${postId}/comments`)).json<{
      items: { id: string; reply_count: number }[];
    }>();
    expect(top.items.map((item) => item.id)).toEqual(commentIds);
    expect(top.items.map((item) => item.reply_count)).toEqual([0, 1, 0]);
    const replies = (await api(alice, 'GET', `/community/comments/${c1}/replies`)).json<{
      items: { id: string; parent_comment_id: string }[];
    }>();
    expect(replies.items.map((item) => item.id)).toEqual([reply.id]);
    expect(replies.items[0]!.parent_comment_id).toBe(c1);
    expect((await api(alice, 'GET', `/community/comments/${c0}/replies`)).json().items).toEqual([]);

    // comment_count includes the reply (a reply is a published comment).
    const count = await ctx.serviceClient.from('posts').select('comment_count').eq('id', postId).single();
    expect(count.data?.comment_count).toBe(1);
  });

  it('sorts: latest newest first, popular by likes then newest; each paged one at a time; a cursor of another sort is 422', async () => {
    const [c0, c1, c2] = commentIds as [string, string, string];
    expect((await pageAll(alice, 'sort=latest')).map((item) => item.id)).toEqual([c2, c1, c0]);
    const popular = await pageAll(alice, 'sort=popular');
    // c1 has 2 likes (alice, carol), c0 has 2 likes (alice, bob), c2 none: ties broken by the newest first.
    expect(popular.map((item) => item.id)).toEqual([c1, c0, c2]);
    expect(popular.map((item) => item.like_count)).toEqual([2, 2, 0]);
    expect((await api(alice, 'GET', `/community/posts/${postId}/comments?sort=oldest`)).statusCode).toBe(422);
    const first = (await api(alice, 'GET', `/community/posts/${postId}/comments?sort=latest&limit=1`)).json();
    const mixed = await api(
      alice,
      'GET',
      `/community/posts/${postId}/comments?sort=popular&cursor=${first.next_cursor}`,
    );
    expect(mixed.statusCode).toBe(422);
    expect(
      (await api(alice, 'GET', `/community/posts/${postId}/comments?cursor=${first.next_cursor}`)).statusCode,
    ).toBe(422);
  });

  it('liked_by_me is per viewer', async () => {
    const [, c1] = commentIds as [string, string, string];
    const asCarol = (await api(carol, 'GET', `/community/posts/${postId}/comments`)).json<{
      items: { id: string; liked_by_me: boolean }[];
    }>();
    expect(asCarol.items.find((item) => item.id === c1)?.liked_by_me).toBe(true);
    const asBob = (await api(bob, 'GET', `/community/posts/${postId}/comments`)).json<{
      items: { id: string; liked_by_me: boolean }[];
    }>();
    expect(asBob.items.find((item) => item.id === c1)?.liked_by_me).toBe(false);
  });

  it('the new tables and functions are closed to anon / authenticated', async () => {
    for (const { label, client } of clientsFor(ctx, alice)) {
      for (const table of ['comment_likes', 'comment_replies', 'post_focus_bands']) {
        const read = await client.from(table).select('*').limit(1);
        expect(read.error, `${label} ${table}`).not.toBeNull();
      }
      const rpc = await client.rpc('comment_like_stats', { p_comment_ids: commentIds, p_viewer_id: alice.id });
      expect(rpc.error, `${label} rpc`).not.toBeNull();
    }
  });

  it('focus price band: create, read on detail and list, edit, remove, CHECK constraints', async () => {
    // A fresh author: the 60 s post cooldown counts posts inserted earlier by alice.
    const dana = await createTestUser(ctx);
    const danaAuthorId = (await api(dana, 'POST', '/community/terms/accept', { version: 1 })).json().id as string;
    const created = await api(dana, 'POST', '/community/posts', {
      title: '注目帯',
      body: '150円付近',
      fx_pair_id: USDJPY_FX_PAIR_ID,
      focus_price_band: { low: '149.500', high: '150.25' },
    });
    expect(created.statusCode).toBe(201);
    const post = created.json();
    expect(post.focus_price_band).toEqual({ low: '149.5', high: '150.25' });
    const detail = (await api(bob, 'GET', `/community/posts/${post.id}`)).json();
    expect(detail.focus_price_band).toEqual({ low: '149.5', high: '150.25' });
    const list = (await api(bob, 'GET', `/community/posts?fx_pair_id=${USDJPY_FX_PAIR_ID}`)).json<{
      items: { id: string; focus_price_band: unknown }[];
    }>();
    expect(list.items.find((item) => item.id === post.id)?.focus_price_band).toEqual({ low: '149.5', high: '150.25' });

    const edited = await api(dana, 'PATCH', `/community/posts/${post.id}`, {
      focus_price_band: { low: '150', high: '151' },
    });
    expect(edited.statusCode).toBe(200);
    expect(edited.json()).toMatchObject({
      focus_price_band: { low: '150', high: '151' },
      edited_at: expect.any(String),
    });
    // Not the author's: 404. Window expired: 403 (made old through the service client).
    expect((await api(bob, 'PATCH', `/community/posts/${post.id}`, { focus_price_band: null })).statusCode).toBe(404);
    await ctx.serviceClient.from('posts').update({ created_at: '2026-01-01T00:00:00Z' }).eq('id', post.id);
    const expired = await api(dana, 'PATCH', `/community/posts/${post.id}`, { focus_price_band: null });
    expect(expired.statusCode).toBe(403);
    expect(expired.json().error.reason).toBe('EDIT_WINDOW_EXPIRED');

    const fresh = await insertPost(ctx, danaAuthorId, { fx_pair_id: USDJPY_FX_PAIR_ID });
    const withBand = await ctx.serviceClient.from('post_focus_bands').insert({ post_id: fresh, low: 151, high: 150 });
    expect(withBand.error).not.toBeNull();
    const zero = await ctx.serviceClient.from('post_focus_bands').insert({ post_id: fresh, low: 0, high: 1 });
    expect(zero.error).not.toBeNull();
    const removed = await api(dana, 'PATCH', `/community/posts/${fresh}`, {
      focus_price_band: { low: '150', high: '151' },
    });
    expect(removed.statusCode).toBe(200);
    expect(
      (await api(dana, 'PATCH', `/community/posts/${fresh}`, { focus_price_band: null })).json().focus_price_band,
    ).toBeNull();
    // 422 from the route for an implausible JPY price.
    expect(
      (await api(dana, 'PATCH', `/community/posts/${fresh}`, { focus_price_band: { low: '0.5', high: '1' } }))
        .statusCode,
    ).toBe(422);
  });

  it('bio: set through PUT /community/me, shown on /me, post authors and comments; cleared with an empty string', async () => {
    const set = await api(alice, 'PUT', '/community/me', { bio: '雇用統計とFOMCが得意です' });
    expect(set.statusCode).toBe(200);
    expect(set.json().bio).toBe('雇用統計とFOMCが得意です');
    expect((await api(alice, 'GET', '/community/me')).json().bio).toBe('雇用統計とFOMCが得意です');
    const detail = (await api(bob, 'GET', `/community/posts/${postId}`)).json();
    expect(detail.author.bio).toBe('雇用統計とFOMCが得意です');
    expect((await api(alice, 'PUT', '/community/me', { bio: 'あ'.repeat(81) })).statusCode).toBe(422);
    expect((await api(alice, 'PUT', '/community/me', { bio: '' })).json().bio).toBeNull();
  });
});

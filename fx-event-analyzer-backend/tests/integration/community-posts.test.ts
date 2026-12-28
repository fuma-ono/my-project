import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { USDJPY_FX_PAIR_ID, insertAuthor, insertEvent, insertPost } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

/**
 * B2a: posts API against a real local Supabase (CI db-and-integration only; the sandbox has no Docker).
 * Terms consent, create (+ rate limit cooldown), cursor paging with equal timestamps, block exclusion,
 * held visibility, frames for moderated posts, soft delete, edit window + revisions.
 */
describe.skipIf(!integration)('community: posts API', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let bob: TestUser;
  let aliceAuthorId: string;
  let bobAuthorId: string;
  let eventId: string;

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

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    alice = await createTestUser(ctx);
    bob = await createTestUser(ctx);
    eventId = await insertEvent(ctx);
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('GET /community/me is 404 before a profile exists; terms accept creates it with an auto display name', async () => {
    expect((await api(alice, 'GET', '/community/me')).statusCode).toBe(404);
    const accepted = await api(alice, 'POST', '/community/terms/accept', { version: 1 });
    expect(accepted.statusCode).toBe(200);
    expect(accepted.json()).toMatchObject({ terms_version: 1, status: 'active' });
    expect(accepted.json().display_name).toMatch(/^ユーザー\d{4}$/);
    aliceAuthorId = accepted.json().id;
    const renamed = await api(alice, 'PUT', '/community/me', { display_name: 'FXトレーダーK' });
    expect(renamed.json().display_name).toBe('FXトレーダーK');

    bobAuthorId = (await api(bob, 'POST', '/community/terms/accept', { version: 1 })).json().id;
    expect(bobAuthorId).toBeTruthy();
  });

  it('a user without consent cannot post (403 TERMS_NOT_ACCEPTED)', async () => {
    const carol = await createTestUser(ctx);
    const response = await api(carol, 'POST', '/community/posts', { title: 't', body: 'b' });
    expect(response.statusCode).toBe(403);
    expect(response.json().error.reason).toBe('TERMS_NOT_ACCEPTED');
  });

  it('creates a post (201) with no price keys; the second post within the cooldown is 429 RATE_LIMITED', async () => {
    const created = await api(alice, 'POST', '/community/posts', {
      title: 'ドル円',
      body: '本文',
      fx_pair_id: USDJPY_FX_PAIR_ID,
      event_id: eventId,
    });
    expect(created.statusCode, `POST /community/posts -> ${created.statusCode} ${created.body}`).toBe(201);
    const post = created.json();
    expect(post).toMatchObject({
      state: 'PUBLISHED',
      kind: 'ANALYSIS',
      is_mine: true,
      prediction: null,
      attachments: [],
    });
    expect(post.fx_pair.symbol).toBe('USDJPY');
    expect(JSON.stringify(post).replace('"focus_price_band":null', '')).not.toMatch(/price|pips|chart/i);

    const again = await api(alice, 'POST', '/community/posts', { title: 'もう一つ', body: '本文' });
    expect(again.statusCode).toBe(429);
    expect(again.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'COOLDOWN' });

    const unknownPair = await api(bob, 'POST', '/community/posts', {
      title: 't',
      body: 'b',
      fx_pair_id: '00000000-0000-4000-8000-00000000dead',
    });
    expect(unknownPair.statusCode, unknownPair.body).toBe(422);
    expect(unknownPair.json().error).toMatchObject({ code: 'VALIDATION_ERROR', reason: 'FX_PAIR_NOT_FOUND' });
  });

  it('keyset paging is stable for posts with the same created_at', async () => {
    const author = await insertAuthor(ctx, (await createTestUser(ctx)).id);
    const pagingEvent = await insertEvent(ctx);
    const ids: string[] = [];
    for (let i = 0; i < 5; i += 1) {
      ids.push(await insertPost(ctx, author, { event_id: pagingEvent, created_at: '2026-12-01T00:00:00Z' }));
    }
    const seen: string[] = [];
    let cursor: string | null = null;
    for (let page = 0; page < 5; page += 1) {
      const url: string = `/community/posts?event_id=${pagingEvent}&limit=2${cursor ? `&cursor=${cursor}` : ''}`;
      const response = await api(bob, 'GET', url);
      expect(response.statusCode).toBe(200);
      const json = response.json<{ items: { id: string }[]; next_cursor: string | null }>();
      seen.push(...json.items.map((item) => item.id));
      cursor = json.next_cursor;
      if (cursor === null) break;
    }
    expect(seen).toHaveLength(5);
    expect(new Set(seen).size).toBe(5);
    expect(seen).toEqual([...ids].sort().reverse());
  });

  it('excludes a blocked authors posts (list and detail) and shows frames for moderated posts', async () => {
    const scopedEvent = await insertEvent(ctx);
    const bobPost = await insertPost(ctx, bobAuthorId, { event_id: scopedEvent });
    const bobHidden = await insertPost(ctx, bobAuthorId, { event_id: scopedEvent, status: 'hidden' });
    const bobHeld = await insertPost(ctx, bobAuthorId, { event_id: scopedEvent, status: 'held' });

    const before = (await api(alice, 'GET', `/community/posts?event_id=${scopedEvent}`)).json<{
      items: { id: string; state: string; body?: string }[];
    }>();
    expect(before.items.map((item) => item.id).sort()).toEqual([bobPost, bobHidden].sort());
    const frame = before.items.find((item) => item.id === bobHidden)!;
    expect(frame).toMatchObject({ state: 'MODERATED' });
    expect(frame.body).toBeUndefined();
    expect((await api(alice, 'GET', `/community/posts/${bobHeld}`)).statusCode).toBe(404);
    expect((await api(bob, 'GET', `/community/posts/${bobHeld}`)).json().state).toBe('HELD');

    const block = await ctx.serviceClient.from('blocks').insert({ blocker_id: alice.id, blocked_id: bob.id });
    expect(block.error).toBeNull();
    const after = (await api(alice, 'GET', `/community/posts?event_id=${scopedEvent}`)).json();
    expect(after.items).toEqual([]);
    expect((await api(alice, 'GET', `/community/posts/${bobPost}`)).statusCode).toBe(404);
    await ctx.serviceClient.from('blocks').delete().eq('blocker_id', alice.id);
  });

  it('edits within 15 minutes (revision kept), then 403 EDIT_WINDOW_EXPIRED; soft delete leaves a frame', async () => {
    const own = await insertPost(ctx, aliceAuthorId, { title: '元のタイトル', body: '元の本文' });
    const edited = await api(alice, 'PATCH', `/community/posts/${own}`, { body: '直した本文' });
    expect(edited.statusCode).toBe(200);
    expect(edited.json()).toMatchObject({ body: '直した本文', title: '元のタイトル' });
    expect(edited.json().edited_at).not.toBeNull();
    const revisions = await ctx.serviceClient.from('post_revisions').select('title, body').eq('post_id', own);
    expect(revisions.data).toEqual([{ title: '元のタイトル', body: '元の本文' }]);

    // Someone else's post: 404 (not 403), and unknown / prediction keys are 422.
    expect((await api(bob, 'PATCH', `/community/posts/${own}`, { body: 'x' })).statusCode).toBe(404);
    expect((await api(alice, 'PATCH', `/community/posts/${own}`, { direction: 'UP' })).statusCode).toBe(422);

    const old = await insertPost(ctx, aliceAuthorId, {
      created_at: new Date(Date.now() - 16 * 60 * 1000).toISOString(),
    });
    const expired = await api(alice, 'PATCH', `/community/posts/${old}`, { body: '遅い編集' });
    expect(expired.statusCode).toBe(403);
    expect(expired.json().error.reason).toBe('EDIT_WINDOW_EXPIRED');

    expect((await api(bob, 'DELETE', `/community/posts/${own}`)).statusCode).toBe(404);
    expect((await api(alice, 'DELETE', `/community/posts/${own}`)).statusCode).toBe(204);
    const detail = await api(bob, 'GET', `/community/posts/${own}`);
    expect(detail.json()).toMatchObject({ id: own, state: 'DELETED_BY_AUTHOR' });
    expect(detail.json().body).toBeUndefined();
    const row = await ctx.serviceClient.from('posts').select('status, deleted_at').eq('id', own).single();
    expect(row.data?.status).toBe('deleted_by_author');
    expect(row.data?.deleted_at).not.toBeNull();
  });
});

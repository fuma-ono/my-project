import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { EURUSD_FX_PAIR_ID, USDJPY_FX_PAIR_ID, insertEvent } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

// restrict_violation (SQLSTATE 23001): the immutability trigger of post_predictions.
const RESTRICT_VIOLATION = '23001';
const BOJ_INDICATOR_ID = '10000000-0000-0000-0000-000000000005';

/**
 * B4: prediction creation against a real local Supabase (CI db-and-integration only; the sandbox has no Docker).
 * Same-transaction insert, deadline / EXACT / released rejections (only the prediction part), uniqueness (409),
 * UPDATE / DELETE rejected by the trigger, the prediction surviving a soft delete, and no price keys.
 * Test users are not deleted (the append-only trigger refuses the cascade; the CI database is disposable).
 */
describe.skipIf(!integration)('community: predictions', () => {
  let ctx: IntegrationContext;

  async function api(user: TestUser, method: 'GET' | 'POST' | 'PATCH' | 'DELETE', url: string, payload?: object) {
    return ctx.app.inject({
      method,
      url: `/api/v1${url}`,
      headers: { authorization: `Bearer ${user.accessToken}` },
      ...(payload === undefined ? {} : { payload }),
    });
  }

  /** A user who accepted the terms (so a community_authors row exists). */
  async function writer(): Promise<{ user: TestUser; authorId: string }> {
    const user = await createTestUser(ctx);
    const accepted = await api(user, 'POST', '/community/terms/accept', { version: 1 });
    expect(accepted.statusCode).toBe(200);
    return { user, authorId: accepted.json<{ id: string }>().id };
  }

  async function eventReleasingIn(minutes: number, precision = 'EXACT'): Promise<string> {
    const result = await ctx.serviceClient
      .from('economic_events')
      .insert({
        indicator_id: BOJ_INDICATOR_ID,
        provider: 'integration-test',
        provider_event_id: `prediction-${randomUUID()}`,
        release_datetime: new Date(Date.now() + minutes * 60_000).toISOString(),
        release_datetime_precision: precision,
        importance: 'HIGH',
        status: 'SCHEDULED',
      })
      .select('id')
      .single();
    if (result.error || result.data === null) throw new Error(result.error?.message ?? 'no event');
    return result.data.id;
  }

  // B5 の内容フィルタは、同じ作者の直近の投稿と同じ title・body を FILTER_DUPLICATE(422)で拒否する。
  // 呼び出しごとに title を一意にして、重複拒否ではなく各テストの検証対象(409・429 など)に届くようにする。
  let titleCounter = 0;
  const predictionBody = (eventId: string, extra: Record<string, unknown> = {}) => ({
    title: `ドル円の予想 その${++titleCounter}`,
    body: '本文',
    fx_pair_id: USDJPY_FX_PAIR_ID,
    event_id: eventId,
    prediction: { direction: 'UP', window_minutes: 30 },
    ...extra,
  });

  beforeAll(() => {
    ctx = buildIntegrationContext(integration!, { env: { COMMUNITY_PREDICTIONS_ENABLED: true } });
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('creates the post and the prediction together (201), UNVERIFIED, no price keys; the row has no price column', async () => {
    const { user, authorId } = await writer();
    const eventId = await insertEvent(ctx);
    const created = await api(user, 'POST', '/community/posts', predictionBody(eventId));
    expect(created.statusCode).toBe(201);
    const post = created.json<{ id: string; kind: string; prediction: Record<string, unknown> }>();
    expect(post.kind).toBe('PREDICTION');
    expect(post.prediction).toEqual({ direction: 'UP', window_minutes: 30, status: 'UNVERIFIED' });
    expect(JSON.stringify(post).replace('"focus_price_band":null', '')).not.toMatch(/price|pips|chart|accuracy/i);

    const row = await ctx.serviceClient.from('post_predictions').select('*').eq('post_id', post.id).single();
    expect(row.error).toBeNull();
    expect(row.data).toMatchObject({
      author_id: authorId,
      event_id: eventId,
      fx_pair_id: USDJPY_FX_PAIR_ID,
      window_minutes: 30,
      direction: 'UP',
    });
    expect(Object.keys(row.data as object).filter((key) => /price|pips|result|status/.test(key))).toEqual([]);
    // created_at comes from the DB clock (the client cannot set it).
    expect(Math.abs(Date.parse((row.data as { created_at: string }).created_at) - Date.now())).toBeLessThan(60_000);
  });

  it('a duplicate (author, event, pair, window) is 409 PREDICTION_ALREADY_EXISTS and leaves no extra post', async () => {
    const { user, authorId } = await writer();
    const eventId = await insertEvent(ctx);
    const first = await api(user, 'POST', '/community/posts', predictionBody(eventId));
    expect(first.statusCode).toBe(201);
    // Move the first post out of the 60 s cooldown (the cooldown is checked before the insert).
    await ctx.serviceClient
      .from('posts')
      .update({ created_at: new Date(Date.now() - 10 * 60_000).toISOString() })
      .eq('id', first.json<{ id: string }>().id);

    const second = await api(user, 'POST', '/community/posts', predictionBody(eventId, { title: '二つ目' }));
    expect(second.statusCode).toBe(409);
    expect(second.json().error).toMatchObject({ code: 'CONFLICT', reason: 'PREDICTION_ALREADY_EXISTS' });
    const posts = await ctx.serviceClient.from('posts').select('id').eq('author_id', authorId);
    expect(posts.data).toHaveLength(1); // same transaction: the failed prediction rolled the post back

    // A different window for the same event and pair is a different prediction.
    await ctx.serviceClient
      .from('posts')
      .update({ created_at: new Date(Date.now() - 20 * 60_000).toISOString() })
      .eq('author_id', authorId);
    const other = await api(
      user,
      'POST',
      '/community/posts',
      predictionBody(eventId, { prediction: { direction: 'DOWN', window_minutes: 60 } }),
    );
    expect(other.statusCode).toBe(201);
  });

  it('rejects the prediction part after the deadline, at the deadline, after release and for a non-EXACT event', async () => {
    const { user, authorId } = await writer();
    const cases: [string, string, string][] = [
      ['10 minutes before the release', await eventReleasingIn(10), 'PREDICTION_DEADLINE_PASSED'],
      ['already released', await eventReleasingIn(-60), 'PREDICTION_DEADLINE_PASSED'],
      ['DATE_ONLY', await eventReleasingIn(600, 'DATE_ONLY'), 'PREDICTION_EVENT_NOT_EXACT'],
      ['APPROXIMATE', await eventReleasingIn(600, 'APPROXIMATE'), 'PREDICTION_EVENT_NOT_EXACT'],
    ];
    for (const [name, eventId, reason] of cases) {
      const response = await api(user, 'POST', '/community/posts', predictionBody(eventId));
      expect(response.statusCode, name).toBe(422);
      expect(response.json().error.reason, name).toBe(reason);
    }
    const posts = await ctx.serviceClient.from('posts').select('id').eq('author_id', authorId);
    expect(posts.data).toEqual([]);

    // The same event is still fine for an analysis post (only the prediction part is refused).
    const analysis = await api(user, 'POST', '/community/posts', {
      title: '分析',
      body: '本文',
      fx_pair_id: USDJPY_FX_PAIR_ID,
      event_id: cases[0]![1],
    });
    expect(analysis.statusCode).toBe(201);
    expect(analysis.json().prediction).toBeNull();
  });

  it('accepts a prediction well before the deadline (release in 60 minutes)', async () => {
    const { user } = await writer();
    const response = await api(user, 'POST', '/community/posts', predictionBody(await eventReleasingIn(60)));
    expect(response.statusCode).toBe(201);
  });

  it('refuses UPDATE and DELETE of the prediction (trigger), and it survives a soft delete of the post', async () => {
    const { user } = await writer();
    const eventId = await insertEvent(ctx);
    const created = await api(user, 'POST', '/community/posts', predictionBody(eventId));
    expect(created.statusCode).toBe(201);
    const postId = created.json<{ id: string }>().id;

    const update = await ctx.serviceClient.from('post_predictions').update({ direction: 'DOWN' }).eq('post_id', postId);
    expect(update.error?.code).toBe(RESTRICT_VIOLATION);
    const remove = await ctx.serviceClient.from('post_predictions').delete().eq('post_id', postId);
    expect(remove.error?.code).toBe(RESTRICT_VIOLATION);

    expect((await api(user, 'DELETE', `/community/posts/${postId}`)).statusCode).toBe(204);
    const kept = await ctx.serviceClient
      .from('post_predictions')
      .select('direction, window_minutes')
      .eq('post_id', postId);
    expect(kept.data).toEqual([{ direction: 'UP', window_minutes: 30 }]);

    // The prediction fields cannot be edited through the API either.
    const second = await writer();
    const secondPost = await api(second.user, 'POST', '/community/posts', predictionBody(eventId));
    const patched = await api(second.user, 'PATCH', `/community/posts/${secondPost.json<{ id: string }>().id}`, {
      prediction: { direction: 'DOWN', window_minutes: 15 },
    });
    expect(patched.statusCode).toBe(422);
  });

  it('limits predictions to 3 per day per author (429 RATE_LIMITED, PREDICTION_DAILY_LIMIT)', async () => {
    const { user, authorId } = await writer();
    const windows = [15, 30, 60];
    for (const window_minutes of windows) {
      const response = await api(
        user,
        'POST',
        '/community/posts',
        predictionBody(await insertEvent(ctx), { prediction: { direction: 'UP', window_minutes } }),
      );
      expect(response.statusCode).toBe(201);
      await ctx.serviceClient
        .from('posts')
        .update({ created_at: new Date(Date.now() - 10 * 60_000).toISOString() })
        .eq('author_id', authorId);
    }
    const fourth = await api(
      user,
      'POST',
      '/community/posts',
      predictionBody(await insertEvent(ctx), { fx_pair_id: EURUSD_FX_PAIR_ID }),
    );
    expect(fourth.statusCode).toBe(429);
    expect(fourth.json().error.reason).toBe('PREDICTION_DAILY_LIMIT');
  });
});

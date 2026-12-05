import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { USDJPY_FX_PAIR_ID, insertAuthor, insertPost } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  deleteTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();
const BOJ_INDICATOR_ID = '10000000-0000-0000-0000-000000000005';

/**
 * B9: GET /community/filters/pairs, /filters/events?scope=with_posts, /predictable-events (fictional data).
 * The DB is shared, so only the rows inserted here (by id) are asserted. Runs in CI after G1 approval.
 */
describe.skipIf(!integration)('community filters and predictable events', () => {
  let ctx: IntegrationContext;
  let user: TestUser;
  let headers: { authorization: string };
  const eventIds: string[] = [];
  const postIds: string[] = [];
  let authorId: string;
  let okEvent: string;
  let pastDeadlineEvent: string;
  let dateOnlyEvent: string;
  let releasedEvent: string;

  async function addEvent(minutesFromNow: number, precision: string, status: string): Promise<string> {
    const result = await ctx.serviceClient
      .from('economic_events')
      .insert({
        indicator_id: BOJ_INDICATOR_ID,
        provider: 'integration-test',
        provider_event_id: `b9-${randomUUID()}`,
        release_datetime: new Date(Date.now() + minutesFromNow * 60_000).toISOString(),
        release_datetime_precision: precision,
        importance: 'HIGH',
        status,
      })
      .select('id')
      .single();
    if (result.error || !result.data) throw new Error(`insert event: ${result.error?.message}`);
    eventIds.push(result.data.id as string);
    return result.data.id as string;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    user = await createTestUser(ctx);
    headers = { authorization: `Bearer ${user.accessToken}` };
    authorId = await insertAuthor(ctx, user.id);
    okEvent = await addEvent(120, 'EXACT', 'SCHEDULED');
    pastDeadlineEvent = await addEvent(10, 'EXACT', 'SCHEDULED');
    dateOnlyEvent = await addEvent(180, 'DATE_ONLY', 'SCHEDULED');
    releasedEvent = await addEvent(190, 'EXACT', 'RELEASED');
    postIds.push(await insertPost(ctx, authorId, { event_id: okEvent, fx_pair_id: USDJPY_FX_PAIR_ID }));
    postIds.push(await insertPost(ctx, authorId, { event_id: okEvent }));
    postIds.push(await insertPost(ctx, authorId, { event_id: dateOnlyEvent, status: 'held' }));
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.serviceClient.from('posts').delete().in('id', postIds);
    await ctx.serviceClient.from('economic_events').delete().in('id', eventIds);
    if (user) await deleteTestUser(ctx, user.id);
    await ctx.app.close();
  });

  it('401s without a token', async () => {
    const urls = [
      '/community/filters/pairs',
      '/community/filters/events?scope=with_posts',
      '/community/predictable-events',
    ];
    for (const url of urls) {
      expect((await ctx.app.inject({ method: 'GET', url: `/api/v1${url}` })).statusCode).toBe(401);
    }
  });

  it('pairs: the active fx_pairs, same as the fx_pairs table', async () => {
    const response = await ctx.app.inject({ method: 'GET', url: '/api/v1/community/filters/pairs', headers });
    expect(response.statusCode).toBe(200);
    const items: { fx_pair_id: string; symbol: string }[] = response.json().items;
    const active = await ctx.serviceClient.from('fx_pairs').select('id').eq('is_active', true);
    expect(items.map((item) => item.fx_pair_id).sort()).toEqual(
      (active.data ?? []).map((row) => row.id as string).sort(),
    );
  });

  it('with_posts: lists the event with 2 published posts, not the one with only a held post', async () => {
    const response = await ctx.app.inject({
      method: 'GET',
      url: '/api/v1/community/filters/events?scope=with_posts',
      headers,
    });
    expect(response.statusCode).toBe(200);
    const items: { event_id: string; post_count: number; date: string }[] = response.json().items;
    const mine = items.find((item) => item.event_id === okEvent);
    expect(mine?.post_count).toBe(2);
    expect(mine?.date).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(items.some((item) => item.event_id === dateOnlyEvent)).toBe(false);
  });

  it('predictable-events: EXACT + SCHEDULED + before the deadline only', async () => {
    const response = await ctx.app.inject({ method: 'GET', url: '/api/v1/community/predictable-events', headers });
    expect(response.statusCode).toBe(200);
    const body = response.json();
    expect(body.prediction_deadline_minutes).toBe(15);
    const ids: string[] = body.items.map((item: { id: string }) => item.id);
    expect(ids).toContain(okEvent);
    for (const excluded of [pastDeadlineEvent, dateOnlyEvent, releasedEvent]) expect(ids).not.toContain(excluded);
    const mine = body.items.find((item: { id: string }) => item.id === okEvent);
    expect(mine.window_minutes).toEqual([15, 30, 60]);
    // Every returned event has at least one usable pair.
    for (const item of body.items as { fx_pairs: unknown[] }[]) expect(item.fx_pairs.length).toBeGreaterThan(0);
  });
});

/**
 * The list (B9) and the acceptance (B4) share one deadline X (COMMUNITY_PREDICTION_DEADLINE_MINUTES = 30 here):
 * an event 20 minutes before its release is not listed and a prediction on it is rejected.
 * Needs a real DB, so it cannot run without one (skipped when the integration env is absent; CI only).
 */
describe.skipIf(!integration)('community: predictable-events list and prediction acceptance agree (X = 30)', () => {
  let ctx: IntegrationContext;
  let user: TestUser;
  const eventIds: string[] = [];

  async function addEvent(minutesFromNow: number): Promise<string> {
    const result = await ctx.serviceClient
      .from('economic_events')
      .insert({
        indicator_id: BOJ_INDICATOR_ID,
        provider: 'integration-test',
        provider_event_id: `b9-x30-${randomUUID()}`,
        release_datetime: new Date(Date.now() + minutesFromNow * 60_000).toISOString(),
        release_datetime_precision: 'EXACT',
        importance: 'HIGH',
        status: 'SCHEDULED',
      })
      .select('id')
      .single();
    if (result.error || !result.data) throw new Error(`insert event: ${result.error?.message}`);
    eventIds.push(result.data.id as string);
    return result.data.id as string;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, {
      env: { COMMUNITY_PREDICTIONS_ENABLED: true, COMMUNITY_PREDICTION_DEADLINE_MINUTES: 30 },
    });
    user = await createTestUser(ctx);
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.serviceClient.from('economic_events').delete().in('id', eventIds);
    await ctx.app.close();
  });

  it('an event 20 minutes before its release is not listed and a prediction on it is 422 PREDICTION_DEADLINE_PASSED', async () => {
    const headers = { authorization: `Bearer ${user.accessToken}` };
    const accepted = await ctx.app.inject({
      method: 'POST',
      url: '/api/v1/community/terms/accept',
      headers,
      payload: { version: 1 },
    });
    expect(accepted.statusCode).toBe(200);
    const tooLate = await addEvent(20);
    const open = await addEvent(120);

    const list = await ctx.app.inject({ method: 'GET', url: '/api/v1/community/predictable-events', headers });
    expect(list.statusCode).toBe(200);
    expect(list.json().prediction_deadline_minutes).toBe(30);
    const ids: string[] = list.json().items.map((item: { id: string }) => item.id);
    expect(ids).not.toContain(tooLate);

    const post = (eventId: string) =>
      ctx.app.inject({
        method: 'POST',
        url: '/api/v1/community/posts',
        headers,
        payload: {
          title: 'ドル円の予想',
          body: '本文',
          fx_pair_id: USDJPY_FX_PAIR_ID,
          event_id: eventId,
          prediction: { direction: 'UP', window_minutes: 30 },
        },
      });
    const rejected = await post(tooLate);
    expect(rejected.statusCode).toBe(422);
    expect(rejected.json().error.reason).toBe('PREDICTION_DEADLINE_PASSED');
    // An event 120 minutes ahead is still accepted.
    expect((await post(open)).statusCode).toBe(201);
  });
});

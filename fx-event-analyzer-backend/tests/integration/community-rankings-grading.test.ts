import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { settlePredictions } from '../../src/services/communitySettlement.js';
import { USDJPY_FX_PAIR_ID, insertAuthor, insertPost } from './communityFixtures.js';
import { buildIntegrationContext, createTestUser, loadIntegrationEnv, type IntegrationContext } from './setup.js';

const integration = loadIntegrationEnv();

const BOJ_INDICATOR_ID = '10000000-0000-0000-0000-000000000005';
const RESTRICT_VIOLATION = '23001';
const ALL_ON = { predictionsEnabled: true, gradingEnabled: true, priceFeaturesEnabled: true };
const DAY = 86_400_000;

/**
 * Rankings and prediction results against the real schema (migration 20261230000001): the ranking_* SQL functions, the
 * prediction_gradings table (RLS, immutable rows) and the idempotent settlement. Authors and posts are fresh per run
 * (other test files share the database), so every assertion looks at this file's own ids. Test users are not deleted
 * (predictions reject the cascade, like community-prediction-immutability.test.ts; CI's database is disposable).
 */
describe.skipIf(!integration)('community: rankings and prediction grading (DB)', () => {
  let ctx: IntegrationContext;
  let authorA: string;
  let authorB: string;
  let eventId: string;
  let upPost: string;
  let downPost: string;
  let futurePost: string;
  let futureEventId: string;

  async function insertEvent(release: string, status: 'RELEASED' | 'SCHEDULED', precision = 'EXACT'): Promise<string> {
    const result = await ctx.serviceClient
      .from('economic_events')
      .insert({
        indicator_id: BOJ_INDICATOR_ID,
        provider: 'integration-test',
        provider_event_id: `rank-${randomUUID()}`,
        release_datetime: release,
        release_datetime_precision: precision,
        importance: 'HIGH',
        status,
      })
      .select('id')
      .single();
    if (result.error) throw result.error;
    return (result.data).id;
  }

  async function insertPrediction(post: string, author: string, event: string, direction: 'UP' | 'DOWN', window = 15) {
    const result = await ctx.serviceClient.from('post_predictions').insert({
      post_id: post,
      author_id: author,
      event_id: event,
      fx_pair_id: USDJPY_FX_PAIR_ID,
      window_minutes: window,
      direction,
    });
    if (result.error) throw result.error;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    authorA = await insertAuthor(ctx, (await createTestUser(ctx)).id);
    authorB = await insertAuthor(ctx, (await createTestUser(ctx)).id);

    const now = Date.now();
    // A: published posts in three consecutive weeks (+ likes), one hidden post that must not count. B: one liked post.
    await insertPost(ctx, authorA, { like_count: 3, created_at: new Date(now).toISOString() });
    await insertPost(ctx, authorA, { like_count: 2, created_at: new Date(now - 7 * DAY).toISOString() });
    await insertPost(ctx, authorA, { like_count: 0, created_at: new Date(now - 14 * DAY).toISOString() });
    await insertPost(ctx, authorA, { like_count: 50, status: 'hidden' });
    await insertPost(ctx, authorB, { like_count: 1 });

    eventId = await insertEvent('2020-01-10T03:00:00Z', 'RELEASED');
    futureEventId = await insertEvent('2099-01-10T03:00:00Z', 'SCHEDULED');
    upPost = await insertPost(ctx, authorA, { kind: 'PREDICTION', fx_pair_id: USDJPY_FX_PAIR_ID, event_id: eventId });
    await insertPrediction(upPost, authorA, eventId, 'UP');
    downPost = await insertPost(ctx, authorB, { kind: 'PREDICTION', fx_pair_id: USDJPY_FX_PAIR_ID, event_id: eventId });
    await insertPrediction(downPost, authorB, eventId, 'DOWN');
    futurePost = await insertPost(ctx, authorA, {
      kind: 'PREDICTION',
      fx_pair_id: USDJPY_FX_PAIR_ID,
      event_id: futureEventId,
    });
    await insertPrediction(futurePost, authorA, futureEventId, 'UP');
  }, 60_000);

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('ranking_popularity_candidates sums likes of published posts only', async () => {
    const { data, error } = await ctx.serviceClient.rpc('ranking_popularity_candidates', { p_limit: 500 });
    expect(error).toBeNull();
    const rows = data as { author_id: string; post_count: number; like_total: number }[];
    const a = rows.find((r) => r.author_id === authorA);
    const b = rows.find((r) => r.author_id === authorB);
    expect(Number(a?.like_total)).toBe(5);
    expect(Number(a?.post_count)).toBe(5); // 3 dated posts + 2 prediction posts; the hidden one is excluded
    expect(Number(b?.like_total)).toBe(1);
  });

  it('ranking_active_weeks lists distinct weeks of published posts', async () => {
    const since = new Date(Date.now() - 60 * DAY).toISOString();
    const { data, error } = await ctx.serviceClient.rpc('ranking_active_weeks', { p_since: since });
    expect(error).toBeNull();
    const weeks = (data as { author_id: string; week_start: string }[]).filter((r) => r.author_id === authorA);
    expect(new Set(weeks.map((w) => w.week_start)).size).toBe(3);
    expect(weeks.length).toBe(3);
  });

  it('prediction_ungraded returns only released, EXACT predictions whose window is over', async () => {
    const { data, error } = await ctx.serviceClient.rpc('prediction_ungraded', {
      p_now: new Date().toISOString(),
      p_limit: 1000,
    });
    expect(error).toBeNull();
    const ids = (data as { post_id: string }[]).map((r) => r.post_id);
    expect(ids).toContain(upPost);
    expect(ids).toContain(downPost);
    expect(ids).not.toContain(futurePost);
  });

  it('settlement does not guess without stored price data, then grades once data exists, and is idempotent', async () => {
    const before = await settlePredictions(ctx.serviceClient, ALL_ON);
    expect(before.status).toBe('OK');
    const none = await ctx.serviceClient
      .from('prediction_gradings')
      .select('post_id')
      .in('post_id', [upPost, downPost]);
    expect(none.data).toHaveLength(0);

    const reaction = await ctx.serviceClient.from('event_price_reactions').insert({
      event_id: eventId,
      fx_pair_id: USDJPY_FX_PAIR_ID,
      timeframe: '15m',
      pre_release_price: 150,
      post_release_price: 150.05,
      movement: 0.05,
      pips: 5,
      data_status: 'AVAILABLE',
      calculated_at: new Date().toISOString(),
    });
    expect(reaction.error).toBeNull();

    await settlePredictions(ctx.serviceClient, ALL_ON);
    const rows = await ctx.serviceClient
      .from('prediction_gradings')
      .select('post_id, outcome, author_id, direction, window_minutes, event_release_at')
      .in('post_id', [upPost, downPost]);
    const byPost = new Map((rows.data as { post_id: string; outcome: string }[]).map((r) => [r.post_id, r]));
    expect(byPost.get(upPost)).toMatchObject({
      outcome: 'HIT',
      author_id: authorA,
      direction: 'UP',
      window_minutes: 15,
    });
    expect(byPost.get(downPost)).toMatchObject({ outcome: 'MISS', author_id: authorB });

    // A second run changes nothing (and does not touch the future prediction).
    const again = await settlePredictions(ctx.serviceClient, ALL_ON);
    expect(again.graded).toBe(0);
    const count = await ctx.serviceClient
      .from('prediction_gradings')
      .select('post_id')
      .in('post_id', [upPost, downPost, futurePost]);
    expect(count.data).toHaveLength(2);
  }, 60_000);

  it('prediction_grade_insert is a no-op for an existing result', async () => {
    const { data, error } = await ctx.serviceClient.rpc('prediction_grade_insert', {
      p_post_id: upPost,
      p_outcome: 'MISS',
    });
    expect(error).toBeNull();
    expect(data).toBe(false);
    const row = await ctx.serviceClient.from('prediction_gradings').select('outcome').eq('post_id', upPost).single();
    expect(row.data).toEqual({ outcome: 'HIT' });
  });

  it('results are immutable (UPDATE is rejected)', async () => {
    const update = await ctx.serviceClient
      .from('prediction_gradings')
      .update({ outcome: 'MISS' })
      .eq('post_id', upPost);
    expect(update.error?.code).toBe(RESTRICT_VIOLATION);
  });

  it('ranking_author_accuracy and ranking_accuracy count the stored results', async () => {
    const one = await ctx.serviceClient.rpc('ranking_author_accuracy', { p_author_id: authorA });
    expect(one.error).toBeNull();
    expect((one.data as { hits: number; misses: number }[])[0]).toMatchObject({ hits: 1, misses: 0 });
    const all = await ctx.serviceClient.rpc('ranking_accuracy', { p_min_graded: 1, p_limit: 500 });
    expect(all.error).toBeNull();
    const rows = all.data as { author_id: string; hits: number; misses: number }[];
    expect(rows.find((r) => r.author_id === authorB)).toMatchObject({ hits: 0, misses: 1 });
    // A minimum above what A has hides A.
    const strict = await ctx.serviceClient.rpc('ranking_accuracy', { p_min_graded: 5, p_limit: 500 });
    expect((strict.data as { author_id: string }[]).some((r) => r.author_id === authorA)).toBe(false);
  });

  it('the new table and functions are closed to anon / authenticated', async () => {
    const user = await createTestUser(ctx);
    const { createClient } = await import('@supabase/supabase-js');
    const opts = { auth: { autoRefreshToken: false, persistSession: false } };
    const anon = createClient(ctx.supabaseUrl, ctx.anonKey, opts);
    const authed = createClient(ctx.supabaseUrl, ctx.anonKey, {
      ...opts,
      global: { headers: { Authorization: `Bearer ${user.accessToken}` } },
    });
    for (const client of [anon, authed]) {
      const read = await client.from('prediction_gradings').select('post_id').limit(1);
      expect(read.error).not.toBeNull();
      const write = await client.from('prediction_gradings').insert({ post_id: upPost, outcome: 'HIT' });
      expect(write.error).not.toBeNull();
      const rpc = await client.rpc('ranking_popularity_candidates', { p_limit: 5 });
      expect(rpc.error).not.toBeNull();
      const grade = await client.rpc('prediction_grade_insert', { p_post_id: downPost, p_outcome: 'HIT' });
      expect(grade.error).not.toBeNull();
    }
    const still = await ctx.serviceClient
      .from('prediction_gradings')
      .select('outcome')
      .eq('post_id', downPost)
      .single();
    expect(still.data).toEqual({ outcome: 'MISS' });
  });
});

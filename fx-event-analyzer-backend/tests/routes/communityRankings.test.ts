/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-call -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import * as postsRepo from '../../src/repositories/communityPostsRepository.js';
import * as rankRepo from '../../src/repositories/communityRankingsRepository.js';
import * as eventsRepo from '../../src/repositories/eventsRepository.js';
import * as historicalRepo from '../../src/repositories/historicalRepository.js';
import {
  authorRow,
  COMMUNITY_AUTHOR_ID,
  EVENT_ID,
  FX_PAIR_ID,
  OTHER_AUTHOR_ID,
  POST_ID,
  postRow,
} from '../helpers/communityFixtures.js';

const TOKEN = 'eyJ.community-rankings.sig';

vi.mock('../../src/auth/jwt.js', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../../src/auth/jwt.js')>();
  return {
    ...actual,
    verifySupabaseJwt: vi.fn((token: string | undefined) =>
      Promise.resolve(
        token === TOKEN
          ? {
              ok: true,
              payload: { sub: '11111111-2222-3333-4444-555555555555', email: 'a@example.com', exp: 9_999_999_999 },
            }
          : { ok: false, reason: token ? 'invalid' : 'missing' },
      ),
    ),
  };
});
vi.mock('../../src/repositories/communityPostsRepository.js');
vi.mock('../../src/repositories/communityModerationRepository.js');
vi.mock('../../src/repositories/eventsRepository.js');
vi.mock('../../src/repositories/historicalRepository.js');
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve('open'),
  changeWriteMode: () => Promise.resolve(null),
}));
vi.mock('../../src/repositories/communityRankingsRepository.js', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../../src/repositories/communityRankingsRepository.js')>();
  return {
    ...Object.fromEntries(Object.keys(actual).map((k) => [k, vi.fn()])),
    isMissingDbObject: actual.isMissingDbObject,
  };
});

beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
  vi.useRealTimers();
});

async function get(url: string, envOverrides: Record<string, string> = {}) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      ...envOverrides,
    }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app.inject({ method: 'GET', url: `/api/v1${url}`, headers: { authorization: `Bearer ${TOKEN}` } });
}

const posts = vi.mocked(postsRepo);
const rank = vi.mocked(rankRepo);
const events = vi.mocked(eventsRepo);
const historical = vi.mocked(historicalRepo);

const NOW = new Date('2026-12-30T03:00:00Z');
const PRICES_ON = { PRICE_FEATURES_ENABLED: 'true' };
const GRADING_ON = { COMMUNITY_PREDICTIONS_ENABLED: 'true', COMMUNITY_GRADING_ENABLED: 'true' };

beforeEach(() => {
  vi.resetAllMocks();
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  posts.getAuthorByUserId.mockResolvedValue(authorRow());
  posts.listBlockedAuthorIds.mockResolvedValue([]);
  rank.createFollowerCountSource.mockReturnValue({
    countsFor: () => Promise.resolve({ available: false, counts: new Map() }),
  });
});

const a = (id: string, name: string) => ({ id, handle: null, display_name: name });

describe('GET /community/rankings', () => {
  it('popularity: likes + followers, marks me, reports follower data PREPARING when the follow view is missing', async () => {
    rank.listPopularityCandidates.mockResolvedValue([
      { ...a(COMMUNITY_AUTHOR_ID, '自分'), post_count: 2, like_total: 7 },
      { ...a(OTHER_AUTHOR_ID, '他人'), post_count: 1, like_total: 3 },
    ]);
    const res = await get('/community/rankings?type=popularity');
    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body).toMatchObject({ type: 'popularity', status: 'READY', follower_data: 'PREPARING' });
    expect(body.items[0]).toMatchObject({
      rank: 1,
      is_me: true,
      metrics: { score: 7, like_total: 7, follower_count: 0 },
    });
    expect(body.items[1]).toMatchObject({ rank: 2, is_me: false });
  });

  it('popularity: adds followers from the follower source when it is available', async () => {
    rank.listPopularityCandidates.mockResolvedValue([
      { ...a(COMMUNITY_AUTHOR_ID, '自分'), post_count: 2, like_total: 7 },
      { ...a(OTHER_AUTHOR_ID, '他人'), post_count: 1, like_total: 3 },
    ]);
    rank.createFollowerCountSource.mockReturnValue({
      countsFor: () => Promise.resolve({ available: true, counts: new Map([[OTHER_AUTHOR_ID, 10]]) }),
    });
    const body = (await get('/community/rankings')).json();
    expect(body.follower_data).toBe('AVAILABLE');
    expect(body.items[0]).toMatchObject({
      author: { id: OTHER_AUTHOR_ID },
      metrics: { score: 13, follower_count: 10 },
    });
  });

  it('excludes authors the viewer blocked', async () => {
    posts.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    rank.listPopularityCandidates.mockResolvedValue([
      { ...a(COMMUNITY_AUTHOR_ID, '自分'), post_count: 1, like_total: 1 },
      { ...a(OTHER_AUTHOR_ID, '他人'), post_count: 1, like_total: 9 },
    ]);
    const body = (await get('/community/rankings')).json();
    expect(body.items.map((i: { author: { id: string } }) => i.author.id)).toEqual([COMMUNITY_AUTHOR_ID]);
  });

  it('is EMPTY (not PREPARING) when nobody has posted', async () => {
    rank.listPopularityCandidates.mockResolvedValue([]);
    expect((await get('/community/rankings')).json()).toMatchObject({ status: 'EMPTY', items: [] });
  });

  it('streak: consecutive weeks from the post history', async () => {
    rank.listActiveWeeks.mockResolvedValue([
      { ...a(COMMUNITY_AUTHOR_ID, '自分'), week_start: '2026-12-28' },
      { ...a(COMMUNITY_AUTHOR_ID, '自分'), week_start: '2026-12-21' },
      { ...a(OTHER_AUTHOR_ID, '他人'), week_start: '2026-12-21' },
    ]);
    const body = (await get('/community/rankings?type=streak')).json();
    expect(body.items[0]).toMatchObject({ rank: 1, is_me: true, metrics: { current_streak: 2, active_weeks: 2 } });
    expect(body.items[1].metrics.current_streak).toBe(1);
  });

  it('accuracy: PREPARING / PREDICTIONS_OFF while predictions are off (the default), and nothing is read', async () => {
    const res = await get('/community/rankings?type=accuracy');
    expect(res.json()).toMatchObject({ status: 'PREPARING', reason: 'PREDICTIONS_OFF', items: [], min_graded: 5 });
    expect(rank.listAccuracyCandidates).not.toHaveBeenCalled();
  });

  it('accuracy: PREPARING / GRADING_OFF while grading is off', async () => {
    const res = await get('/community/rankings?type=accuracy', { COMMUNITY_PREDICTIONS_ENABLED: 'true' });
    expect(res.json()).toMatchObject({ status: 'PREPARING', reason: 'GRADING_OFF' });
    expect(rank.listAccuracyCandidates).not.toHaveBeenCalled();
  });

  it('accuracy: ranks by hit rate when enabled', async () => {
    rank.listAccuracyCandidates.mockResolvedValue([
      { ...a(OTHER_AUTHOR_ID, '他人'), hits: 6, misses: 2, draws: 1 },
      { ...a(COMMUNITY_AUTHOR_ID, '自分'), hits: 5, misses: 0, draws: 0 },
    ]);
    const body = (await get('/community/rankings?type=accuracy', GRADING_ON)).json();
    expect(body.status).toBe('READY');
    expect(body.items[0]).toMatchObject({ rank: 1, is_me: true, metrics: { hit_rate: 100, graded: 5 } });
    expect(body.items[1].metrics).toMatchObject({ hit_rate: 75, graded: 8, draws: 1 });
  });

  it('PREPARING / DATA_NOT_READY when the migration is not applied yet (missing function), never a 500', async () => {
    rank.listPopularityCandidates.mockRejectedValue({ code: 'PGRST202', message: 'no function' });
    expect((await get('/community/rankings')).json()).toMatchObject({ status: 'PREPARING', reason: 'DATA_NOT_READY' });
  });

  it('PREPARING / FEATURE_OFF when the server switch is off', async () => {
    const res = await get('/community/rankings', { COMMUNITY_RANKINGS_ENABLED: 'false' });
    expect(res.json()).toMatchObject({ status: 'PREPARING', reason: 'FEATURE_OFF' });
    expect(rank.listPopularityCandidates).not.toHaveBeenCalled();
  });

  it('every ranking row carries the author bio (null when the author has none); the profile reads it from the author row', async () => {
    rank.listPopularityCandidates.mockResolvedValue([
      { ...a(COMMUNITY_AUTHOR_ID, '自分'), post_count: 2, like_total: 7 },
      { ...a(OTHER_AUTHOR_ID, '他人'), post_count: 1, like_total: 3 },
    ]);
    posts.getAuthorBios.mockResolvedValue(new Map([[COMMUNITY_AUTHOR_ID, '雇用統計が得意']]));
    const body = (await get('/community/rankings?type=popularity')).json();
    expect(body.items[0].author).toEqual({
      id: COMMUNITY_AUTHOR_ID,
      handle: null,
      display_name: '自分',
      bio: '雇用統計が得意',
    });
    expect(body.items[1].author.bio).toBeNull();
    expect(posts.getAuthorBios).toHaveBeenCalledWith(expect.anything(), [COMMUNITY_AUTHOR_ID, OTHER_AUTHOR_ID]);

    rank.listActiveWeeks.mockResolvedValue([]);
    posts.getAuthorBios.mockClear();
    expect((await get('/community/rankings?type=streak')).statusCode).toBe(200);
    expect(posts.getAuthorBios).toHaveBeenCalledTimes(1);
  });

  it('rejects unknown query values with 422', async () => {
    expect((await get('/community/rankings?type=nope')).statusCode).toBe(422);
    expect((await get('/community/rankings?limit=500')).statusCode).toBe(422);
  });
});

describe('GET /community/authors/:id/profile', () => {
  beforeEach(() => {
    posts.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, display_name: '他人' }));
    rank.countAuthorPublishedPosts.mockResolvedValue(4);
    rank.listAuthorActiveWeeks.mockResolvedValue(['2026-12-29T01:00:00Z', '2026-12-22T01:00:00Z']);
    rank.listAuthorStrengthPosts.mockResolvedValue([
      {
        fx_pair: { id: FX_PAIR_ID, symbol: 'USDJPY' },
        event: { indicator: { name: 'NFP', display_name: '米雇用統計' } },
      },
      { fx_pair: { id: FX_PAIR_ID, symbol: 'USDJPY' }, event: null },
      { fx_pair: null, event: { indicator: { name: 'NFP', display_name: '米雇用統計' } } },
    ]);
  });

  it('returns strengths, streak and a PREPARING accuracy while grading is off', async () => {
    const body = (await get(`/community/authors/${OTHER_AUTHOR_ID}/profile`)).json();
    expect(body).toMatchObject({
      status: 'READY',
      is_me: false,
      author: { id: OTHER_AUTHOR_ID },
      stats: { post_count: 4, follower_count: null, streak: { current_streak: 2, active_weeks: 2 } },
      strengths: {
        pairs: [{ label: 'USDJPY', post_count: 2 }],
        events: [{ label: '米雇用統計', post_count: 2 }],
      },
      accuracy: { status: 'PREPARING', reason: 'PREDICTIONS_OFF', summary: null },
    });
    expect(rank.getAuthorAccuracyCounts).not.toHaveBeenCalled();
  });

  it('shows the hit rate only from the minimum number of graded predictions', async () => {
    rank.getAuthorAccuracyCounts.mockResolvedValue({ hits: 3, misses: 1, draws: 0 });
    let body = (await get(`/community/authors/${OTHER_AUTHOR_ID}/profile`, GRADING_ON)).json();
    expect(body.accuracy).toMatchObject({ status: 'INSUFFICIENT', summary: { graded: 4, hit_rate: null } });
    rank.getAuthorAccuracyCounts.mockResolvedValue({ hits: 4, misses: 1, draws: 0 });
    body = (await get(`/community/authors/${OTHER_AUTHOR_ID}/profile`, GRADING_ON)).json();
    expect(body.accuracy).toMatchObject({ status: 'READY', summary: { hit_rate: 80 } });
  });

  it('404 for a restricted author, a blocked author or an unknown id', async () => {
    posts.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, status: 'banned' }));
    expect((await get(`/community/authors/${OTHER_AUTHOR_ID}/profile`)).statusCode).toBe(404);
    posts.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID }));
    posts.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await get(`/community/authors/${OTHER_AUTHOR_ID}/profile`)).statusCode).toBe(404);
    posts.getAuthorById.mockResolvedValue(null);
    expect((await get(`/community/authors/${OTHER_AUTHOR_ID}/profile`)).statusCode).toBe(404);
  });
});

describe('GET /community/posts/:id/comparison', () => {
  const predicted = (direction: 'UP' | 'DOWN') =>
    postRow({ kind: 'PREDICTION', body: '雇用が強いのでドル高', prediction: { direction, window_minutes: 15 } });
  const avail = (event_id: string, pips: number) => ({
    event_id,
    timeframe: '15m',
    pips,
    max_upward: null,
    max_downward: null,
    data_status: 'AVAILABLE',
  });

  beforeEach(() => {
    events.getEventById.mockResolvedValue({ indicator_id: 'ind-1', release_datetime: '2026-12-05T13:30:00Z' } as never);
    historical.listReleasedEventsBefore.mockResolvedValue([
      { event_id: 'e1' },
      { event_id: 'e2' },
      { event_id: 'e3' },
    ] as never);
  });

  it('MATCH: user outlook and the app outlook point the same way; the app side is labelled アプリの分析, not AI', async () => {
    posts.getPostById.mockResolvedValue(predicted('UP'));
    historical.listStrategyReactions.mockResolvedValue([avail('e1', 5), avail('e2', 3), avail('e3', 1)]);
    const res = await get(`/community/posts/${POST_ID}/comparison`, PRICES_ON);
    const body = res.json();
    expect(body).toMatchObject({
      status: 'READY',
      label: 'アプリの分析',
      agreement: 'MATCH',
      user: { direction: 'UP', direction_label: '上昇', grounds: '雇用が強いのでドル高' },
      app: { status: 'READY', direction: 'UP', samples: 3, up: 3 },
      result: { status: 'PREPARING' },
    });
    expect(body.note).toContain('AIではありません');
    expect(body.app.grounds).toContain('直近3回');
    expect(body.points.find((p: { key: string }) => p.key === 'direction')).toMatchObject({ result: 'MATCH' });
    expect(JSON.stringify(body)).not.toMatch(/"pips"|"price"/);
  });

  it('DIFFER when the directions are opposite', async () => {
    posts.getPostById.mockResolvedValue(predicted('DOWN'));
    historical.listStrategyReactions.mockResolvedValue([avail('e1', 5), avail('e2', 3), avail('e3', 1)]);
    const body = (await get(`/community/posts/${POST_ID}/comparison`, PRICES_ON)).json();
    expect(body.agreement).toBe('DIFFER');
  });

  it('UNKNOWN when the app has too little data (MISSING-safe)', async () => {
    posts.getPostById.mockResolvedValue(predicted('UP'));
    historical.listStrategyReactions.mockResolvedValue([avail('e1', 5)]);
    const body = (await get(`/community/posts/${POST_ID}/comparison`, PRICES_ON)).json();
    expect(body).toMatchObject({
      status: 'READY',
      agreement: 'UNKNOWN',
      app: { status: 'INSUFFICIENT', direction: null },
    });
  });

  it('app side is PREPARING while price features are off, and no price data is read', async () => {
    posts.getPostById.mockResolvedValue(predicted('UP'));
    const body = (await get(`/community/posts/${POST_ID}/comparison`)).json();
    expect(body).toMatchObject({
      status: 'PREPARING',
      reason: 'PRICE_DATA_NOT_READY',
      app: null,
      agreement: 'UNKNOWN',
    });
    expect(body.user.direction).toBe('UP');
    expect(historical.listStrategyReactions).not.toHaveBeenCalled();
  });

  it('a post without a prediction has no user outlook to compare', async () => {
    posts.getPostById.mockResolvedValue(postRow());
    const body = (await get(`/community/posts/${POST_ID}/comparison`, PRICES_ON)).json();
    expect(body).toMatchObject({ status: 'NO_USER_OUTLOOK' });
  });

  it('includes the stored result when grading is on, and 判定できません after the window without a result', async () => {
    posts.getPostById.mockResolvedValue(predicted('UP'));
    historical.listStrategyReactions.mockResolvedValue([avail('e1', 5), avail('e2', 3), avail('e3', 1)]);
    rank.getStoredOutcome.mockResolvedValue('HIT');
    let body = (await get(`/community/posts/${POST_ID}/comparison`, { ...PRICES_ON, ...GRADING_ON })).json();
    expect(body.result).toMatchObject({ status: 'HIT' });
    rank.getStoredOutcome.mockResolvedValue(null);
    body = (await get(`/community/posts/${POST_ID}/comparison`, { ...PRICES_ON, ...GRADING_ON })).json();
    expect(body.result).toEqual({ status: 'UNAVAILABLE', message: '判定できません(価格データ準備中)' });
  });

  it('404 for a hidden post of someone else, a blocked author, or a missing post', async () => {
    posts.getPostById.mockResolvedValue(postRow({ status: 'held' }));
    expect((await get(`/community/posts/${POST_ID}/comparison`)).statusCode).toBe(404);
    posts.getPostById.mockResolvedValue(predicted('UP'));
    posts.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await get(`/community/posts/${POST_ID}/comparison`)).statusCode).toBe(404);
    posts.getPostById.mockResolvedValue(null);
    expect((await get(`/community/posts/${POST_ID}/comparison`)).statusCode).toBe(404);
  });

  it('PREPARING / FEATURE_OFF when the comparison switch is off', async () => {
    const body = (
      await get(`/community/posts/${POST_ID}/comparison`, { COMMUNITY_COMPARISON_ENABLED: 'false' })
    ).json();
    expect(body).toMatchObject({ status: 'PREPARING', reason: 'FEATURE_OFF' });
    expect(posts.getPostById).not.toHaveBeenCalled();
  });
});

describe('GET /community/me/history', () => {
  const myRow = (post_id: string, release: string, grading: unknown) => ({
    post_id,
    event_id: EVENT_ID,
    fx_pair_id: FX_PAIR_ID,
    window_minutes: 15,
    direction: 'UP' as const,
    created_at: '2026-12-01T00:00:00Z',
    post: { title: '予想', status: 'published' },
    fx_pair: { symbol: 'USDJPY' },
    event: {
      release_datetime: release,
      release_datetime_precision: 'EXACT',
      status: 'RELEASED',
      indicator: { name: 'NFP', display_name: '米雇用統計' },
    },
    grading,
  });

  it('while grading is off: PREPARING, the predictions are still listed (the post-time snapshot), no result', async () => {
    rank.listMyPredictions.mockResolvedValue([myRow('p1', '2026-12-05T13:30:00Z', null)] as never);
    const body = (await get('/community/me/history')).json();
    expect(body).toMatchObject({ status: 'PREPARING', reason: 'PREDICTIONS_OFF', summary: null });
    expect(body.items[0]).toMatchObject({
      post_id: 'p1',
      fx_pair: 'USDJPY',
      event_name: '米雇用統計',
      direction: 'UP',
      window_minutes: 15,
      predicted_at: '2026-12-01T00:00:00Z',
      result: { status: 'PREPARING' },
    });
  });

  it('lists history with results, 判定できません and PENDING, plus the hit-rate summary', async () => {
    rank.listMyPredictions.mockResolvedValue([
      myRow('hit', '2026-12-05T13:30:00Z', { outcome: 'HIT', graded_at: '2026-12-05T14:00:00Z' }),
      myRow('miss', '2026-12-04T13:30:00Z', [{ outcome: 'MISS', graded_at: '2026-12-04T14:00:00Z' }]),
      myRow('nodata', '2026-12-03T13:30:00Z', null),
      myRow('future', '2027-01-05T13:30:00Z', null),
    ] as never);
    const body = (await get('/community/me/history', GRADING_ON)).json();
    expect(body.status).toBe('READY');
    expect(body.items.map((i: { result: { status: string } }) => i.result.status)).toEqual([
      'HIT',
      'MISS',
      'UNAVAILABLE',
      'PENDING',
    ]);
    expect(body.items[2].result.message).toBe('判定できません(価格データ準備中)');
    expect(body.summary).toMatchObject({ hits: 1, misses: 1, graded: 2, hit_rate: null });
  });

  it('works before the migration (no prediction_gradings table): falls back without results', async () => {
    rank.listMyPredictions.mockRejectedValue({ code: '42P01', message: 'relation does not exist' });
    rank.listMyPredictionsWithoutGradings.mockResolvedValue([
      { ...myRow('p1', '2026-12-05T13:30:00Z', null), grading: null },
    ] as never);
    const body = (await get('/community/me/history', GRADING_ON)).json();
    expect(body.items[0].result.status).toBe('UNAVAILABLE');
  });

  it('is empty for a user without a community profile', async () => {
    posts.getAuthorByUserId.mockResolvedValue(null);
    expect((await get('/community/me/history')).json()).toMatchObject({ items: [], summary: null });
  });
});

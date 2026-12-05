import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import type { FilterEventRow } from '../../src/repositories/communityFiltersRepository.js';

/**
 * B9 絞り込み・選択肢 API のルートテスト。JWT の検証はモック、リポジトリはモック(DB は使わない)。
 * 実データの形は tests/integration/community-filters.test.ts(CI)で確認する。
 */
const TOKEN = 'eyJ.community-filters.sig';
const AUTH = { authorization: `Bearer ${TOKEN}` };
const NOW = new Date('2030-01-10T10:00:00Z');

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

const repo = vi.hoisted(() => ({
  countPublishedPostsBy: vi.fn(),
  listFilterEventsByIds: vi.fn(),
  listPredictableCandidates: vi.fn(),
  listActiveFxPairs: vi.fn(),
  listRelatedFxPairsForIndicators: vi.fn(),
}));

vi.mock('../../src/repositories/communityFiltersRepository.js', () => ({
  countPublishedPostsBy: repo.countPublishedPostsBy,
  listFilterEventsByIds: repo.listFilterEventsByIds,
  listPredictableCandidates: repo.listPredictableCandidates,
  PREDICTABLE_EVENTS_MAX: 100,
}));
vi.mock('../../src/repositories/fxPairsRepository.js', () => ({ listActiveFxPairs: repo.listActiveFxPairs }));
vi.mock('../../src/repositories/homeRepository.js', () => ({
  listRelatedFxPairsForIndicators: repo.listRelatedFxPairsForIndicators,
}));

function event(id: string, release: string, extra: Partial<FilterEventRow> = {}): FilterEventRow {
  return {
    id,
    indicator_id: `ind-${id}`,
    release_datetime: release,
    release_datetime_precision: 'EXACT',
    status: 'SCHEDULED',
    indicator_name: `Indicator ${id}`,
    indicator_display_name: null,
    country_code: 'US',
    currency_code: 'USD',
    ...extra,
  };
}

let app: FastifyInstance | undefined;
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'], now: NOW });
  for (const fn of Object.values(repo)) fn.mockReset();
  // Default: every indicator has one usable pair (a prediction needs a pair).
  repo.listRelatedFxPairsForIndicators.mockImplementation((_s: unknown, ids: string[]) =>
    Promise.resolve(new Map(ids.map((id) => [id, [{ fx_pair_id: 'p-default', symbol: 'USDJPY', priority: 1 }]]))),
  );
});
afterEach(async () => {
  vi.useRealTimers();
  await app?.close();
  app = undefined;
});

interface PredictableBody {
  prediction_deadline_minutes: number;
  items: { id: string; date: string; fx_pairs: unknown[] }[];
}

async function get(url: string, headers: Record<string, string> = AUTH, extraEnv: Record<string, string> = {}) {
  const { buildApp } = await import('../../src/app.js');
  app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      ...extraEnv,
    }),
    supabase: {} as SupabaseClient,
    logger: false,
  });
  await app.ready();
  return app.inject({ method: 'GET', url: `/api/v1${url}`, headers });
}

describe('authentication', () => {
  it.each(['/community/filters/pairs', '/community/filters/events?scope=with_posts', '/community/predictable-events'])(
    '%s is 401 without a token',
    async (url) => {
      expect((await get(url, {})).statusCode).toBe(401);
    },
  );
});

describe('GET /community/filters/pairs', () => {
  it('returns the active pairs as they are (no post_count; posts are not read)', async () => {
    repo.listActiveFxPairs.mockResolvedValue([
      { fx_pair_id: 'p1', symbol: 'EURUSD', base_currency: 'EUR', quote_currency: 'USD' },
      { fx_pair_id: 'p2', symbol: 'USDJPY', base_currency: 'USD', quote_currency: 'JPY' },
    ]);
    const response = await get('/community/filters/pairs');
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      items: [
        { fx_pair_id: 'p1', symbol: 'EURUSD', base_currency: 'EUR', quote_currency: 'USD' },
        { fx_pair_id: 'p2', symbol: 'USDJPY', base_currency: 'USD', quote_currency: 'JPY' },
      ],
    });
    expect(repo.countPublishedPostsBy).not.toHaveBeenCalled();
  });

  it('works with no pairs', async () => {
    repo.listActiveFxPairs.mockResolvedValue([]);
    const response = await get('/community/filters/pairs');
    expect(response.json()).toEqual({ items: [] });
  });
});

describe('GET /community/filters/events?scope=with_posts', () => {
  it('422s without scope or with another scope', async () => {
    expect((await get('/community/filters/events')).statusCode).toBe(422);
    expect((await get('/community/filters/events?scope=all')).statusCode).toBe(422);
  });

  it('422s on an unknown timezone', async () => {
    expect((await get('/community/filters/events?scope=with_posts&timezone=Nowhere/Land')).statusCode).toBe(422);
  });

  it('returns events with posts, newest first, date only (no time), with counts', async () => {
    repo.countPublishedPostsBy.mockResolvedValue(
      new Map([
        ['e1', 2],
        ['e2', 5],
      ]),
    );
    repo.listFilterEventsByIds.mockResolvedValue([
      event('e1', '2030-01-05T20:00:00Z'),
      event('e2', '2030-01-08T12:30:00Z', { indicator_display_name: 'US NFP' }),
    ]);
    const response = await get('/community/filters/events?scope=with_posts');
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      scope: 'with_posts',
      items: [
        {
          event_id: 'e2',
          name: 'US NFP',
          country_code: 'US',
          currency_code: 'USD',
          date: '2030-01-08',
          post_count: 5,
        },
        {
          event_id: 'e1',
          name: 'Indicator e1',
          country_code: 'US',
          currency_code: 'USD',
          date: '2030-01-06',
          post_count: 2,
        },
      ],
    });
    expect(repo.countPublishedPostsBy).toHaveBeenCalledWith(expect.anything(), 'event_id');
    expect(response.body).not.toMatch(/\d{2}:\d{2}/);
  });

  it('works with 0 posts', async () => {
    repo.countPublishedPostsBy.mockResolvedValue(new Map());
    repo.listFilterEventsByIds.mockResolvedValue([]);
    const response = await get('/community/filters/events?scope=with_posts');
    expect(response.json()).toEqual({ scope: 'with_posts', items: [] });
  });
});

describe('GET /community/predictable-events', () => {
  it('returns only events before the deadline (release - 15 min), with pairs and windows', async () => {
    // NOW = 10:00Z. 10:15 is exactly the deadline (excluded), 10:16 and 11:00 are before it.
    repo.listPredictableCandidates.mockResolvedValue([
      event('boundary', '2030-01-10T10:15:00Z'),
      event('ok1', '2030-01-10T10:16:00Z'),
      event('ok2', '2030-01-10T11:00:00Z', { indicator_display_name: 'US CPI' }),
    ]);
    repo.listRelatedFxPairsForIndicators.mockResolvedValue(
      new Map([
        ['ind-ok1', [{ fx_pair_id: 'p1', symbol: 'EURUSD', priority: 1 }]],
        ['ind-ok2', [{ fx_pair_id: 'p2', symbol: 'USDJPY', priority: 1 }]],
      ]),
    );
    const response = await get('/community/predictable-events');
    expect(response.statusCode).toBe(200);
    const body = response.json<PredictableBody>();
    expect(body.prediction_deadline_minutes).toBe(15);
    expect(body.items.map((item) => item.id)).toEqual(['ok1', 'ok2']);
    expect(body.items[1]).toEqual({
      id: 'ok2',
      name: 'US CPI',
      country_code: 'US',
      currency_code: 'USD',
      date: '2030-01-10',
      fx_pairs: [{ fx_pair_id: 'p2', symbol: 'USDJPY' }],
      window_minutes: [15, 30, 60],
    });
    expect(body.items[0]?.fx_pairs).toEqual([{ fx_pair_id: 'p1', symbol: 'EURUSD' }]);
  });

  it('asks the repository only for candidates at or after now + 15 minutes', async () => {
    repo.listPredictableCandidates.mockResolvedValue([]);
    await get('/community/predictable-events');
    expect(repo.listPredictableCandidates).toHaveBeenCalledWith(expect.anything(), '2030-01-10T10:15:00.000Z');
  });

  it('follows COMMUNITY_PREDICTION_DEADLINE_MINUTES=30 (repository lower bound, filtering, response value)', async () => {
    // NOW = 10:00Z, X = 30: 10:20 is already past the deadline, 10:30 is exactly it, 10:31 is before it.
    repo.listPredictableCandidates.mockResolvedValue([
      event('t20', '2030-01-10T10:20:00Z'),
      event('t30', '2030-01-10T10:30:00Z'),
      event('t31', '2030-01-10T10:31:00Z'),
    ]);
    const response = await get('/community/predictable-events', AUTH, { COMMUNITY_PREDICTION_DEADLINE_MINUTES: '30' });
    expect(repo.listPredictableCandidates).toHaveBeenCalledWith(expect.anything(), '2030-01-10T10:30:00.000Z');
    const body = response.json<PredictableBody>();
    expect(body.prediction_deadline_minutes).toBe(30);
    expect(body.items.map((item) => item.id)).toEqual(['t31']);
  });

  it('falls back to 15 for an invalid COMMUNITY_PREDICTION_DEADLINE_MINUTES', async () => {
    repo.listPredictableCandidates.mockResolvedValue([]);
    const response = await get('/community/predictable-events', AUTH, { COMMUNITY_PREDICTION_DEADLINE_MINUTES: 'abc' });
    expect(response.json<PredictableBody>().prediction_deadline_minutes).toBe(15);
    expect(repo.listPredictableCandidates).toHaveBeenCalledWith(expect.anything(), '2030-01-10T10:15:00.000Z');
  });

  it('excludes non-EXACT and non-SCHEDULED rows even if a repository returned them', async () => {
    repo.listPredictableCandidates.mockResolvedValue([
      event('date-only', '2030-01-12T00:00:00Z', { release_datetime_precision: 'DATE_ONLY' }),
      event('released', '2030-01-12T12:00:00Z', { status: 'RELEASED' }),
      event('good', '2030-01-12T13:00:00Z'),
    ]);
    const body = (await get('/community/predictable-events')).json<PredictableBody>();
    expect(body.items.map((item) => item.id)).toEqual(['good']);
  });

  it('shows the Tokyo date by default and follows ?timezone', async () => {
    repo.listPredictableCandidates.mockResolvedValue([event('late', '2030-01-10T20:00:00Z')]);
    expect((await get('/community/predictable-events')).json<PredictableBody>().items[0]?.date).toBe('2030-01-11');
    expect(
      (await get('/community/predictable-events?timezone=America/New_York')).json<PredictableBody>().items[0]?.date,
    ).toBe('2030-01-10');
  });

  it('drops events that have no related pair (a prediction needs a pair)', async () => {
    repo.listPredictableCandidates.mockResolvedValue([
      event('no-pair', '2030-01-10T11:00:00Z'),
      event('with-pair', '2030-01-10T12:00:00Z'),
    ]);
    repo.listRelatedFxPairsForIndicators.mockResolvedValue(
      new Map([['ind-with-pair', [{ fx_pair_id: 'p1', symbol: 'EURUSD', priority: 1 }]]]),
    );
    const body = (await get('/community/predictable-events')).json<PredictableBody>();
    expect(body.items.map((item) => item.id)).toEqual(['with-pair']);
  });

  it('returns an empty list when nothing is predictable', async () => {
    repo.listPredictableCandidates.mockResolvedValue([]);
    expect((await get('/community/predictable-events')).json<PredictableBody>().items).toEqual([]);
  });

  it('has no price or chart fields and no time of day in items', async () => {
    repo.listPredictableCandidates.mockResolvedValue([event('x', '2030-01-10T11:00:00Z')]);
    const item = (await get('/community/predictable-events')).json<PredictableBody>().items[0];
    expect(Object.keys(item ?? {}).sort()).toEqual(
      ['country_code', 'currency_code', 'date', 'fx_pairs', 'id', 'name', 'window_minutes'].sort(),
    );
  });
});

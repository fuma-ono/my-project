/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerCommunityWriteHook } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import {
  allKeys,
  authorRow,
  COMMUNITY_AUTHOR_ID,
  EVENT_ID,
  FORBIDDEN_PRICE_KEY_PATTERN,
  FX_PAIR_ID,
  POST_ID,
  postRow,
} from '../helpers/communityFixtures.js';

/** B4 route tests: prediction creation on POST /community/posts. Repository mocked (no DB), JWT mocked (no network). */
const TOKEN = 'eyJ.community-predictions.sig';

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
// The kill switch (B5) is registered into the write guard by the app; these tests run with writes open.
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve('open'),
  changeWriteMode: () => Promise.resolve(null),
}));

// The first import of the app loads the whole route graph, which can exceed the default 5 s test timeout.
beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
const cleanups: (() => void)[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
  for (const cleanup of cleanups.splice(0)) cleanup();
  vi.useRealTimers();
});

async function call(payload: unknown, envOverrides: Record<string, string> = {}) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      COMMUNITY_PREDICTIONS_ENABLED: 'true', // the code default is off; these tests turn it on explicitly
      ...envOverrides,
    }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app.inject({
    method: 'POST',
    url: '/api/v1/community/posts',
    headers: { authorization: `Bearer ${TOKEN}` },
    payload: payload as object,
  });
}

const m = vi.mocked(repo);

/** "now" is fixed (only Date is faked) so the deadline boundary is exact. */
const NOW = new Date('2026-12-05T12:00:00Z');
const RELEASE_IN = (minutes: number) => new Date(NOW.getTime() + minutes * 60_000).toISOString();

const valid = {
  title: 'ドル円の雇用統計',
  body: '発表後の動きの見方',
  fx_pair_id: FX_PAIR_ID,
  event_id: EVENT_ID,
  prediction: { direction: 'UP', window_minutes: 30 },
};

function eventAt(minutesFromNow: number, overrides: Record<string, unknown> = {}) {
  m.getPredictionEventFacts.mockResolvedValue({
    release_datetime: RELEASE_IN(minutesFromNow),
    release_datetime_precision: 'EXACT',
    status: 'SCHEDULED',
    ...overrides,
  } as never);
}

beforeEach(() => {
  vi.resetAllMocks();
  // B5's filter (registered by the app) reads its vocabulary and the author's recent texts: nothing matches here.
  vi.mocked(moderationRepo.loadFilterVocabulary).mockResolvedValue({ ngWords: [], urlAllow: [] });
  vi.mocked(moderationRepo.listRecentAuthorTexts).mockResolvedValue([]);
  vi.mocked(moderationRepo.recordHoldAction).mockResolvedValue(undefined);
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
  m.fxPairExists.mockResolvedValue(true);
  m.eventExists.mockResolvedValue(true);
  m.insertPost.mockResolvedValue(POST_ID);
  m.getPostById.mockResolvedValue(
    postRow({
      author_id: COMMUNITY_AUTHOR_ID,
      kind: 'PREDICTION',
      prediction: { direction: 'UP', window_minutes: 30 },
    }),
  );
  eventAt(120);
});

describe('POST /community/posts with a prediction', () => {
  it('creates a PREDICTION post (201), status UNVERIFIED, with no price / pips / accuracy key', async () => {
    const response = await call(valid);
    expect(response.statusCode).toBe(201);
    const json = response.json<{ prediction: object }>();
    expect(json).toMatchObject({
      kind: 'PREDICTION',
      prediction: { direction: 'UP', window_minutes: 30, status: 'UNVERIFIED' },
      attachments: [],
    });
    expect(Object.keys(json.prediction).sort()).toEqual(['direction', 'status', 'window_minutes']);
    for (const key of allKeys(json)) expect(key).not.toMatch(FORBIDDEN_PRICE_KEY_PATTERN);
    expect(m.insertPost).toHaveBeenCalledWith(expect.anything(), {
      authorId: COMMUNITY_AUTHOR_ID,
      title: valid.title,
      body: valid.body,
      fxPairId: FX_PAIR_ID,
      eventId: EVENT_ID,
      prediction: { direction: 'UP', window_minutes: 30 },
      status: 'published', // B5: the content check's decision is always passed on
    });
  });

  it('accepts kind PREDICTION, DOWN, and each window 15 / 30 / 60', async () => {
    for (const window_minutes of [15, 30, 60]) {
      const response = await call({ ...valid, kind: 'PREDICTION', prediction: { direction: 'DOWN', window_minutes } });
      expect(response.statusCode).toBe(201);
    }
    expect(m.insertPost).toHaveBeenCalledTimes(3);
  });

  it.each([
    ['window 45', { prediction: { direction: 'UP', window_minutes: 45 } }],
    ['window as string', { prediction: { direction: 'UP', window_minutes: '30' } }],
    ['lowercase direction', { prediction: { direction: 'up', window_minutes: 30 } }],
    ['unknown direction', { prediction: { direction: 'FLAT', window_minutes: 30 } }],
    ['missing window', { prediction: { direction: 'UP' } }],
    ['missing direction', { prediction: { window_minutes: 30 } }],
    ['price in the prediction', { prediction: { direction: 'UP', window_minutes: 30, price: 150.1 } }],
    ['pips in the prediction', { prediction: { direction: 'UP', window_minutes: 30, pips: 20 } }],
    ['status in the prediction', { prediction: { direction: 'UP', window_minutes: 30, status: 'HIT' } }],
    ['no event', { event_id: undefined }],
    ['null event', { event_id: null }],
    ['no pair', { fx_pair_id: undefined }],
    ['kind ANALYSIS with a prediction', { kind: 'ANALYSIS' }],
    ['kind PREDICTION without a prediction', { prediction: undefined, kind: 'PREDICTION' }],
    ['a result field on the post', { result: 'HIT' }],
  ])('422 for %s, nothing is written', async (_name, patch) => {
    const response = await call({ ...valid, ...patch });
    expect(response.statusCode).toBe(422);
    expect(response.json().error.code).toBe('VALIDATION_ERROR');
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('an unknown event is 422 EVENT_NOT_FOUND', async () => {
    m.eventExists.mockResolvedValue(false);
    const response = await call(valid);
    expect(response.statusCode).toBe(422);
    expect(response.json().error.reason).toBe('EVENT_NOT_FOUND');
    expect(m.insertPost).not.toHaveBeenCalled();
  });
});

describe('deadline, EXACT and release checks (default X = 15 minutes, server clock)', () => {
  it('accepts one minute before the deadline (release in 16 minutes)', async () => {
    eventAt(16);
    expect((await call(valid)).statusCode).toBe(201);
  });

  it('rejects exactly at the deadline (release in 15 minutes): 422 PREDICTION_DEADLINE_PASSED, no insert', async () => {
    eventAt(15);
    const response = await call(valid);
    expect(response.statusCode).toBe(422);
    expect(response.json().error).toMatchObject({ code: 'VALIDATION_ERROR', reason: 'PREDICTION_DEADLINE_PASSED' });
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('rejects inside the last 15 minutes and after the release', async () => {
    for (const minutes of [14, 1, 0, -30]) {
      eventAt(minutes);
      const response = await call(valid);
      expect(response.statusCode, `release in ${minutes} min`).toBe(422);
      expect(response.json().error.reason).toBe('PREDICTION_DEADLINE_PASSED');
    }
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('rejects a non-EXACT event with PREDICTION_EVENT_NOT_EXACT', async () => {
    for (const precision of ['DATE_ONLY', 'APPROXIMATE', 'UNKNOWN']) {
      eventAt(600, { release_datetime_precision: precision });
      const response = await call(valid);
      expect(response.statusCode).toBe(422);
      expect(response.json().error.reason).toBe('PREDICTION_EVENT_NOT_EXACT');
    }
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('an analysis post on a past event is still accepted (only the prediction part is refused)', async () => {
    eventAt(-30);
    m.getPostById.mockResolvedValue(postRow({ author_id: COMMUNITY_AUTHOR_ID }));
    const { prediction: _prediction, ...analysis } = valid;
    const response = await call(analysis);
    expect(response.statusCode).toBe(201);
    expect(m.getPredictionEventFacts).not.toHaveBeenCalled();
    expect(m.insertPost).toHaveBeenCalledWith(
      expect.anything(),
      expect.not.objectContaining({ prediction: expect.anything() }),
    );
  });

  it('uses COMMUNITY_PREDICTION_DEADLINE_MINUTES', async () => {
    eventAt(20);
    expect((await call(valid)).statusCode).toBe(201);
    expect((await call(valid, { COMMUNITY_PREDICTION_DEADLINE_MINUTES: '30' })).statusCode).toBe(422);
  });
});

describe('uniqueness, rollback switch and the write guard', () => {
  it('passes through a 409 PREDICTION_ALREADY_EXISTS from the repository', async () => {
    m.insertPost.mockRejectedValue(new ApiError('CONFLICT', 'dup', { reason: 'PREDICTION_ALREADY_EXISTS' }));
    const response = await call(valid);
    expect(response.statusCode).toBe(409);
    expect(response.json().error).toMatchObject({ code: 'CONFLICT', reason: 'PREDICTION_ALREADY_EXISTS' });
  });

  it('COMMUNITY_PREDICTIONS_ENABLED unset (the default) is off too', async () => {
    const refused = await call(valid, { COMMUNITY_PREDICTIONS_ENABLED: '' });
    expect(refused.statusCode).toBe(422);
    expect(refused.json().error.reason).toBe('PREDICTIONS_DISABLED');
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('COMMUNITY_PREDICTIONS_ENABLED=false: 422 PREDICTIONS_DISABLED for a prediction; analysis still works', async () => {
    const off = { COMMUNITY_PREDICTIONS_ENABLED: 'false' };
    const refused = await call(valid, off);
    expect(refused.statusCode).toBe(422);
    expect(refused.json().error.reason).toBe('PREDICTIONS_DISABLED');
    expect(m.insertPost).not.toHaveBeenCalled();
    m.getPostById.mockResolvedValue(postRow({ author_id: COMMUNITY_AUTHOR_ID }));
    const { prediction: _prediction, ...analysis } = valid;
    expect((await call(analysis, off)).statusCode).toBe(201);
  });

  it('is post.create class STOPPED: a rejecting hook denies a prediction before any lookup or write', async () => {
    const operations: string[] = [];
    cleanups.push(
      registerCommunityWriteHook((context) => {
        operations.push(context.operation);
        throw new ApiError('SERVICE_UNAVAILABLE', 'Writes are paused.', { reason: 'WRITES_PAUSED' });
      }),
    );
    const response = await call(valid);
    expect(response.statusCode).toBe(503);
    expect(response.json().error.reason).toBe('WRITES_PAUSED');
    expect(operations).toEqual(['post.create']);
    expect(m.getPredictionEventFacts).not.toHaveBeenCalled();
    expect(m.insertPost).not.toHaveBeenCalled();
  });
});

/**
 * B4 x B5 (W4): a prediction post together with B5's moderation states. Predictions stay off by default (W3), a held
 * prediction keeps its prediction and is only visible to its author, and a hidden / removed one is a bare frame
 * (no body, no author, no prediction) in the detail and in the list.
 */
describe('predictions with B5 moderation states', () => {
  async function get(url: string) {
    const { buildApp } = await import('../../src/app.js');
    const app = buildApp({
      env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
      supabase: {} as unknown as SupabaseClient,
      logger: false,
    });
    apps.push(app);
    await app.ready();
    return app.inject({ method: 'GET', url: `/api/v1${url}`, headers: { authorization: `Bearer ${TOKEN}` } });
  }
  const prediction = { direction: 'UP', window_minutes: 30 } as const;

  it('predictions stay OFF by default even with B5 registered (422 PREDICTIONS_DISABLED, nothing written)', async () => {
    const { buildApp } = await import('../../src/app.js');
    const app = buildApp({
      env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
      supabase: {} as unknown as SupabaseClient,
      logger: false,
    });
    apps.push(app);
    await app.ready();
    const response = await app.inject({
      method: 'POST',
      url: '/api/v1/community/posts',
      headers: { authorization: `Bearer ${TOKEN}` },
      payload: valid,
    });
    expect(response.statusCode).toBe(422);
    expect(response.json<{ error: { reason: string } }>().error.reason).toBe('PREDICTIONS_DISABLED');
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('a prediction post that the content check holds is created held (202) and keeps its prediction', async () => {
    vi.mocked(moderationRepo.loadFilterVocabulary).mockResolvedValue({ ngWords: ['ばか'], urlAllow: [] });
    m.getPostById.mockResolvedValue(
      postRow({ author_id: COMMUNITY_AUTHOR_ID, kind: 'PREDICTION', status: 'held', prediction }),
    );
    const response = await call({ ...valid, body: 'ばかな予想' });
    expect(response.statusCode).toBe(202);
    expect(m.insertPost).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ status: 'held', prediction: { direction: 'UP', window_minutes: 30 } }),
    );
    expect(response.json()).toMatchObject({ state: 'HELD', kind: 'PREDICTION', prediction: { status: 'UNVERIFIED' } });
  });

  it('the validation order is unchanged: an unknown event is 422 EVENT_NOT_FOUND before any prediction check', async () => {
    m.eventExists.mockResolvedValue(false);
    const response = await call(valid);
    expect(response.statusCode).toBe(422);
    expect(m.getPredictionEventFacts).not.toHaveBeenCalled();
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it.each(['hidden', 'removed'] as const)('a %s prediction post is a bare frame in the detail', async (status) => {
    m.getPostById.mockResolvedValue(postRow({ kind: 'PREDICTION', status, prediction }));
    const response = await get(`/community/posts/${POST_ID}`);
    expect(response.statusCode).toBe(200);
    const json = response.json<Record<string, unknown>>();
    expect(json).toEqual({ id: POST_ID, state: 'MODERATED', created_at: expect.any(String) });
    expect(Object.keys(json)).not.toContain('prediction');
  });

  it('a hidden prediction post is a bare frame in the list, next to a published one with its prediction', async () => {
    m.listPosts.mockResolvedValue([
      postRow({ id: POST_ID, kind: 'PREDICTION', status: 'hidden', prediction }),
      postRow({ id: '22222222-2222-4222-8222-222222222222', kind: 'PREDICTION', status: 'published', prediction }),
    ]);
    const response = await get('/community/posts');
    expect(response.statusCode).toBe(200);
    const items = response.json<{ items: Record<string, unknown>[] }>().items;
    expect(items[0]).toEqual({ id: POST_ID, state: 'MODERATED', created_at: expect.any(String) });
    expect(items[1]).toMatchObject({ state: 'PUBLISHED', kind: 'PREDICTION', prediction: { direction: 'UP' } });
  });
});

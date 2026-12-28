/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import {
  authorRow,
  COMMUNITY_AUTHOR_ID,
  COMMUNITY_USER_ID,
  EVENT_ID,
  FX_PAIR_ID,
  OTHER_AUTHOR_ID,
  POST_ID,
  postRow,
} from '../helpers/communityFixtures.js';

/** 注目価格帯 (focus_price_band) and the author bio on the post / profile routes: repository mocked, JWT mocked. */
const TOKEN = 'eyJ.community-band-bio.sig';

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
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve('open'),
  changeWriteMode: () => Promise.resolve(null),
}));

beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function call(method: 'GET' | 'POST' | 'PUT' | 'PATCH', url: string, payload?: unknown) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app.inject({
    method,
    url: `/api/v1${url}`,
    headers: { authorization: `Bearer ${TOKEN}` },
    ...(payload === undefined ? {} : { payload: payload as object }),
  });
}

const m = vi.mocked(repo);

beforeEach(() => {
  vi.resetAllMocks();
  vi.mocked(moderationRepo.loadFilterVocabulary).mockResolvedValue({ ngWords: [], urlAllow: [] });
  vi.mocked(moderationRepo.listRecentAuthorTexts).mockResolvedValue([]);
  vi.mocked(moderationRepo.recordHoldAction).mockResolvedValue(undefined);
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
});

describe('focus_price_band on POST /community/posts', () => {
  const valid = { title: 'ドル円', body: '注目帯', fx_pair_id: FX_PAIR_ID, event_id: EVENT_ID };

  beforeEach(() => {
    m.fxPairExists.mockResolvedValue(true);
    m.eventExists.mockResolvedValue(true);
    m.getFxPairSymbol.mockResolvedValue('USDJPY');
    m.insertPost.mockResolvedValue(POST_ID);
    m.getPostById.mockResolvedValue(postRow({ author_id: COMMUNITY_AUTHOR_ID }));
  });

  it('stores the band (trailing zeros stripped) and returns it on the item', async () => {
    m.getViewerPostFlags.mockResolvedValue({
      likedPostIds: new Set(),
      savedPostIds: new Set(),
      focusBands: new Map([[POST_ID, { low: '150.25', high: '151.5' }]]),
    });
    const response = await call('POST', '/community/posts', {
      ...valid,
      focus_price_band: { low: '150.250', high: '151.50' },
    });
    expect(response.statusCode).toBe(201);
    expect(response.json().focus_price_band).toEqual({ low: '150.25', high: '151.5' });
    expect(m.insertPost).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ focusPriceBand: { low: '150.25', high: '151.5' } }),
    );
  });

  it('a post without a band answers focus_price_band null and does not pass one to the repository', async () => {
    const response = await call('POST', '/community/posts', valid);
    expect(response.statusCode).toBe(201);
    expect(response.json().focus_price_band).toBeNull();
    expect(m.insertPost.mock.calls[0]![1]).not.toHaveProperty('focusPriceBand');
    m.insertPost.mockClear();
    expect((await call('POST', '/community/posts', { ...valid, focus_price_band: null })).statusCode).toBe(201);
    expect(m.insertPost.mock.calls[0]![1]).not.toHaveProperty('focusPriceBand');
  });

  it.each([
    ['low >= high', { low: '151', high: '150' }],
    ['equal', { low: '150', high: '150' }],
    ['6 decimals', { low: '150.123456', high: '151' }],
    ['not a decimal', { low: 'abc', high: '151' }],
    ['exponent', { low: '1e2', high: '151' }],
    ['negative', { low: '-1', high: '151' }],
    ['numbers instead of strings', { low: 150, high: 151 }],
    ['missing high', { low: '150' }],
    ['unknown key', { low: '150', high: '151', mid: '150.5' }],
  ])('422 for %s', async (_name, band) => {
    const response = await call('POST', '/community/posts', { ...valid, focus_price_band: band });
    expect(response.statusCode).toBe(422);
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('422 FOCUS_BAND_OUT_OF_RANGE for an implausible JPY price, accepted range 1..1000', async () => {
    const out = await call('POST', '/community/posts', { ...valid, focus_price_band: { low: '0.5', high: '1.5' } });
    expect(out.statusCode).toBe(422);
    expect(out.json().error.reason).toBe('FOCUS_BAND_OUT_OF_RANGE');
    const high = await call('POST', '/community/posts', { ...valid, focus_price_band: { low: '900', high: '1001' } });
    expect(high.json().error.reason).toBe('FOCUS_BAND_OUT_OF_RANGE');
    m.getFxPairSymbol.mockResolvedValue('EURUSD');
    const ok = await call('POST', '/community/posts', {
      ...valid,
      focus_price_band: { low: '1.0850', high: '1.0900' },
    });
    expect(ok.statusCode).toBe(201);
    expect(m.insertPost).toHaveBeenCalledTimes(1);
  });

  it('422 when the band has no fx_pair_id', async () => {
    const response = await call('POST', '/community/posts', {
      title: 't',
      body: 'b',
      focus_price_band: { low: '150', high: '151' },
    });
    expect(response.statusCode).toBe(422);
    expect(m.insertPost).not.toHaveBeenCalled();
  });
});

describe('focus_price_band on PATCH /community/posts/:id', () => {
  beforeEach(() => {
    m.editPost.mockResolvedValue(undefined);
    m.editFocusBand.mockResolvedValue(undefined);
    m.getPostById.mockResolvedValue(postRow({ author_id: COMMUNITY_AUTHOR_ID }));
  });
  const url = `/community/posts/${POST_ID}`;

  it('a band-only edit does not touch title / body and goes through editFocusBand (same window rules in SQL)', async () => {
    const response = await call('PATCH', url, { focus_price_band: { low: '150', high: '151.5' } });
    expect(response.statusCode).toBe(200);
    expect(m.editPost).not.toHaveBeenCalled();
    expect(m.editFocusBand).toHaveBeenCalledWith(expect.anything(), POST_ID, COMMUNITY_AUTHOR_ID, {
      low: '150',
      high: '151.5',
    });
  });

  it('null removes the band; title and band together run both edits', async () => {
    await call('PATCH', url, { focus_price_band: null });
    expect(m.editFocusBand).toHaveBeenLastCalledWith(expect.anything(), POST_ID, COMMUNITY_AUTHOR_ID, null);
    await call('PATCH', url, { title: '新', focus_price_band: { low: '150', high: '151' } });
    expect(m.editPost).toHaveBeenCalledTimes(1);
    expect(m.editFocusBand).toHaveBeenCalledTimes(2);
  });

  it('passes through the 403 reason of an expired window and the 404 of someone elses post', async () => {
    m.editFocusBand.mockRejectedValue(new ApiError('FORBIDDEN', 'no', { reason: 'EDIT_WINDOW_EXPIRED' }));
    const expired = await call('PATCH', url, { focus_price_band: { low: '150', high: '151' } });
    expect(expired.statusCode).toBe(403);
    expect(expired.json().error.reason).toBe('EDIT_WINDOW_EXPIRED');
    m.getPostById.mockResolvedValue(postRow({ author_id: OTHER_AUTHOR_ID }));
    expect((await call('PATCH', url, { focus_price_band: null })).statusCode).toBe(404);
  });

  it('422 for an invalid band and for a post without a pair; an empty object is still 422', async () => {
    expect((await call('PATCH', url, { focus_price_band: { low: '152', high: '151' } })).statusCode).toBe(422);
    m.getPostById.mockResolvedValue(postRow({ author_id: COMMUNITY_AUTHOR_ID, fx_pair: null, fx_pair_id: null }));
    const noPair = await call('PATCH', url, { focus_price_band: { low: '150', high: '151' } });
    expect(noPair.statusCode).toBe(422);
    expect(noPair.json().error.reason).toBe('FOCUS_BAND_REQUIRES_PAIR');
    expect((await call('PATCH', url, {})).statusCode).toBe(422);
    expect(m.editFocusBand).not.toHaveBeenCalled();
  });
});

describe('focus_price_band and bio on read routes', () => {
  it('list, detail and saved items carry focus_price_band and the author bio', async () => {
    const row = postRow({
      author: { id: OTHER_AUTHOR_ID, handle: null, display_name: 'ユーザー0002', bio: '短期トレーダー' },
    });
    m.listPosts.mockResolvedValue([row]);
    m.getPostById.mockResolvedValue(row);
    m.listSavedPosts.mockResolvedValue([{ id: POST_ID, created_at: '2026-12-02T01:02:03.123456+00:00', post: row }]);
    m.getAuthorByUserId.mockResolvedValue(authorRow());
    m.getViewerPostFlags.mockResolvedValue({
      likedPostIds: new Set(),
      savedPostIds: new Set(),
      focusBands: new Map([[POST_ID, { low: '149.5', high: '150' }]]),
    });
    for (const url of ['/community/posts', `/community/posts/${POST_ID}`, '/community/me/saves']) {
      const json = (await call('GET', url)).json();
      const item = json.items?.[0] ?? json;
      expect(item.focus_price_band).toEqual({ low: '149.5', high: '150' });
      expect(item.author.bio).toBe('短期トレーダー');
    }
  });

  it('bio is null when the author has none', async () => {
    m.getPostById.mockResolvedValue(postRow());
    const json = (await call('GET', `/community/posts/${POST_ID}`)).json();
    expect(json.author.bio).toBeNull();
    expect(json.focus_price_band).toBeNull();
  });
});

describe('bio on /community/me', () => {
  beforeEach(() => {
    m.ensureAuthor.mockResolvedValue(authorRow());
    m.setAuthorBio.mockImplementation((_c, _u, bio) => Promise.resolve(authorRow({ bio })));
    m.setAuthorDisplayName.mockImplementation((_c, _u, name) => Promise.resolve(authorRow({ display_name: name })));
  });

  it('GET /me returns bio (null when unset)', async () => {
    m.getAuthorByUserId.mockResolvedValue(authorRow({ bio: 'よろしく' }));
    expect((await call('GET', '/community/me')).json().bio).toBe('よろしく');
    m.getAuthorByUserId.mockResolvedValue(authorRow());
    expect((await call('GET', '/community/me')).json().bio).toBeNull();
  });

  it('PUT /me sets a trimmed bio; bio only does not touch the display name', async () => {
    const response = await call('PUT', '/community/me', { bio: '  雇用統計が得意  ' });
    expect(response.statusCode).toBe(200);
    expect(response.json().bio).toBe('雇用統計が得意');
    expect(m.setAuthorBio).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, '雇用統計が得意');
    expect(m.setAuthorDisplayName).not.toHaveBeenCalled();
  });

  it('PUT /me with both fields updates both; display_name only still works', async () => {
    await call('PUT', '/community/me', { display_name: '新名', bio: 'b' });
    expect(m.setAuthorDisplayName).toHaveBeenCalledTimes(1);
    expect(m.setAuthorBio).toHaveBeenCalledTimes(1);
    m.setAuthorBio.mockClear();
    expect((await call('PUT', '/community/me', { display_name: '名前' })).statusCode).toBe(200);
    expect(m.setAuthorBio).not.toHaveBeenCalled();
  });

  it('an empty string or null clears the bio', async () => {
    for (const bio of ['', '   ', null]) {
      m.setAuthorBio.mockClear();
      expect((await call('PUT', '/community/me', { bio })).statusCode).toBe(200);
      expect(m.setAuthorBio).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, null);
    }
  });

  it('80 characters (code points) are accepted, 81 are 422; empty body and unknown keys are 422', async () => {
    expect((await call('PUT', '/community/me', { bio: 'あ'.repeat(80) })).statusCode).toBe(200);
    expect((await call('PUT', '/community/me', { bio: '😀'.repeat(80) })).statusCode).toBe(200);
    for (const payload of [
      { bio: 'あ'.repeat(81) },
      { bio: '😀'.repeat(81) },
      {},
      { bio: 'x', handle: 'h' },
      { bio: 5 },
    ]) {
      expect((await call('PUT', '/community/me', payload)).statusCode).toBe(422);
    }
  });

  it('the bio goes through the content filter: an NG word is a 422 and nothing is written', async () => {
    vi.mocked(moderationRepo.loadFilterVocabulary).mockResolvedValue({ ngWords: ['ngword'], urlAllow: [] });
    const response = await call('PUT', '/community/me', { bio: 'this has ngword inside' });
    expect(response.statusCode).toBe(422);
    expect(m.setAuthorBio).not.toHaveBeenCalled();
  });
});

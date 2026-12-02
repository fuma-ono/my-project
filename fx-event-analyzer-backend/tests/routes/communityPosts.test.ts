/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerCommunityWriteHook } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { encodeCursor } from '../../src/domain/communityPosts.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import {
  allKeys,
  authorRow,
  COMMUNITY_AUTHOR_ID,
  COMMUNITY_USER_ID,
  EVENT_ID,
  FORBIDDEN_PRICE_KEY_PATTERN,
  FX_PAIR_ID,
  OTHER_AUTHOR_ID,
  POST_ID,
  postRow,
} from '../helpers/communityFixtures.js';

/** B2a route tests: repository module mocked (no DB), JWT verification mocked (no network). */
const TOKEN = 'eyJ.community-posts.sig';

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
});

async function makeApp() {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app;
}

async function call(method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE', url: string, payload?: unknown) {
  const app = await makeApp();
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
  // B5's filter (registered by the app) reads its vocabulary and the author's recent texts: nothing matches here.
  vi.mocked(moderationRepo.loadFilterVocabulary).mockResolvedValue({ ngWords: [], urlAllow: [] });
  vi.mocked(moderationRepo.listRecentAuthorTexts).mockResolvedValue([]);
  vi.mocked(moderationRepo.recordHoldAction).mockResolvedValue(undefined);
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
});

describe('authentication', () => {
  it('rejects requests without a token with 401', async () => {
    const app = await makeApp();
    const response = await app.inject({ method: 'GET', url: '/api/v1/community/posts' });
    expect(response.statusCode).toBe(401);
  });
});

describe('GET/PUT /community/me and POST /community/terms/accept', () => {
  it('GET /me is 404 until the profile exists, then 200', async () => {
    m.getAuthorByUserId.mockResolvedValueOnce(null);
    expect((await call('GET', '/community/me')).statusCode).toBe(404);
    m.getLatestTermsVersion.mockResolvedValue(3);
    const response = await call('GET', '/community/me');
    expect(response.statusCode).toBe(200);
    expect(response.json()).toMatchObject({
      id: COMMUNITY_AUTHOR_ID,
      display_name: 'ユーザー0001',
      status: 'active',
      terms_version: 1,
      latest_terms_version: 3,
    });
  });

  it('PUT /me creates the profile if needed and changes the display name', async () => {
    m.ensureAuthor.mockResolvedValue(authorRow());
    m.setAuthorDisplayName.mockResolvedValue(authorRow({ display_name: 'FXトレーダーK' }));
    const response = await call('PUT', '/community/me', { display_name: '  FXトレーダーK ' });
    expect(response.statusCode).toBe(200);
    expect(response.json().display_name).toBe('FXトレーダーK');
    expect(m.setAuthorDisplayName).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, 'FXトレーダーK');
  });

  it.each([
    ['empty', { display_name: '   ' }],
    ['25 chars', { display_name: 'あ'.repeat(25) }],
    ['reserved word', { display_name: '運営' }],
    ['unknown key', { display_name: 'ok', handle: 'x' }],
  ])('PUT /me rejects %s with 422', async (_name, payload) => {
    const response = await call('PUT', '/community/me', payload);
    expect(response.statusCode).toBe(422);
    expect(m.setAuthorDisplayName).not.toHaveBeenCalled();
  });

  it('PUT /me is not stopped by a write hook (NOT_STOPPED)', async () => {
    cleanups.push(
      registerCommunityWriteHook(() => {
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    m.ensureAuthor.mockResolvedValue(authorRow());
    m.setAuthorDisplayName.mockResolvedValue(authorRow());
    expect((await call('PUT', '/community/me', { display_name: 'ok' })).statusCode).toBe(200);
  });

  it('terms accept records the version; a version other than the latest is 422', async () => {
    m.getLatestTermsVersion.mockResolvedValue(2);
    expect((await call('POST', '/community/terms/accept', { version: 1 })).statusCode).toBe(422);
    m.ensureAuthor.mockResolvedValue(authorRow({ terms_version: null, terms_accepted_at: null }));
    m.setAuthorTerms.mockResolvedValue(authorRow({ terms_version: 2 }));
    const ok = await call('POST', '/community/terms/accept', { version: 2 });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().terms_version).toBe(2);
    expect(m.setAuthorTerms).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, 2);
  });

  it('terms accept rejects bad bodies with 422', async () => {
    expect((await call('POST', '/community/terms/accept', { version: 0 })).statusCode).toBe(422);
    expect((await call('POST', '/community/terms/accept', {})).statusCode).toBe(422);
  });
});

describe('POST /community/posts', () => {
  const valid = { title: 'ドル円の見方', body: '雇用統計の前の考え方', fx_pair_id: FX_PAIR_ID, event_id: EVENT_ID };

  beforeEach(() => {
    m.fxPairExists.mockResolvedValue(true);
    m.eventExists.mockResolvedValue(true);
    m.insertPost.mockResolvedValue(POST_ID);
    m.getPostById.mockResolvedValue(postRow({ author_id: COMMUNITY_AUTHOR_ID }));
  });

  it('creates a post (201), returns the item with no price keys and attachments []', async () => {
    const response = await call('POST', '/community/posts', valid);
    expect(response.statusCode).toBe(201);
    const json = response.json();
    expect(json).toMatchObject({
      id: POST_ID,
      state: 'PUBLISHED',
      kind: 'ANALYSIS',
      prediction: null,
      attachments: [],
    });
    for (const key of allKeys(json)) expect(key).not.toMatch(FORBIDDEN_PRICE_KEY_PATTERN);
    expect(m.insertPost).toHaveBeenCalledWith(expect.anything(), {
      authorId: COMMUNITY_AUTHOR_ID,
      title: valid.title,
      body: valid.body,
      fxPairId: FX_PAIR_ID,
      eventId: EVENT_ID,
      status: 'published',
    });
  });

  it('accepts a post without tags', async () => {
    const response = await call('POST', '/community/posts', { title: 't', body: 'b' });
    expect(response.statusCode).toBe(201);
    expect(m.insertPost).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ fxPairId: null, eventId: null }),
    );
  });

  it('returns 202 when the new post is held', async () => {
    m.getPostById.mockResolvedValue(postRow({ author_id: COMMUNITY_AUTHOR_ID, status: 'held' }));
    const response = await call('POST', '/community/posts', valid);
    expect(response.statusCode).toBe(202);
    expect(response.json().state).toBe('HELD');
  });

  it('enforces 40 / 400 character limits (code points) and non-empty text', async () => {
    expect((await call('POST', '/community/posts', { ...valid, title: 'あ'.repeat(40) })).statusCode).toBe(201);
    expect((await call('POST', '/community/posts', { ...valid, title: 'あ'.repeat(41) })).statusCode).toBe(422);
    expect((await call('POST', '/community/posts', { ...valid, body: '😀'.repeat(400) })).statusCode).toBe(201);
    expect((await call('POST', '/community/posts', { ...valid, body: '😀'.repeat(401) })).statusCode).toBe(422);
    expect((await call('POST', '/community/posts', { ...valid, title: '  ' })).statusCode).toBe(422);
  });

  it('rejects unknown keys (strict). A prediction object is B4, not B2', async () => {
    const prediction = { direction: 'UP', window_minutes: 30 };
    expect((await call('POST', '/community/posts', { ...valid, prediction })).statusCode).toBe(422);
    expect((await call('POST', '/community/posts', { ...valid, kind: 'PREDICTION' })).statusCode).toBe(422);
    expect((await call('POST', '/community/posts', { ...valid, price: 150.1 })).statusCode).toBe(422);
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('rejects unknown pair / event with 422 and a reason', async () => {
    m.fxPairExists.mockResolvedValue(false);
    const pair = await call('POST', '/community/posts', valid);
    expect(pair.statusCode).toBe(422);
    expect(pair.json().error.reason).toBe('FX_PAIR_NOT_FOUND');
    m.fxPairExists.mockResolvedValue(true);
    m.eventExists.mockResolvedValue(false);
    const event = await call('POST', '/community/posts', valid);
    expect(event.json().error.reason).toBe('EVENT_NOT_FOUND');
  });

  it('403 TERMS_NOT_ACCEPTED without a profile or without consent; nothing is written', async () => {
    m.getAuthorByUserId.mockResolvedValue(null);
    const noProfile = await call('POST', '/community/posts', valid);
    expect(noProfile.statusCode).toBe(403);
    expect(noProfile.json().error.reason).toBe('TERMS_NOT_ACCEPTED');
    m.getAuthorByUserId.mockResolvedValue(authorRow({ terms_version: null, terms_accepted_at: null }));
    expect((await call('POST', '/community/posts', valid)).json().error.reason).toBe('TERMS_NOT_ACCEPTED');
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('403 TERMS_NOT_ACCEPTED when a newer terms version exists (re-consent)', async () => {
    m.getLatestTermsVersion.mockResolvedValue(2);
    const response = await call('POST', '/community/posts', valid);
    expect(response.statusCode).toBe(403);
    expect(response.json().error).toMatchObject({ reason: 'TERMS_NOT_ACCEPTED', required_version: 2 });
  });

  it.each(['muted', 'suspended', 'banned'] as const)('403 ACCOUNT_RESTRICTED for status %s', async (status) => {
    m.getAuthorByUserId.mockResolvedValue(authorRow({ status }));
    const response = await call('POST', '/community/posts', valid);
    expect(response.statusCode).toBe(403);
    expect(response.json().error.reason).toBe('ACCOUNT_RESTRICTED');
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('maps a rate limit from the SQL function to 429 RATE_LIMITED', async () => {
    m.insertPost.mockRejectedValue(new ApiError('RATE_LIMITED', 'Too many', { reason: 'DAILY_LIMIT' }));
    const response = await call('POST', '/community/posts', valid);
    expect(response.statusCode).toBe(429);
    expect(response.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'DAILY_LIMIT' });
  });

  it('runs registered write hooks (post.create) before any side effect; denial stops the write', async () => {
    const seen: string[] = [];
    cleanups.push(
      registerCommunityWriteHook((context) => {
        seen.push(context.operation);
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    const response = await call('POST', '/community/posts', valid);
    expect(response.statusCode).toBe(503);
    expect(response.json().error.reason).toBe('WRITES_PAUSED');
    expect(seen).toEqual(['post.create']);
    expect(m.insertPost).not.toHaveBeenCalled();
    // A retry is evaluated again.
    await call('POST', '/community/posts', valid);
    expect(seen).toEqual(['post.create', 'post.create']);
  });
});

describe('GET /community/posts', () => {
  it('returns items newest-first with frames, hides others held posts, and a next cursor', async () => {
    const rows = [
      postRow({ id: 'bbbbbbbb-0000-4000-8000-000000000003', created_at: '2026-12-02T03:00:00.000003+00:00' }),
      postRow({
        id: 'bbbbbbbb-0000-4000-8000-000000000002',
        created_at: '2026-12-02T02:00:00.000002+00:00',
        status: 'hidden',
      }),
      postRow({ id: 'bbbbbbbb-0000-4000-8000-000000000001', created_at: '2026-12-02T01:00:00.000001+00:00' }),
    ];
    m.listPosts.mockResolvedValue(rows);
    const response = await call('GET', '/community/posts?limit=2');
    expect(response.statusCode).toBe(200);
    const json = response.json();
    expect(json.items).toHaveLength(2);
    expect(json.items[1]).toEqual({
      id: 'bbbbbbbb-0000-4000-8000-000000000002',
      state: 'MODERATED',
      created_at: '2026-12-02T02:00:00Z',
    });
    expect(typeof json.next_cursor).toBe('string');
    expect(m.listPosts).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ limit: 2 }));
  });

  it('passes block exclusion, filters and the decoded cursor to the repository', async () => {
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    m.listPosts.mockResolvedValue([]);
    const cursor = encodeCursor({ createdAt: '2026-12-02T01:02:03.123456+00:00', id: POST_ID });
    const response = await call(
      'GET',
      `/community/posts?fx_pair_id=${FX_PAIR_ID}&event_id=${EVENT_ID}&kind=prediction&cursor=${cursor}`,
    );
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ items: [], next_cursor: null });
    expect(m.listPosts).toHaveBeenCalledWith(expect.anything(), {
      viewerAuthorId: COMMUNITY_AUTHOR_ID,
      excludeAuthorIds: [OTHER_AUTHOR_ID],
      fxPairId: FX_PAIR_ID,
      eventId: EVENT_ID,
      kind: 'PREDICTION',
      cursor: { createdAt: '2026-12-02T01:02:03.123456+00:00', id: POST_ID },
      limit: 10,
    });
  });

  it('works for a user without a community profile (read-only viewer)', async () => {
    m.getAuthorByUserId.mockResolvedValue(null);
    m.listPosts.mockResolvedValue([postRow({ status: 'held' })]);
    const response = await call('GET', '/community/posts');
    expect(response.statusCode).toBe(200);
    expect(response.json().items).toEqual([]);
    expect(m.listPosts).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ viewerAuthorId: null }));
  });

  it.each([
    ['popular tab (phase 2)', 'tab=popular'],
    ['limit 21', 'limit=21'],
    ['limit 0', 'limit=0'],
    ['bad cursor', 'cursor=xxx'],
    ['bad pair id', 'fx_pair_id=nope'],
    ['unknown param', 'q=1'],
  ])('422 for %s', async (_name, query) => {
    expect((await call('GET', `/community/posts?${query}`)).statusCode).toBe(422);
  });

  it('is not subject to the write hooks (read)', async () => {
    cleanups.push(
      registerCommunityWriteHook(() => {
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    m.listPosts.mockResolvedValue([]);
    expect((await call('GET', '/community/posts')).statusCode).toBe(200);
  });
});

describe('GET /community/posts/:id', () => {
  it('returns the post', async () => {
    m.getPostById.mockResolvedValue(postRow());
    const response = await call('GET', `/community/posts/${POST_ID}`);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toMatchObject({ id: POST_ID, is_mine: false });
  });

  it('404 for a missing post, a blocked author, and someone elses held post', async () => {
    m.getPostById.mockResolvedValue(null);
    expect((await call('GET', `/community/posts/${POST_ID}`)).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow());
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('GET', `/community/posts/${POST_ID}`)).statusCode).toBe(404);
    m.listBlockedAuthorIds.mockResolvedValue([]);
    m.getPostById.mockResolvedValue(postRow({ status: 'held' }));
    expect((await call('GET', `/community/posts/${POST_ID}`)).statusCode).toBe(404);
  });

  it('the author sees their own held post (HELD)', async () => {
    m.getPostById.mockResolvedValue(postRow({ status: 'held', author_id: COMMUNITY_AUTHOR_ID }));
    const response = await call('GET', `/community/posts/${POST_ID}`);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toMatchObject({ state: 'HELD', is_mine: true });
  });

  it('a hidden post is a frame without body or author', async () => {
    m.getPostById.mockResolvedValue(postRow({ status: 'hidden' }));
    const response = await call('GET', `/community/posts/${POST_ID}`);
    expect(response.json()).toEqual({ id: POST_ID, state: 'MODERATED', created_at: '2026-12-02T01:02:03Z' });
  });

  it('422 for a non-uuid id', async () => {
    expect((await call('GET', '/community/posts/not-a-uuid')).statusCode).toBe(422);
  });
});

describe('PATCH /community/posts/:id', () => {
  beforeEach(() => {
    m.editPost.mockResolvedValue(undefined);
    m.getPostById.mockResolvedValue(
      postRow({ author_id: COMMUNITY_AUTHOR_ID, title: '新', edited_at: '2026-12-02T01:05:00+00:00' }),
    );
  });

  it('edits title / body for the author and returns the item with edited_at', async () => {
    const response = await call('PATCH', `/community/posts/${POST_ID}`, { title: '新' });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toMatchObject({ title: '新', edited_at: '2026-12-02T01:05:00Z' });
    expect(m.editPost).toHaveBeenCalledWith(expect.anything(), POST_ID, COMMUNITY_AUTHOR_ID, { title: '新' });
  });

  it.each([
    ['empty object', {}],
    ['prediction fields', { prediction: { direction: 'DOWN' } }],
    ['direction', { direction: 'DOWN' }],
    ['event', { event_id: EVENT_ID }],
    ['pair', { fx_pair_id: FX_PAIR_ID }],
    ['kind', { kind: 'PREDICTION' }],
    ['too long body', { body: 'あ'.repeat(401) }],
  ])('422 for %s (prediction fields / pair / event are immutable)', async (_name, payload) => {
    expect((await call('PATCH', `/community/posts/${POST_ID}`, payload)).statusCode).toBe(422);
    expect(m.editPost).not.toHaveBeenCalled();
  });

  it('passes through the 403 reason of an expired window', async () => {
    m.editPost.mockRejectedValue(new ApiError('FORBIDDEN', 'not allowed', { reason: 'EDIT_WINDOW_EXPIRED' }));
    const response = await call('PATCH', `/community/posts/${POST_ID}`, { body: 'x' });
    expect(response.statusCode).toBe(403);
    expect(response.json().error.reason).toBe('EDIT_WINDOW_EXPIRED');
  });

  it('is guarded as post.edit: terms, status and hooks all apply before the edit', async () => {
    m.getAuthorByUserId.mockResolvedValue(authorRow({ status: 'suspended' }));
    expect((await call('PATCH', `/community/posts/${POST_ID}`, { body: 'x' })).json().error.reason).toBe(
      'ACCOUNT_RESTRICTED',
    );
    m.getAuthorByUserId.mockResolvedValue(authorRow());
    const seen: string[] = [];
    cleanups.push(
      registerCommunityWriteHook((context) => {
        seen.push(context.operation);
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    expect((await call('PATCH', `/community/posts/${POST_ID}`, { body: 'x' })).statusCode).toBe(503);
    expect(seen).toEqual(['post.edit']);
    expect(m.editPost).not.toHaveBeenCalled();
  });
});

describe('DELETE /community/posts/:id', () => {
  it('soft-deletes the authors own post with 204, also while writes are paused', async () => {
    cleanups.push(
      registerCommunityWriteHook(() => {
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    m.softDeletePost.mockResolvedValue(true);
    const response = await call('DELETE', `/community/posts/${POST_ID}`);
    expect(response.statusCode).toBe(204);
    expect(m.softDeletePost).toHaveBeenCalledWith(expect.anything(), POST_ID, COMMUNITY_AUTHOR_ID);
  });

  it('404 when the post is not the callers or there is no profile', async () => {
    m.softDeletePost.mockResolvedValue(false);
    expect((await call('DELETE', `/community/posts/${POST_ID}`)).statusCode).toBe(404);
    m.getAuthorByUserId.mockResolvedValue(null);
    expect((await call('DELETE', `/community/posts/${POST_ID}`)).statusCode).toBe(404);
  });
});

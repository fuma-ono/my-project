/* eslint-disable @typescript-eslint/no-unsafe-member-access -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerCommunityWriteHook } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { decodeCursor, encodeCursor } from '../../src/domain/communityPosts.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, COMMUNITY_USER_ID, OTHER_AUTHOR_ID, POST_ID, postRow } from '../helpers/communityFixtures.js';

/** B2c route tests: repository module mocked (no DB), JWT verification mocked (no network). */
const TOKEN = 'eyJ.community-reactions.sig';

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

async function call(method: 'GET' | 'PUT' | 'DELETE', url: string) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app.inject({ method, url: `/api/v1${url}`, headers: { authorization: `Bearer ${TOKEN}` } });
}

const m = vi.mocked(repo);

beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getPostById.mockResolvedValue(postRow({ like_count: 3, save_count: 1 }));
  m.setReaction.mockResolvedValue(true);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
});

describe('PUT / DELETE like and save', () => {
  it.each([
    ['like', 'PUT', { liked: true, like_count: 3 }],
    ['like', 'DELETE', { liked: false, like_count: 3 }],
    ['save', 'PUT', { saved: true, save_count: 1 }],
    ['save', 'DELETE', { saved: false, save_count: 1 }],
  ] as const)('%s %s is idempotent and returns the state and the counter', async (kind, method, expected) => {
    const response = await call(method, `/community/posts/${POST_ID}/${kind}`);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual(expected);
    expect(m.setReaction).toHaveBeenCalledWith(expect.anything(), kind, POST_ID, COMMUNITY_USER_ID, method === 'PUT');
  });

  it('is still 200 when nothing changed (already liked / not liked)', async () => {
    m.setReaction.mockResolvedValue(false);
    expect((await call('PUT', `/community/posts/${POST_ID}/like`)).statusCode).toBe(200);
    expect((await call('DELETE', `/community/posts/${POST_ID}/like`)).statusCode).toBe(200);
  });

  it('works without a community profile (likes belong to the user, not to an author)', async () => {
    m.getAuthorByUserId.mockResolvedValue(null);
    expect((await call('PUT', `/community/posts/${POST_ID}/like`)).statusCode).toBe(200);
  });

  it('PUT is 404 for a missing, held, hidden or deleted post and for a blocked author; nothing is written', async () => {
    m.getPostById.mockResolvedValue(null);
    expect((await call('PUT', `/community/posts/${POST_ID}/like`)).statusCode).toBe(404);
    for (const status of ['held', 'hidden', 'removed', 'restricted', 'deleted_by_author'] as const) {
      m.getPostById.mockResolvedValue(postRow({ status }));
      expect((await call('PUT', `/community/posts/${POST_ID}/save`)).statusCode).toBe(404);
    }
    m.getPostById.mockResolvedValue(postRow());
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('PUT', `/community/posts/${POST_ID}/like`)).statusCode).toBe(404);
    expect(m.setReaction).not.toHaveBeenCalled();
  });

  it('DELETE works on a post that is no longer public (the user can always undo), 404 only when it is gone', async () => {
    m.getPostById.mockResolvedValue(postRow({ status: 'deleted_by_author' }));
    expect((await call('DELETE', `/community/posts/${POST_ID}/save`)).statusCode).toBe(200);
    m.getPostById.mockResolvedValue(null);
    expect((await call('DELETE', `/community/posts/${POST_ID}/save`)).statusCode).toBe(404);
  });

  it('422 for a non-uuid id', async () => {
    expect((await call('PUT', '/community/posts/nope/like')).statusCode).toBe(422);
  });

  it('are never stopped by a write hook (NOT_STOPPED) and never call it', async () => {
    const hook = vi.fn(() => {
      throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
    });
    cleanups.push(registerCommunityWriteHook(hook));
    for (const [method, url] of [
      ['PUT', 'like'],
      ['DELETE', 'like'],
      ['PUT', 'save'],
      ['DELETE', 'save'],
    ] as const) {
      expect((await call(method, `/community/posts/${POST_ID}/${url}`)).statusCode).toBe(200);
    }
    expect(hook).not.toHaveBeenCalled();
  });
});

describe('GET /community/me/saves', () => {
  const SAVED_AT = '2026-12-02T05:00:00.000005+00:00';

  it('returns saved posts (frames for moderated), skips missing / blocked / others held, and pages by saved time', async () => {
    const id = (n: number) => `bbbbbbbb-0000-4000-8000-00000000000${n}`;
    m.listSavedPosts.mockResolvedValue([
      { id: id(1), created_at: SAVED_AT, post: postRow({ id: id(1) }) },
      { id: id(2), created_at: '2026-12-02T04:00:00.000004+00:00', post: postRow({ id: id(2), status: 'hidden' }) },
      { id: id(3), created_at: '2026-12-02T03:00:00.000003+00:00', post: null },
      { id: id(4), created_at: '2026-12-02T02:00:00.000002+00:00', post: postRow({ id: id(4), status: 'held' }) },
      { id: id(5), created_at: '2026-12-02T01:00:00.000001+00:00', post: postRow({ id: id(5) }) },
    ]);
    m.listBlockedAuthorIds.mockResolvedValue([]);
    const response = await call('GET', '/community/me/saves?limit=4');
    expect(response.statusCode).toBe(200);
    const json = response.json<{ items: { id: string; state: string }[]; next_cursor: string }>();
    expect(json.items.map((item) => [item.id, item.state])).toEqual([
      [id(1), 'PUBLISHED'],
      [id(2), 'MODERATED'],
    ]);
    // The cursor continues after the last entry of the page (entry 4), by the time it was saved.
    expect(decodeCursor(json.next_cursor)).toEqual({ createdAt: '2026-12-02T02:00:00.000002+00:00', id: id(4) });
    expect(m.listSavedPosts).toHaveBeenCalledWith(expect.anything(), { userId: COMMUNITY_USER_ID, limit: 4 });
  });

  it('excludes posts by blocked authors and passes the cursor through', async () => {
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    m.listSavedPosts.mockResolvedValue([{ id: POST_ID, created_at: SAVED_AT, post: postRow() }]);
    const cursor = encodeCursor({ createdAt: SAVED_AT, id: POST_ID });
    const response = await call('GET', `/community/me/saves?cursor=${cursor}`);
    expect(response.json()).toEqual({ items: [], next_cursor: null });
    expect(m.listSavedPosts).toHaveBeenCalledWith(expect.anything(), {
      userId: COMMUNITY_USER_ID,
      cursor: { createdAt: SAVED_AT, id: POST_ID },
      limit: 10,
    });
  });

  it.each([['limit=21'], ['cursor=xxx'], ['kind=analysis']])('422 for %s', async (query) => {
    expect((await call('GET', `/community/me/saves?${query}`)).statusCode).toBe(422);
  });

  it('marks liked / saved flags for the viewer and has no price keys', async () => {
    m.listSavedPosts.mockResolvedValue([{ id: POST_ID, created_at: SAVED_AT, post: postRow() }]);
    m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set([POST_ID]), savedPostIds: new Set([POST_ID]) });
    const response = await call('GET', '/community/me/saves');
    expect(response.json().items[0]).toMatchObject({ liked_by_me: true, saved_by_me: true, attachments: [] });
    expect(JSON.stringify(response.json()).replace(/"focus_price_band":null/g, '')).not.toMatch(/price|pips|chart/i);
  });
});

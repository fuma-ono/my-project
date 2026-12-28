/* eslint-disable @typescript-eslint/no-unsafe-member-access -- response bodies are read as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { encodeRecommendedCursor } from '../../src/domain/communityFollows.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as followRepo from '../../src/repositories/communityFollowsRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import {
  authorRow,
  COMMUNITY_AUTHOR_ID,
  COMMUNITY_USER_ID,
  OTHER_AUTHOR_ID,
  postRow,
} from '../helpers/communityFixtures.js';

/** Follow routes and the 「フォロー中」 / 「おすすめ」 feeds: repositories mocked (no DB), JWT mocked (no network). */
const TOKEN = 'eyJ.community-follows.sig';
const OTHER_USER_ID = '99999999-aaaa-4aaa-8aaa-000000000009';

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
vi.mock('../../src/repositories/communityFollowsRepository.js');

beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function call(method: 'GET' | 'PUT' | 'DELETE', url: string, env: Record<string, string> = {}) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key', ...env }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app.inject({ method, url: `/api/v1${url}`, headers: { authorization: `Bearer ${TOKEN}` } });
}

const m = vi.mocked(repo);
const f = vi.mocked(followRepo);
const FOLLOW_URL = `/community/follows/${OTHER_AUTHOR_ID}`;

beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.ensureAuthor.mockResolvedValue(authorRow());
  m.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, user_id: OTHER_USER_ID }));
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.hasBlocked.mockResolvedValue(false);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
  f.followUser.mockResolvedValue(true);
  f.unfollowUser.mockResolvedValue(true);
  f.getFollowerCount.mockResolvedValue(4);
});

describe('PUT /community/follows/:author_id', () => {
  it('follows and returns the new follower count', async () => {
    const response = await call('PUT', FOLLOW_URL);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ following: true, follower_count: 4 });
    expect(f.followUser).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, OTHER_USER_ID);
  });

  it('is idempotent (already following is still 200)', async () => {
    f.followUser.mockResolvedValue(false);
    expect((await call('PUT', FOLLOW_URL)).statusCode).toBe(200);
  });

  it('cannot follow yourself (422 CANNOT_FOLLOW_SELF)', async () => {
    m.getAuthorById.mockResolvedValue(authorRow({ id: COMMUNITY_AUTHOR_ID, user_id: COMMUNITY_USER_ID }));
    const response = await call('PUT', `/community/follows/${COMMUNITY_AUTHOR_ID}`);
    expect(response.statusCode).toBe(422);
    expect(response.json().error.reason).toBe('CANNOT_FOLLOW_SELF');
    expect(f.followUser).not.toHaveBeenCalled();
  });

  it.each([
    ['unknown author', null],
    ['tombstone (no user)', authorRow({ id: OTHER_AUTHOR_ID, user_id: null as unknown as string })],
    ['withdrawn author', authorRow({ id: OTHER_AUTHOR_ID, user_id: OTHER_USER_ID, erased_at: '2026-12-01T00:00:00Z' })],
  ])('404 for %s', async (_name, target) => {
    m.getAuthorById.mockResolvedValue(target);
    expect((await call('PUT', FOLLOW_URL)).statusCode).toBe(404);
    expect(f.followUser).not.toHaveBeenCalled();
  });

  it('404 when the viewer blocked the author, or the author blocked the viewer', async () => {
    m.hasBlocked.mockImplementation((_s, blocker) => Promise.resolve(blocker === COMMUNITY_USER_ID));
    expect((await call('PUT', FOLLOW_URL)).statusCode).toBe(404);
    m.hasBlocked.mockImplementation((_s, blocker) => Promise.resolve(blocker === OTHER_USER_ID));
    expect((await call('PUT', FOLLOW_URL)).statusCode).toBe(404);
    expect(f.followUser).not.toHaveBeenCalled();
  });

  it.each(['suspended', 'banned'] as const)(
    'a %s viewer gets 403 ACCOUNT_RESTRICTED; muted may follow',
    async (status) => {
      m.ensureAuthor.mockResolvedValue(authorRow({ status }));
      const response = await call('PUT', FOLLOW_URL);
      expect(response.statusCode).toBe(403);
      expect(response.json().error.reason).toBe('ACCOUNT_RESTRICTED');
      m.ensureAuthor.mockResolvedValue(authorRow({ status: 'muted' }));
      expect((await call('PUT', FOLLOW_URL)).statusCode).toBe(200);
    },
  );

  it('maps the SQL rate limit to 429', async () => {
    f.followUser.mockRejectedValue(new ApiError('RATE_LIMITED', 'Too many requests.', { reason: 'DAILY_LIMIT' }));
    const response = await call('PUT', FOLLOW_URL);
    expect(response.statusCode).toBe(429);
    expect(response.json().error.reason).toBe('DAILY_LIMIT');
  });

  it('is refused with 403 FOLLOW_DISABLED when COMMUNITY_FOLLOW_ENABLED=false, but unfollow still works', async () => {
    const off = { COMMUNITY_FOLLOW_ENABLED: 'false' };
    const response = await call('PUT', FOLLOW_URL, off);
    expect(response.statusCode).toBe(403);
    expect(response.json().error.reason).toBe('FOLLOW_DISABLED');
    expect(f.followUser).not.toHaveBeenCalled();
    expect((await call('DELETE', FOLLOW_URL, off)).statusCode).toBe(200);
  });

  it('rejects a malformed author id with 422', async () => {
    expect((await call('PUT', '/community/follows/not-a-uuid')).statusCode).toBe(422);
  });
});

describe('DELETE /community/follows/:author_id', () => {
  it('unfollows idempotently and works for a blocked author', async () => {
    f.unfollowUser.mockResolvedValue(false);
    m.hasBlocked.mockResolvedValue(true);
    const response = await call('DELETE', FOLLOW_URL);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ following: false, follower_count: 4 });
    expect(f.unfollowUser).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, OTHER_USER_ID);
  });

  it('404 for an unknown author', async () => {
    m.getAuthorById.mockResolvedValue(null);
    expect((await call('DELETE', FOLLOW_URL)).statusCode).toBe(404);
  });
});

describe('GET /community/me/follows', () => {
  it('returns the numbers and who I follow', async () => {
    f.listFollowedAuthors.mockResolvedValue([
      { id: OTHER_AUTHOR_ID, display_name: 'ユーザー0002', followed_at: '2026-12-27T01:02:03.000000+00:00' },
    ]);
    f.countOwnFollows.mockResolvedValue({ follower_count: 2, following_count: 1 });
    const response = await call('GET', '/community/me/follows');
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      follower_count: 2,
      following_count: 1,
      items: [{ id: OTHER_AUTHOR_ID, display_name: 'ユーザー0002', followed_at: '2026-12-27T01:02:03Z' }],
    });
  });
});

describe('follow fields on post items', () => {
  it('adds the author follow numbers when the feature is on, and nothing when it is off', async () => {
    m.listPosts.mockResolvedValue([postRow()]);
    m.getViewerPostFlags.mockResolvedValue({
      likedPostIds: new Set(),
      savedPostIds: new Set(),
      authorFollow: new Map([[OTHER_AUTHOR_ID, { follower_count: 3, following_count: 1, followed_by_me: true }]]),
    });
    const on = await call('GET', '/community/posts');
    expect(on.json().items[0].author).toEqual({
      id: OTHER_AUTHOR_ID,
      handle: null,
      display_name: 'ユーザー0002',
      bio: null,
      follower_count: 3,
      following_count: 1,
      followed_by_me: true,
    });
    expect(m.getViewerPostFlags).toHaveBeenLastCalledWith(
      expect.anything(),
      COMMUNITY_USER_ID,
      [postRow().id],
      [OTHER_AUTHOR_ID],
    );

    m.getViewerPostFlags.mockClear();
    await call('GET', '/community/posts', { COMMUNITY_FOLLOW_ENABLED: 'false' });
    expect(m.getViewerPostFlags).toHaveBeenLastCalledWith(expect.anything(), COMMUNITY_USER_ID, [postRow().id]);
  });
});

describe('GET /community/posts?feed=following', () => {
  it('lists only posts of followed authors (blocked ones removed) and keeps the newest-first cursor', async () => {
    f.listFollowedAuthors.mockResolvedValue([
      { id: OTHER_AUTHOR_ID, display_name: 'a', followed_at: '2026-12-27T00:00:00Z' },
      { id: 'aaaaaaaa-0000-4000-8000-000000000003', display_name: 'b', followed_at: '2026-12-27T00:00:00Z' },
    ]);
    m.listBlockedAuthorIds.mockResolvedValue(['aaaaaaaa-0000-4000-8000-000000000003']);
    m.listPosts.mockResolvedValue([postRow()]);
    const response = await call('GET', '/community/posts?feed=following');
    expect(response.statusCode).toBe(200);
    expect(m.listPosts).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ onlyAuthorIds: [OTHER_AUTHOR_ID] }),
    );
    expect(response.json().items).toHaveLength(1);
  });

  it('a user who follows nobody gets an empty list (no author filter is dropped)', async () => {
    f.listFollowedAuthors.mockResolvedValue([]);
    m.listPosts.mockResolvedValue([]);
    const response = await call('GET', '/community/posts?feed=following');
    expect(response.json()).toEqual({ items: [], next_cursor: null });
    expect(m.listPosts).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ onlyAuthorIds: [] }));
  });

  it('422 FEED_DISABLED when the follow flag is off', async () => {
    const response = await call('GET', '/community/posts?feed=following', { COMMUNITY_FOLLOW_ENABLED: 'false' });
    expect(response.statusCode).toBe(422);
    expect(response.json().error.reason).toBe('FEED_DISABLED');
  });

  it('the latest feed does not filter by author', async () => {
    m.listPosts.mockResolvedValue([]);
    await call('GET', '/community/posts');
    expect(m.listPosts).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ onlyAuthorIds: undefined }));
  });
});

describe('GET /community/posts?feed=recommended', () => {
  const NOW = Date.now();
  const at = (hours: number) => new Date(NOW - hours * 3_600_000).toISOString();

  it('ranks by the documented score and excludes non-published posts', async () => {
    f.listRecommendedCandidates.mockResolvedValue([
      postRow({ id: 'bbbbbbbb-0000-4000-8000-000000000001', like_count: 0, created_at: at(1) }),
      postRow({ id: 'bbbbbbbb-0000-4000-8000-000000000002', like_count: 6, created_at: at(1) }),
      postRow({ id: 'bbbbbbbb-0000-4000-8000-000000000003', like_count: 99, status: 'restricted', created_at: at(1) }),
    ]);
    const response = await call('GET', '/community/posts?feed=recommended');
    expect(response.statusCode).toBe(200);
    const ids = (response.json().items as { id: string }[]).map((item) => item.id);
    expect(ids).toEqual(['bbbbbbbb-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000001']);
    expect(response.json().next_cursor).toBeNull();
    expect(f.listRecommendedCandidates).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ excludeAuthorIds: [] }),
    );
  });

  it('passes the blocked authors to the candidate query and pages with an opaque cursor', async () => {
    m.listBlockedAuthorIds.mockResolvedValue(['aaaaaaaa-0000-4000-8000-000000000003']);
    f.listRecommendedCandidates.mockResolvedValue(
      Array.from({ length: 3 }, (_, i) =>
        postRow({ id: `bbbbbbbb-0000-4000-8000-00000000001${i}`, like_count: 3 - i, created_at: at(1) }),
      ),
    );
    const first = await call('GET', '/community/posts?feed=recommended&limit=2');
    expect(f.listRecommendedCandidates).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ excludeAuthorIds: ['aaaaaaaa-0000-4000-8000-000000000003'] }),
    );
    expect(first.json().items).toHaveLength(2);
    const cursor = first.json().next_cursor as string;
    expect(cursor).toEqual(expect.any(String));
    const second = await call('GET', `/community/posts?feed=recommended&limit=2&cursor=${cursor}`);
    expect(second.json().items).toHaveLength(1);
    expect(second.json().next_cursor).toBeNull();
  });

  it('applies fx_pair_id / kind narrowing to the candidates', async () => {
    f.listRecommendedCandidates.mockResolvedValue([postRow({ created_at: at(1), like_count: 1 })]);
    const response = await call('GET', '/community/posts?feed=recommended&kind=prediction');
    expect(response.json().items).toEqual([]);
  });

  it('422 for a latest-feed cursor and for a garbage cursor; 422 FEED_DISABLED when the flag is off', async () => {
    const latestCursor = Buffer.from(
      JSON.stringify({ c: '2026-12-02T01:02:03.123456+00:00', i: OTHER_AUTHOR_ID }),
    ).toString('base64url');
    expect((await call('GET', `/community/posts?feed=recommended&cursor=${latestCursor}`)).statusCode).toBe(422);
    expect((await call('GET', '/community/posts?feed=recommended&cursor=zzz')).statusCode).toBe(422);
    // and a recommended cursor is not a valid cursor for the latest feed
    const recommended = encodeRecommendedCursor({ offset: 2, asOf: new Date().toISOString() });
    expect((await call('GET', `/community/posts?feed=latest&cursor=${recommended}`)).statusCode).toBe(422);
    const off = await call('GET', '/community/posts?feed=recommended', { COMMUNITY_RECOMMENDED_ENABLED: 'false' });
    expect(off.statusCode).toBe(422);
    expect(off.json().error.reason).toBe('FEED_DISABLED');
  });

  it('rejects an unknown feed value with 422', async () => {
    expect((await call('GET', '/community/posts?feed=popular')).statusCode).toBe(422);
  });
});

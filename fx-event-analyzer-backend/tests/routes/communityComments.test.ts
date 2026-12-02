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
  COMMENT_ID,
  COMMUNITY_AUTHOR_ID,
  COMMUNITY_USER_ID,
  commentRow,
  FORBIDDEN_PRICE_KEY_PATTERN,
  OTHER_AUTHOR_ID,
  POST_ID,
  postRow,
} from '../helpers/communityFixtures.js';

/** B2b route tests: repository module mocked (no DB), JWT verification mocked (no network). */
const TOKEN = 'eyJ.community-comments.sig';
const THIRD_AUTHOR_ID = 'aaaaaaaa-0000-4000-8000-000000000003';
const OTHER_USER_ID = '99999999-2222-3333-4444-555555555555';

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

async function call(method: 'GET' | 'POST' | 'DELETE', url: string, payload?: unknown) {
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
  // B5's filter (registered by the app) reads its vocabulary and the author's recent texts: nothing matches here.
  vi.mocked(moderationRepo.loadFilterVocabulary).mockResolvedValue({ ngWords: [], urlAllow: [] });
  vi.mocked(moderationRepo.listRecentAuthorTexts).mockResolvedValue([]);
  vi.mocked(moderationRepo.recordHoldAction).mockResolvedValue(undefined);
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getPostById.mockResolvedValue(postRow());
});

describe('GET /community/posts/:id/comments', () => {
  it('returns comments oldest-first with frames for non-public ones, and a next cursor', async () => {
    const rows = [
      commentRow({ id: 'cccccccc-0000-4000-8000-000000000001', created_at: '2026-12-02T01:00:00.000001+00:00' }),
      commentRow({
        id: 'cccccccc-0000-4000-8000-000000000002',
        created_at: '2026-12-02T02:00:00.000002+00:00',
        status: 'deleted_by_author',
      }),
      commentRow({ id: 'cccccccc-0000-4000-8000-000000000003', created_at: '2026-12-02T03:00:00.000003+00:00' }),
    ];
    m.listComments.mockResolvedValue(rows);
    const response = await call('GET', `/community/posts/${POST_ID}/comments?limit=2`);
    expect(response.statusCode).toBe(200);
    const json = response.json();
    expect(json.items).toHaveLength(2);
    expect(json.items[0]).toMatchObject({ state: 'PUBLISHED', body: 'コメント', is_mine: false, post_id: POST_ID });
    expect(json.items[1]).toEqual({
      id: 'cccccccc-0000-4000-8000-000000000002',
      state: 'DELETED_BY_AUTHOR',
      created_at: '2026-12-02T02:00:00Z',
    });
    expect(typeof json.next_cursor).toBe('string');
    // Phase 1: no replies, no likes on comments, no price keys.
    for (const key of allKeys(json)) {
      expect(key).not.toMatch(FORBIDDEN_PRICE_KEY_PATTERN);
      expect(key).not.toMatch(/parent|reply|replies|like/i);
    }
  });

  it('passes the block exclusion and the decoded cursor to the repository', async () => {
    m.listBlockedAuthorIds.mockResolvedValue([THIRD_AUTHOR_ID]);
    m.listComments.mockResolvedValue([]);
    const cursor = encodeCursor({ createdAt: '2026-12-02T01:02:03.123456+00:00', id: COMMENT_ID });
    const response = await call('GET', `/community/posts/${POST_ID}/comments?cursor=${cursor}`);
    expect(response.json()).toEqual({ items: [], next_cursor: null });
    expect(m.listComments).toHaveBeenCalledWith(expect.anything(), {
      postId: POST_ID,
      viewerAuthorId: COMMUNITY_AUTHOR_ID,
      excludeAuthorIds: [THIRD_AUTHOR_ID],
      cursor: { createdAt: '2026-12-02T01:02:03.123456+00:00', id: COMMENT_ID },
      limit: 10,
    });
  });

  it('404 for a missing post, a held post of someone else, a hidden post and a blocked authors post', async () => {
    m.getPostById.mockResolvedValue(null);
    expect((await call('GET', `/community/posts/${POST_ID}/comments`)).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow({ status: 'held' }));
    expect((await call('GET', `/community/posts/${POST_ID}/comments`)).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow({ status: 'hidden' }));
    expect((await call('GET', `/community/posts/${POST_ID}/comments`)).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow());
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('GET', `/community/posts/${POST_ID}/comments`)).statusCode).toBe(404);
    expect(m.listComments).not.toHaveBeenCalled();
  });

  it.each([['limit=21'], ['limit=0'], ['cursor=xxx'], ['parent_id=1']])('422 for %s', async (query) => {
    expect((await call('GET', `/community/posts/${POST_ID}/comments?${query}`)).statusCode).toBe(422);
  });
});

describe('POST /community/posts/:id/comments', () => {
  beforeEach(() => {
    m.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, user_id: OTHER_USER_ID }));
    m.hasBlocked.mockResolvedValue(false);
    m.insertComment.mockResolvedValue(COMMENT_ID);
    m.getCommentById.mockResolvedValue(commentRow({ author_id: COMMUNITY_AUTHOR_ID }));
  });

  it('creates a comment (201) as the caller author', async () => {
    const response = await call('POST', `/community/posts/${POST_ID}/comments`, { body: ' いい分析ですね ' });
    expect(response.statusCode).toBe(201);
    expect(response.json()).toMatchObject({ id: COMMENT_ID, state: 'PUBLISHED', is_mine: true });
    expect(m.insertComment).toHaveBeenCalledWith(
      expect.anything(),
      POST_ID,
      COMMUNITY_AUTHOR_ID,
      'いい分析ですね',
      'published',
    );
  });

  it('enforces the 200 character limit (code points) and non-empty text; unknown keys (replies) are 422', async () => {
    const url = `/community/posts/${POST_ID}/comments`;
    expect((await call('POST', url, { body: 'あ'.repeat(200) })).statusCode).toBe(201);
    expect((await call('POST', url, { body: 'あ'.repeat(201) })).statusCode).toBe(422);
    expect((await call('POST', url, { body: '😀'.repeat(200) })).statusCode).toBe(201);
    expect((await call('POST', url, { body: '😀'.repeat(201) })).statusCode).toBe(422);
    expect((await call('POST', url, { body: '  ' })).statusCode).toBe(422);
    expect((await call('POST', url, { body: 'x', parent_id: COMMENT_ID })).statusCode).toBe(422);
  });

  it('404 for a missing / unpublished post, and when either side blocked the other (block not revealed)', async () => {
    const url = `/community/posts/${POST_ID}/comments`;
    m.getPostById.mockResolvedValue(null);
    expect((await call('POST', url, { body: 'x' })).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow({ status: 'hidden' }));
    expect((await call('POST', url, { body: 'x' })).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow({ status: 'held', author_id: COMMUNITY_AUTHOR_ID }));
    expect((await call('POST', url, { body: 'x' })).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow());
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('POST', url, { body: 'x' })).statusCode).toBe(404);
    m.listBlockedAuthorIds.mockResolvedValue([]);
    m.hasBlocked.mockResolvedValue(true);
    const blockedByAuthor = await call('POST', url, { body: 'x' });
    expect(blockedByAuthor.statusCode).toBe(404);
    expect(m.hasBlocked).toHaveBeenCalledWith(expect.anything(), OTHER_USER_ID, COMMUNITY_USER_ID);
    expect(m.insertComment).not.toHaveBeenCalled();
  });

  it('403 TERMS_NOT_ACCEPTED / ACCOUNT_RESTRICTED before any write', async () => {
    const url = `/community/posts/${POST_ID}/comments`;
    m.getAuthorByUserId.mockResolvedValue(authorRow({ terms_version: null, terms_accepted_at: null }));
    expect((await call('POST', url, { body: 'x' })).json().error.reason).toBe('TERMS_NOT_ACCEPTED');
    m.getAuthorByUserId.mockResolvedValue(authorRow({ status: 'suspended' }));
    expect((await call('POST', url, { body: 'x' })).json().error.reason).toBe('ACCOUNT_RESTRICTED');
    expect(m.insertComment).not.toHaveBeenCalled();
  });

  it('maps the SQL rate limits to 429 RATE_LIMITED', async () => {
    m.insertComment.mockRejectedValue(new ApiError('RATE_LIMITED', 'Too many', { reason: 'MINUTE_LIMIT' }));
    const response = await call('POST', `/community/posts/${POST_ID}/comments`, { body: 'x' });
    expect(response.statusCode).toBe(429);
    expect(response.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'MINUTE_LIMIT' });
  });

  it('is guarded as comment.create: a denying hook returns 503 before any side effect, on every retry', async () => {
    const seen: string[] = [];
    cleanups.push(
      registerCommunityWriteHook((context) => {
        seen.push(context.operation);
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    const url = `/community/posts/${POST_ID}/comments`;
    expect((await call('POST', url, { body: 'x' })).statusCode).toBe(503);
    expect((await call('POST', url, { body: 'x' })).statusCode).toBe(503);
    expect(seen).toEqual(['comment.create', 'comment.create']);
    expect(m.insertComment).not.toHaveBeenCalled();
  });
});

describe('DELETE /community/comments/:id', () => {
  it('deletes the authors own comment with 204, also while writes are paused', async () => {
    cleanups.push(
      registerCommunityWriteHook(() => {
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    m.deleteComment.mockResolvedValue(undefined);
    const response = await call('DELETE', `/community/comments/${COMMENT_ID}`);
    expect(response.statusCode).toBe(204);
    expect(m.deleteComment).toHaveBeenCalledWith(expect.anything(), COMMENT_ID, COMMUNITY_AUTHOR_ID);
  });

  it('404 without a profile or when the repository says not found', async () => {
    m.getAuthorByUserId.mockResolvedValue(null);
    expect((await call('DELETE', `/community/comments/${COMMENT_ID}`)).statusCode).toBe(404);
    m.getAuthorByUserId.mockResolvedValue(authorRow());
    m.deleteComment.mockRejectedValue(ApiError.notFound());
    expect((await call('DELETE', `/community/comments/${COMMENT_ID}`)).statusCode).toBe(404);
  });

  it('422 for a non-uuid id', async () => {
    expect((await call('DELETE', '/community/comments/nope')).statusCode).toBe(422);
  });
});

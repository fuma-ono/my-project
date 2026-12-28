/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-call, @typescript-eslint/no-unsafe-argument -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerCommunityWriteHook } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { encodeCommentCursor, encodeCursor } from '../../src/domain/communityPosts.js';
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

async function call(
  method: 'GET' | 'POST' | 'PUT' | 'DELETE',
  url: string,
  payload?: unknown,
  env: Record<string, string> = {},
) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key', ...env }),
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

/** The repository returns the like_count the page was sorted on next to each row. */
function listed(rows: ReturnType<typeof commentRow>[], likes: number[] = []) {
  return rows.map((row, index) => ({ ...row, sort_like_count: likes[index] ?? 0 }));
}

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
  m.getCommentLikeStats.mockResolvedValue(new Map());
  m.getReplyCounts.mockResolvedValue(new Map());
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
    m.listComments.mockResolvedValue(listed(rows));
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
    // No price keys; a top-level comment carries reply_count / like_count / liked_by_me (flag ON by default).
    for (const key of allKeys(json)) expect(key).not.toMatch(FORBIDDEN_PRICE_KEY_PATTERN);
    expect(json.items[0]).toMatchObject({ parent_comment_id: null, reply_count: 0, like_count: 0, liked_by_me: false });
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
      parentId: null,
      order: 'oldest',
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

  it('enforces the 200 character limit (code points) and non-empty text; unknown keys are 422', async () => {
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

const REPLY_ID = 'cccccccc-0000-4000-8000-0000000000a1';
const FIRST = { id: 'cccccccc-0000-4000-8000-000000000001', created_at: '2026-12-02T01:00:00.000001+00:00' };
const SECOND = { id: 'cccccccc-0000-4000-8000-000000000002', created_at: '2026-12-02T02:00:00.000002+00:00' };
const THIRD = { id: 'cccccccc-0000-4000-8000-000000000003', created_at: '2026-12-02T03:00:00.000003+00:00' };

describe('GET /community/posts/:id/comments - sort, reply_count, likes', () => {
  it('sort=latest asks for newest first and returns a cursor that only fits latest', async () => {
    m.listComments.mockResolvedValue(listed([commentRow(THIRD), commentRow(SECOND), commentRow(FIRST)]));
    const response = await call('GET', `/community/posts/${POST_ID}/comments?sort=latest&limit=2`);
    expect(response.statusCode).toBe(200);
    expect(m.listComments).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ order: 'latest', parentId: null }),
    );
    const cursor = response.json().next_cursor as string;
    expect(typeof cursor).toBe('string');
    expect((await call('GET', `/community/posts/${POST_ID}/comments?sort=latest&cursor=${cursor}`)).statusCode).toBe(
      200,
    );
    // The same cursor with another sort (or no sort) is a 422.
    expect((await call('GET', `/community/posts/${POST_ID}/comments?sort=popular&cursor=${cursor}`)).statusCode).toBe(
      422,
    );
    expect((await call('GET', `/community/posts/${POST_ID}/comments?cursor=${cursor}`)).statusCode).toBe(422);
  });

  it('sort=popular: like_count desc order from the repository, cursor carries the like count of the last item', async () => {
    m.listComments.mockResolvedValue(listed([commentRow(SECOND), commentRow(FIRST), commentRow(THIRD)], [5, 2, 2]));
    m.getCommentLikeStats.mockResolvedValue(
      new Map([
        [SECOND.id, { like_count: 5, liked_by_me: true }],
        [FIRST.id, { like_count: 2, liked_by_me: false }],
      ]),
    );
    const response = await call('GET', `/community/posts/${POST_ID}/comments?sort=popular&limit=2`);
    const json = response.json();
    expect(json.items.map((item: { id: string }) => item.id)).toEqual([SECOND.id, FIRST.id]);
    expect(json.items[0]).toMatchObject({ like_count: 5, liked_by_me: true });
    expect(json.items[1]).toMatchObject({ like_count: 2, liked_by_me: false });
    const next = await call(
      'GET',
      `/community/posts/${POST_ID}/comments?sort=popular&limit=2&cursor=${json.next_cursor}`,
    );
    expect(next.statusCode).toBe(200);
    expect(m.listComments).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({
        order: 'popular',
        cursor: { createdAt: FIRST.created_at, id: FIRST.id, likes: 2 },
      }),
    );
  });

  it('422 for an unknown sort and for a malformed popular cursor', async () => {
    expect((await call('GET', `/community/posts/${POST_ID}/comments?sort=oldest`)).statusCode).toBe(422);
    expect((await call('GET', `/community/posts/${POST_ID}/comments?sort=hot`)).statusCode).toBe(422);
    const noLikes = encodeCommentCursor('latest', { createdAt: FIRST.created_at, id: FIRST.id });
    expect((await call('GET', `/community/posts/${POST_ID}/comments?sort=popular&cursor=${noLikes}`)).statusCode).toBe(
      422,
    );
  });

  it('puts reply_count on top-level comments and no replies in the page', async () => {
    m.listComments.mockResolvedValue(listed([commentRow(FIRST), commentRow(SECOND)]));
    m.getReplyCounts.mockResolvedValue(new Map([[FIRST.id, 3]]));
    const json = (await call('GET', `/community/posts/${POST_ID}/comments`)).json();
    expect(json.items.map((item: { reply_count: number }) => item.reply_count)).toEqual([3, 0]);
    expect(m.getReplyCounts).toHaveBeenCalledWith(expect.anything(), [FIRST.id, SECOND.id], COMMUNITY_AUTHOR_ID, []);
  });

  it('keeps a deleted top-level comment reachable: a frame with its reply_count', async () => {
    m.listComments.mockResolvedValue(listed([commentRow({ ...FIRST, status: 'deleted_by_author' })]));
    m.getReplyCounts.mockResolvedValue(new Map([[FIRST.id, 2]]));
    const json = (await call('GET', `/community/posts/${POST_ID}/comments`)).json();
    expect(json.items[0]).toEqual({
      id: FIRST.id,
      state: 'DELETED_BY_AUTHOR',
      created_at: '2026-12-02T01:00:00Z',
      reply_count: 2,
    });
  });

  it('flag off: no like fields, no like reads, sort=popular is 422 SORT_DISABLED, sort=latest still works', async () => {
    const off = { COMMUNITY_COMMENT_LIKES_ENABLED: 'false' };
    m.listComments.mockResolvedValue(listed([commentRow(FIRST)]));
    const json = (await call('GET', `/community/posts/${POST_ID}/comments?sort=latest`, undefined, off)).json();
    expect(Object.keys(json.items[0])).not.toContain('like_count');
    expect(Object.keys(json.items[0])).not.toContain('liked_by_me');
    expect(m.getCommentLikeStats).not.toHaveBeenCalled();
    const popular = await call('GET', `/community/posts/${POST_ID}/comments?sort=popular`, undefined, off);
    expect(popular.statusCode).toBe(422);
    expect(popular.json().error.reason).toBe('SORT_DISABLED');
  });
});

describe('GET /community/comments/:id/replies', () => {
  beforeEach(() => {
    m.getCommentById.mockResolvedValue(commentRow({ id: FIRST.id }));
  });

  it('lists the replies oldest first, with parent_comment_id and no reply_count', async () => {
    m.listComments.mockResolvedValue(listed([commentRow({ id: REPLY_ID, created_at: SECOND.created_at })]));
    const response = await call('GET', `/community/comments/${FIRST.id}/replies`);
    expect(response.statusCode).toBe(200);
    const json = response.json();
    expect(json.items[0]).toMatchObject({ id: REPLY_ID, parent_comment_id: FIRST.id, like_count: 0 });
    expect(Object.keys(json.items[0])).not.toContain('reply_count');
    expect(m.listComments).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ parentId: FIRST.id, order: 'oldest', postId: POST_ID }),
    );
    expect(m.getReplyCounts).not.toHaveBeenCalled();
  });

  it('404 for a missing comment, a held comment of someone else, a blocked author, and an unviewable post', async () => {
    const url = `/community/comments/${FIRST.id}/replies`;
    m.getCommentById.mockResolvedValue(null);
    expect((await call('GET', url)).statusCode).toBe(404);
    m.getCommentById.mockResolvedValue(commentRow({ status: 'held' }));
    expect((await call('GET', url)).statusCode).toBe(404);
    m.getCommentById.mockResolvedValue(commentRow());
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('GET', url)).statusCode).toBe(404);
    m.listBlockedAuthorIds.mockResolvedValue([]);
    m.getPostById.mockResolvedValue(postRow({ status: 'hidden' }));
    expect((await call('GET', url)).statusCode).toBe(404);
    expect(m.listComments).not.toHaveBeenCalled();
  });

  it('422 for a bad cursor / limit / unknown query key (no sort on replies)', async () => {
    for (const query of ['cursor=xxx', 'limit=21', 'sort=latest']) {
      expect((await call('GET', `/community/comments/${FIRST.id}/replies?${query}`)).statusCode).toBe(422);
    }
  });
});

describe('POST /community/posts/:id/comments with parent_comment_id (reply)', () => {
  beforeEach(() => {
    m.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, user_id: OTHER_USER_ID }));
    m.hasBlocked.mockResolvedValue(false);
    m.insertReply.mockResolvedValue(REPLY_ID);
    m.getCommentById.mockImplementation((_client, id) =>
      Promise.resolve(
        id === REPLY_ID
          ? commentRow({ id: REPLY_ID, author_id: COMMUNITY_AUTHOR_ID })
          : commentRow({ id: FIRST.id, author_id: OTHER_AUTHOR_ID }),
      ),
    );
  });
  const url = `/community/posts/${POST_ID}/comments`;

  it('creates a reply through insertReply (201) and answers with parent_comment_id', async () => {
    const response = await call('POST', url, { body: '同意です', parent_comment_id: FIRST.id });
    expect(response.statusCode).toBe(201);
    expect(response.json()).toMatchObject({ id: REPLY_ID, parent_comment_id: FIRST.id, is_mine: true, like_count: 0 });
    expect(Object.keys(response.json())).not.toContain('reply_count');
    expect(m.insertReply).toHaveBeenCalledWith(
      expect.anything(),
      POST_ID,
      COMMUNITY_AUTHOR_ID,
      FIRST.id,
      '同意です',
      'published',
    );
    expect(m.insertComment).not.toHaveBeenCalled();
  });

  it('a top-level comment answers with parent_comment_id null and reply_count 0', async () => {
    m.insertComment.mockResolvedValue(REPLY_ID);
    const response = await call('POST', url, { body: 'x', parent_comment_id: null });
    expect(response.statusCode).toBe(201);
    expect(response.json()).toMatchObject({ parent_comment_id: null, reply_count: 0, liked_by_me: false });
    expect(m.insertReply).not.toHaveBeenCalled();
  });

  it('maps the parent errors from the SQL function: 404 missing, 422 reason INVALID_PARENT_COMMENT / PARENT_IS_REPLY', async () => {
    m.insertReply.mockRejectedValueOnce(new ApiError('VALIDATION_ERROR', 'no', { reason: 'PARENT_IS_REPLY' }));
    const reply = await call('POST', url, { body: 'x', parent_comment_id: FIRST.id });
    expect(reply.statusCode).toBe(422);
    expect(reply.json().error.reason).toBe('PARENT_IS_REPLY');
    m.insertReply.mockRejectedValueOnce(ApiError.notFound());
    expect((await call('POST', url, { body: 'x', parent_comment_id: FIRST.id })).statusCode).toBe(404);
  });

  it('404 when the parent is missing, by a blocked author, or the parent author blocked the replier; 422 for a non-uuid parent', async () => {
    m.getCommentById.mockResolvedValueOnce(null);
    expect((await call('POST', url, { body: 'x', parent_comment_id: FIRST.id })).statusCode).toBe(404);
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('POST', url, { body: 'x', parent_comment_id: FIRST.id })).statusCode).toBe(404);
    m.listBlockedAuthorIds.mockResolvedValue([]);
    m.hasBlocked.mockResolvedValue(true);
    expect((await call('POST', url, { body: 'x', parent_comment_id: FIRST.id })).statusCode).toBe(404);
    expect(m.insertReply).not.toHaveBeenCalled();
    expect((await call('POST', url, { body: 'x', parent_comment_id: 'nope' })).statusCode).toBe(422);
  });

  it('is guarded as comment.create like any comment', async () => {
    cleanups.push(
      registerCommunityWriteHook(() => {
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    expect((await call('POST', url, { body: 'x', parent_comment_id: FIRST.id })).statusCode).toBe(503);
    expect(m.insertReply).not.toHaveBeenCalled();
  });
});

describe('PUT / DELETE /community/comments/:id/like', () => {
  const likeUrl = `/community/comments/${FIRST.id}/like`;
  beforeEach(() => {
    m.getCommentById.mockResolvedValue(commentRow({ id: FIRST.id }));
    m.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, user_id: OTHER_USER_ID }));
    m.hasBlocked.mockResolvedValue(false);
    m.setCommentLike.mockResolvedValue(true);
    m.getCommentLikeStats.mockResolvedValue(new Map([[FIRST.id, { like_count: 4, liked_by_me: true }]]));
  });

  it('PUT is idempotent and returns the state and the count', async () => {
    const response = await call('PUT', likeUrl);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ liked: true, like_count: 4 });
    expect(m.setCommentLike).toHaveBeenCalledWith(expect.anything(), FIRST.id, COMMUNITY_USER_ID, true);
    m.setCommentLike.mockResolvedValue(false);
    expect((await call('PUT', likeUrl)).statusCode).toBe(200);
  });

  it('DELETE is idempotent, works for any state of the comment, and 404s only when it is gone', async () => {
    m.getCommentById.mockResolvedValue(commentRow({ id: FIRST.id, status: 'hidden' }));
    const response = await call('DELETE', likeUrl);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ liked: false, like_count: 4 });
    expect(m.setCommentLike).toHaveBeenCalledWith(expect.anything(), FIRST.id, COMMUNITY_USER_ID, false);
    m.getCommentById.mockResolvedValue(null);
    expect((await call('DELETE', likeUrl)).statusCode).toBe(404);
  });

  it('PUT 404: missing / unpublished comment, unviewable post, blocked either way', async () => {
    m.getCommentById.mockResolvedValue(null);
    expect((await call('PUT', likeUrl)).statusCode).toBe(404);
    m.getCommentById.mockResolvedValue(commentRow({ id: FIRST.id, status: 'hidden' }));
    expect((await call('PUT', likeUrl)).statusCode).toBe(404);
    m.getCommentById.mockResolvedValue(commentRow({ id: FIRST.id }));
    m.getPostById.mockResolvedValue(postRow({ status: 'hidden' }));
    expect((await call('PUT', likeUrl)).statusCode).toBe(404);
    m.getPostById.mockResolvedValue(postRow());
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('PUT', likeUrl)).statusCode).toBe(404);
    m.listBlockedAuthorIds.mockResolvedValue([]);
    m.hasBlocked.mockResolvedValue(true);
    expect((await call('PUT', likeUrl)).statusCode).toBe(404);
    expect(m.setCommentLike).not.toHaveBeenCalled();
  });

  it('works without a community profile and while writes are paused (NOT_STOPPED, no author needed)', async () => {
    m.getAuthorByUserId.mockResolvedValue(null);
    cleanups.push(
      registerCommunityWriteHook(() => {
        throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
      }),
    );
    expect((await call('PUT', likeUrl)).statusCode).toBe(200);
    expect((await call('DELETE', likeUrl)).statusCode).toBe(200);
  });

  it('flag off: both endpoints are 403 COMMENT_LIKES_DISABLED and touch nothing', async () => {
    const off = { COMMUNITY_COMMENT_LIKES_ENABLED: 'false' };
    for (const method of ['PUT', 'DELETE'] as const) {
      const response = await call(method, likeUrl, undefined, off);
      expect(response.statusCode).toBe(403);
      expect(response.json().error.reason).toBe('COMMENT_LIKES_DISABLED');
    }
    expect(m.setCommentLike).not.toHaveBeenCalled();
  });

  it('422 for a non-uuid id', async () => {
    expect((await call('PUT', '/community/comments/nope/like')).statusCode).toBe(422);
  });
});

/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-argument -- response bodies are read as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerCommunityWriteHook } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as noticesRepo from '../../src/repositories/communityNoticesRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import {
  authorRow,
  CAST,
  COMMENT_ID,
  commentRow,
  NON_PUBLIC_POST_STATES,
  OTHER_AUTHOR_ID,
  POST_ID,
  postRow,
} from '../helpers/communityFixtures.js';

/**
 * B6 permission matrix at route level (repositories mocked; JWT mocked; no DB). Complements the per-feature route tests:
 *   1. guest (no / bad JWT) is 401 on EVERY community route, and nothing reaches a repository;
 *   2. other users' resources are 404, never 403 (post edit / delete, comment delete, notice read, report target, block);
 *   3. frames for moderated posts have exactly {id, state, created_at} in the feed, the detail and the saved list;
 *   4. the guard order (terms -> account status -> hooks) with the REAL kill switch, and a denying hook has no side effect;
 *   5. the SQL limit error P0429 is mapped to 429 RATE_LIMITED with the reason, and nothing else is written.
 */
const TOKEN = 'eyJ.community-matrix.sig';
const ADMIN_KEY = 'k'.repeat(40);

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
vi.mock('../../src/repositories/communityPostsRepository.js', async (importOriginal) => {
  // Automock everything, but keep the real error mapping so P0404 / P0403 / P0429 are mapped by the production code.
  const actual = await importOriginal<typeof import('../../src/repositories/communityPostsRepository.js')>();
  const { vi: viMock } = await import('vitest');
  const mocked: Record<string, unknown> = {};
  for (const [name, value] of Object.entries(actual)) {
    mocked[name] = typeof value === 'function' && name !== 'throwMappedCommunityError' ? viMock.fn() : value;
  }
  return mocked;
});
vi.mock('../../src/repositories/communityModerationRepository.js');
vi.mock('../../src/repositories/communityNoticesRepository.js');
const settings: { value: string | null } = vi.hoisted(() => ({ value: 'open' }));
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve(settings.value),
  changeWriteMode: () => Promise.resolve('open'),
}));

beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
const cleanups: (() => void)[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
  for (const cleanup of cleanups.splice(0)) cleanup();
});

type Method = 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
async function build(): Promise<FastifyInstance> {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      ADMIN_API_KEY_OWNER: ADMIN_KEY,
    }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app;
}
async function call(method: Method, url: string, payload?: unknown, token: string | null = TOKEN) {
  const app = await build();
  return app.inject({
    method,
    url: `/api/v1${url}`,
    ...(token === null ? {} : { headers: { authorization: `Bearer ${token}` } }),
    ...(payload === undefined ? {} : { payload: payload as object }),
  });
}

const m = vi.mocked(repo);
const mm = vi.mocked(moderationRepo);
const mn = vi.mocked(noticesRepo);
const NOTICE_ID = '00000000-0000-4000-8000-0000000000aa';

beforeEach(() => {
  vi.resetAllMocks();
  settings.value = 'open';
  mm.loadFilterVocabulary.mockResolvedValue({ ngWords: [], urlAllow: [] });
  mm.listRecentAuthorTexts.mockResolvedValue([]);
  mm.recordHoldAction.mockResolvedValue(undefined);
  mm.listBlockedAuthors.mockResolvedValue([]);
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getPostById.mockResolvedValue(postRow());
  m.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, user_id: CAST.B.userId }));
  m.hasBlocked.mockResolvedValue(false);
  m.listPosts.mockResolvedValue([]);
  m.listComments.mockResolvedValue([]);
  m.listSavedPosts.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
  mn.listModerationNotices.mockResolvedValue({ rows: [], hasMore: false });
  mn.countUnreadModerationNotices.mockResolvedValue(0);
});

const allRepoFns = () =>
  [...Object.values(m), ...Object.values(mm), ...Object.values(mn)].filter((fn) => vi.isMockFunction(fn));

// ---------------------------------------------------------------------------------------------------------------
const COMMUNITY_ROUTES: [Method, string, object?][] = [
  ['GET', '/community/me'],
  ['PUT', '/community/me', { display_name: 'x' }],
  ['POST', '/community/terms/accept', { version: 1 }],
  ['GET', '/community/me/access'],
  ['GET', '/community/me/saves'],
  ['GET', '/community/me/blocks'],
  ['GET', '/community/me/notices'],
  ['PUT', `/community/me/notices/${NOTICE_ID}/read`],
  ['GET', '/community/posts'],
  ['POST', '/community/posts', { title: 't', body: 'b' }],
  ['GET', `/community/posts/${POST_ID}`],
  ['PATCH', `/community/posts/${POST_ID}`, { body: 'b' }],
  ['DELETE', `/community/posts/${POST_ID}`],
  ['GET', `/community/posts/${POST_ID}/comments`],
  ['POST', `/community/posts/${POST_ID}/comments`, { body: 'c' }],
  ['DELETE', `/community/comments/${COMMENT_ID}`],
  ['PUT', `/community/posts/${POST_ID}/like`],
  ['DELETE', `/community/posts/${POST_ID}/like`],
  ['PUT', `/community/posts/${POST_ID}/save`],
  ['DELETE', `/community/posts/${POST_ID}/save`],
  ['POST', '/community/reports', { target_type: 'post', target_id: POST_ID, reason: 'SPAM' }],
  ['PUT', `/community/blocks/${OTHER_AUTHOR_ID}`],
  ['DELETE', `/community/blocks/${OTHER_AUTHOR_ID}`],
];

describe('1. guest: 401 on every community route, nothing reaches a repository', () => {
  it.each(COMMUNITY_ROUTES)('%s %s without a JWT', async (method, url, payload) => {
    const response = await call(method, url, payload, null);
    expect(response.statusCode).toBe(401);
    for (const fn of allRepoFns()) expect(fn).not.toHaveBeenCalled();
  });

  it.each(COMMUNITY_ROUTES)('%s %s with a bad JWT', async (method, url, payload) => {
    expect((await call(method, url, payload, 'not-a-valid-token')).statusCode).toBe(401);
    for (const fn of allRepoFns()) expect(fn).not.toHaveBeenCalled();
  });

  it('the operator routes are not reachable with a user JWT (401 without the operator secret)', async () => {
    const app = await build();
    for (const [method, url] of [
      ['GET', '/admin/community/reports'],
      ['GET', '/admin/community/held'],
      ['POST', '/admin/community/actions'],
      ['GET', '/admin/community/kill-switch'],
      ['POST', '/admin/community/kill-switch'],
    ] as const) {
      const withUserJwt = await app.inject({
        method,
        url,
        headers: { authorization: `Bearer ${TOKEN}` },
        ...(method === 'POST' ? { payload: {} } : {}),
      });
      expect(withUserJwt.statusCode, `${method} ${url}`).toBe(401);
    }
  });
});

// ---------------------------------------------------------------------------------------------------------------
describe('2. other users resources are 404, never 403', () => {
  it('PATCH / DELETE of someone elses post (the SQL function says P0404 / not the author)', async () => {
    m.editPost.mockImplementation(() => repo.throwMappedCommunityError({ code: 'P0404' }));
    m.softDeletePost.mockResolvedValue(false);
    const edit = await call('PATCH', `/community/posts/${POST_ID}`, { body: 'x' });
    const del = await call('DELETE', `/community/posts/${POST_ID}`);
    expect([edit.statusCode, del.statusCode]).toEqual([404, 404]);
    expect(edit.json().error.code).toBe('NOT_FOUND');
  });

  it('DELETE of someone elses comment is 404 (the SQL function says P0404)', async () => {
    m.deleteComment.mockImplementation(() => repo.throwMappedCommunityError({ code: 'P0404' }));
    const response = await call('DELETE', `/community/comments/${COMMENT_ID}`);
    expect(response.statusCode).toBe(404);
  });

  it('a user with no community profile gets 404 (not 403) for delete of a post or a comment', async () => {
    m.getAuthorByUserId.mockResolvedValue(null);
    expect((await call('DELETE', `/community/posts/${POST_ID}`)).statusCode).toBe(404);
    expect((await call('DELETE', `/community/comments/${COMMENT_ID}`)).statusCode).toBe(404);
    expect(m.softDeletePost).not.toHaveBeenCalled();
    expect(m.deleteComment).not.toHaveBeenCalled();
  });

  it('another users notice and an unknown notice give the same 404 body', async () => {
    mn.markModerationNoticeRead.mockResolvedValue(null);
    const theirs = await call('PUT', `/community/me/notices/${NOTICE_ID}/read`);
    const unknown = await call('PUT', '/community/me/notices/00000000-0000-4000-8000-0000000000bb/read');
    expect(theirs.statusCode).toBe(404);
    expect(unknown.statusCode).toBe(404);
    expect(theirs.json().error).toEqual(unknown.json().error);
    // The repository is always asked with the CALLER'S user id, never one taken from the URL.
    expect(mn.markModerationNoticeRead.mock.calls.every((c) => c[1] === CAST.A.userId)).toBe(true);
  });

  it('a notices list is always scoped to the caller user id', async () => {
    await call('GET', '/community/me/notices');
    expect(mn.listModerationNotices).toHaveBeenCalledWith(expect.anything(), CAST.A.userId, expect.anything());
    expect(mn.countUnreadModerationNotices).toHaveBeenCalledWith(expect.anything(), CAST.A.userId);
  });

  it('a held post of someone else is 404 on detail, comments, like, save and comment-create', async () => {
    m.getPostById.mockResolvedValue(postRow({ status: 'held' }));
    for (const [method, url] of [
      ['GET', `/community/posts/${POST_ID}`],
      ['GET', `/community/posts/${POST_ID}/comments`],
      ['PUT', `/community/posts/${POST_ID}/like`],
      ['PUT', `/community/posts/${POST_ID}/save`],
    ] as const) {
      expect((await call(method, url)).statusCode, `${method} ${url}`).toBe(404);
    }
    expect((await call('POST', `/community/posts/${POST_ID}/comments`, { body: 'c' })).statusCode).toBe(404);
    expect(m.setReaction).not.toHaveBeenCalled();
    expect(m.insertComment).not.toHaveBeenCalled();
  });

  it('the owner sees their own held post as HELD (not 404)', async () => {
    m.getPostById.mockResolvedValue(postRow({ status: 'held', author_id: CAST.A.authorId }));
    const response = await call('GET', `/community/posts/${POST_ID}`);
    expect(response.statusCode).toBe(200);
    expect(response.json().state).toBe('HELD');
  });

  it('a report against a hidden / held target looks like a missing target (404)', async () => {
    for (const status of ['hidden', 'held', 'removed', 'deleted_by_author'] as const) {
      mm.getContentAuthor.mockResolvedValue({ author_id: OTHER_AUTHOR_ID, status });
      const response = await call('POST', '/community/reports', {
        target_type: 'post',
        target_id: POST_ID,
        reason: 'SPAM',
      });
      expect(response.statusCode, status).toBe(404);
    }
    expect(mm.insertReport).not.toHaveBeenCalled();
  });

  it('blocking an unknown author is 404 and nothing is stored', async () => {
    m.getAuthorById.mockResolvedValue(null);
    expect((await call('PUT', `/community/blocks/${OTHER_AUTHOR_ID}`)).statusCode).toBe(404);
    expect(mm.addBlock).not.toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------------------------------------------------------
describe('3. frames for moderated posts carry only {id, state, created_at}', () => {
  const FRAME_KEYS = ['created_at', 'id', 'state'];

  it.each(NON_PUBLIC_POST_STATES)(
    'status %s -> state %s in the detail, the feed and the saved list',
    async (status, state) => {
      m.getPostById.mockResolvedValue(postRow({ status, comment_count: 7, like_count: 9 }));
      m.listPosts.mockResolvedValue([postRow({ status })]);
      m.listSavedPosts.mockResolvedValue([
        { id: POST_ID, created_at: '2026-12-02T03:00:00+00:00', post: postRow({ status }) },
      ]);

      const detail = await call('GET', `/community/posts/${POST_ID}`);
      const feed = await call('GET', '/community/posts');
      const saves = await call('GET', '/community/me/saves');
      const frames: Record<string, unknown>[] = [detail.json(), feed.json().items[0], saves.json().items[0]];
      for (const frame of frames) {
        expect(Object.keys(frame).sort()).toEqual(FRAME_KEYS);
        expect(frame.state).toBe(state);
      }
    },
  );

  it('a hidden comment is a frame too; comments of a hidden post are not listed (404)', async () => {
    m.listComments.mockResolvedValue([{ ...commentRow({ status: 'hidden' }), sort_like_count: 0 }]);
    const listed = await call('GET', `/community/posts/${POST_ID}/comments`);
    expect(Object.keys(listed.json().items[0]).sort()).toEqual(FRAME_KEYS);
    m.getPostById.mockResolvedValue(postRow({ status: 'hidden' }));
    expect((await call('GET', `/community/posts/${POST_ID}/comments`)).statusCode).toBe(404);
  });

  it('a post by a blocked author is absent from the detail (404), like and comments; the feed query excludes them', async () => {
    m.listBlockedAuthorIds.mockResolvedValue([OTHER_AUTHOR_ID]);
    expect((await call('GET', `/community/posts/${POST_ID}`)).statusCode).toBe(404);
    expect((await call('PUT', `/community/posts/${POST_ID}/like`)).statusCode).toBe(404);
    expect((await call('GET', `/community/posts/${POST_ID}/comments`)).statusCode).toBe(404);
    expect(m.listPosts).not.toHaveBeenCalled();
    await call('GET', '/community/posts');
    expect(m.listPosts.mock.calls[0]![1]).toMatchObject({ excludeAuthorIds: [OTHER_AUTHOR_ID] });
  });
});

// ---------------------------------------------------------------------------------------------------------------
describe('4. guard order with the real kill switch', () => {
  const WRITES = [
    ['POST', '/community/posts', { title: 't', body: 'b' }],
    ['PATCH', `/community/posts/${POST_ID}`, { body: 'b' }],
    ['POST', `/community/posts/${POST_ID}/comments`, { body: 'c' }],
  ] as const;

  it.each(WRITES)(
    '%s %s: no terms -> 403 TERMS_NOT_ACCEPTED, and the hooks are not even asked',
    async (method, url, payload) => {
      const hook = vi.fn();
      cleanups.push(registerCommunityWriteHook(hook));
      settings.value = 'paused_all';
      m.getAuthorByUserId.mockResolvedValue(authorRow({ terms_version: null }));
      const response = await call(method, url, payload);
      expect(response.statusCode).toBe(403);
      expect(response.json().error.reason).toBe('TERMS_NOT_ACCEPTED');
      expect(hook).not.toHaveBeenCalled();
    },
  );

  it.each(WRITES)(
    '%s %s: a restricted account while paused is 403 ACCOUNT_RESTRICTED (built-in checks first)',
    async (method, url, payload) => {
      settings.value = 'paused_all';
      m.getAuthorByUserId.mockResolvedValue(authorRow({ status: 'suspended' }));
      const response = await call(method, url, payload);
      expect(response.statusCode).toBe(403);
      expect(response.json().error.reason).toBe('ACCOUNT_RESTRICTED');
    },
  );

  it.each(WRITES)('%s %s: paused_all -> 503 WRITES_PAUSED with no side effect', async (method, url, payload) => {
    settings.value = 'paused_all';
    const paused = await call(method, url, payload);
    expect(paused.statusCode).toBe(503);
    expect(paused.json().error.reason).toBe('WRITES_PAUSED');
    for (const fn of [m.insertPost, m.editPost, m.insertComment, m.fxPairExists, m.eventExists]) {
      expect(fn).not.toHaveBeenCalled();
    }
    expect(mm.loadFilterVocabulary).not.toHaveBeenCalled();
  });

  it('an extra hook runs after the built-in checks, gets the operation, and its denial stops the write', async () => {
    const seen: string[] = [];
    cleanups.push(
      registerCommunityWriteHook((context) => {
        seen.push(context.operation);
        if (context.operation === 'comment.create') {
          return Promise.reject(new Error('denied by test hook'));
        }
        return Promise.resolve();
      }),
    );
    m.insertPost.mockResolvedValue(POST_ID);
    await call('POST', '/community/posts', { title: 't', body: 'b' });
    const denied = await call('POST', `/community/posts/${POST_ID}/comments`, { body: 'c' });
    expect(seen).toEqual(['post.create', 'comment.create']);
    expect(denied.statusCode).toBe(500);
    expect(m.insertComment).not.toHaveBeenCalled();
  });

  it('likes, saves, own deletes and reading work while paused_all (never stopped)', async () => {
    settings.value = 'paused_all';
    m.setReaction.mockResolvedValue(true);
    m.softDeletePost.mockResolvedValue(true);
    const results = [
      (await call('PUT', `/community/posts/${POST_ID}/like`)).statusCode,
      (await call('PUT', `/community/posts/${POST_ID}/save`)).statusCode,
      (await call('DELETE', `/community/posts/${POST_ID}`)).statusCode,
      (await call('GET', '/community/posts')).statusCode,
    ];
    expect(results).toEqual([200, 200, 204, 200]);
  });
});

// ---------------------------------------------------------------------------------------------------------------
describe('5. P0429 is 429 RATE_LIMITED with the reason; the limit stops everything after it', () => {
  it.each(['DAILY_LIMIT', 'COOLDOWN'])('post create: %s', async (hint) => {
    m.insertPost.mockImplementation(() => repo.throwMappedCommunityError({ code: 'P0429', hint }));
    const response = await call('POST', '/community/posts', { title: 't', body: 'b' });
    expect(response.statusCode).toBe(429);
    expect(response.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: hint });
    expect(m.getPostById).not.toHaveBeenCalled();
  });

  it.each(['DAILY_LIMIT', 'PER_MINUTE_LIMIT', 'COOLDOWN'])('comment create: %s', async (hint) => {
    m.insertComment.mockImplementation(() => repo.throwMappedCommunityError({ code: 'P0429', hint }));
    const response = await call('POST', `/community/posts/${POST_ID}/comments`, { body: 'c' });
    expect(response.statusCode).toBe(429);
    expect(response.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: hint });
    expect(m.getCommentById).not.toHaveBeenCalled();
  });

  it('a P0429 without a hint still gives 429 with a generic reason; other SQL errors are not 429', async () => {
    m.insertPost.mockImplementation(() => repo.throwMappedCommunityError({ code: 'P0429' }));
    const generic = await call('POST', '/community/posts', { title: 't', body: 'b' });
    expect(generic.statusCode).toBe(429);
    expect(generic.json().error.reason).toBe('RATE_LIMITED');
    m.insertPost.mockImplementation(() => repo.throwMappedCommunityError({ code: '23505' }));
    expect((await call('POST', '/community/posts', { title: 't', body: 'b' })).statusCode).toBe(500);
  });

  it('edit: P0403 is 403 with the reason (your own post, but the window is over)', async () => {
    m.editPost.mockImplementation(() => repo.throwMappedCommunityError({ code: 'P0403', hint: 'EDIT_WINDOW_EXPIRED' }));
    const response = await call('PATCH', `/community/posts/${POST_ID}`, { body: 'x' });
    expect(response.statusCode).toBe(403);
    expect(response.json().error.reason).toBe('EDIT_WINDOW_EXPIRED');
  });

  it('the daily report limit is 429 and stores nothing', async () => {
    mm.countRecentReports.mockResolvedValue(20);
    const response = await call('POST', '/community/reports', {
      target_type: 'post',
      target_id: POST_ID,
      reason: 'SPAM',
    });
    expect(response.statusCode).toBe(429);
    expect(response.json().error.reason).toBe('DAILY_LIMIT');
    expect(mm.insertReport).not.toHaveBeenCalled();
  });
});

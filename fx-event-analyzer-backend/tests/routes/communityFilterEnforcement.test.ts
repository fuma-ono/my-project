/* eslint-disable @typescript-eslint/no-unsafe-member-access -- response bodies are read as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  checkCommunityContent,
  communityContentCheckCount,
  registerCommunityContentCheck,
} from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as noticesRepo from '../../src/repositories/communityNoticesRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import {
  authorRow,
  COMMENT_ID,
  COMMUNITY_USER_ID,
  commentRow,
  POST_ID,
  postRow,
} from '../helpers/communityFixtures.js';

/**
 * b5b: the filter on post / comment / edit / display name (rejects 422, holds 202), through B2's content-check
 * registry with B5's real check registered by the app. Repositories mocked; JWT mocked.
 */
const TOKEN = 'eyJ.community-filter.sig';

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
vi.mock('../../src/repositories/communityNoticesRepository.js');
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

async function call(method: 'POST' | 'PATCH' | 'PUT', url: string, payload: object) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app.inject({ method, url: `/api/v1${url}`, headers: { authorization: `Bearer ${TOKEN}` }, payload });
}

const m = vi.mocked(repo);
const mm = vi.mocked(moderationRepo);
const mn = vi.mocked(noticesRepo);

beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
  m.insertPost.mockResolvedValue(POST_ID);
  m.getPostById.mockResolvedValue(postRow({ author_id: authorRow().id }));
  m.editPost.mockResolvedValue(undefined);
  m.insertComment.mockResolvedValue(COMMENT_ID);
  m.getCommentById.mockResolvedValue(commentRow());
  m.hasBlocked.mockResolvedValue(false);
  m.getAuthorById.mockResolvedValue(authorRow({ id: 'aaaaaaaa-0000-4000-8000-000000000002' }));
  m.ensureAuthor.mockResolvedValue(authorRow());
  m.setAuthorDisplayName.mockResolvedValue(authorRow());
  mm.loadFilterVocabulary.mockResolvedValue({ ngWords: ['ばか'], urlAllow: ['example.com'] });
  mm.listRecentAuthorTexts.mockResolvedValue([]);
  mm.recordHoldAction.mockResolvedValue(undefined);
  mn.createModerationNotice.mockResolvedValue('notice-1');
});

const post = (title: string, body: string) => call('POST', '/community/posts', { title, body });
const comment = (body: string) => call('POST', `/community/posts/${POST_ID}/comments`, { body });

describe('posts: reject (422) for contacts, URLs and repeats', () => {
  it.each([
    ['LINE ID は abc です', 'FILTER_CONTACT'],
    ['詳細は https://evil.example.org へ', 'FILTER_URL'],
    ['telegram で配信中', 'FILTER_CONTACT'],
  ])('%s -> 422 %s, nothing is stored', async (text, reason) => {
    const response = await post('タイトル', text);
    expect(response.statusCode).toBe(422);
    expect(response.json().error).toMatchObject({ code: 'VALIDATION_ERROR', reason });
    expect(JSON.stringify(response.json())).not.toContain(text);
    expect(m.insertPost).not.toHaveBeenCalled();
  });

  it('a hit in the title counts too', async () => {
    expect((await post('LINE交換しよう', '本文')).statusCode).toBe(422);
  });

  it('allow-listed URLs pass', async () => {
    expect((await post('公式', 'https://example.com/news を参照')).statusCode).toBe(201);
  });

  it('the same text again is 422 FILTER_DUPLICATE', async () => {
    mm.listRecentAuthorTexts.mockResolvedValue(['ドル円の見方\n雇用統計の前の考え方']);
    const response = await post('ドル円の見方', '雇用統計の 前の考え方');
    expect(response.statusCode).toBe(422);
    expect(response.json().error.reason).toBe('FILTER_DUPLICATE');
    expect(mm.listRecentAuthorTexts).toHaveBeenCalledWith(expect.anything(), authorRow().id, 'post');
  });

  it('an unreadable vocabulary refuses the write with 503 FILTER_UNAVAILABLE (fail closed)', async () => {
    mm.loadFilterVocabulary.mockRejectedValue(new Error('db down'));
    const response = await post('t', 'b');
    expect(response.statusCode).toBe(503);
    expect(response.json().error.reason).toBe('FILTER_UNAVAILABLE');
    expect(m.insertPost).not.toHaveBeenCalled();
  });
});

describe('posts: NG words and definitive claims are created held (202), recorded, and the author is told', () => {
  it('an NG word -> 202, status held passed to the insert, hold recorded, notice post_held.filter to the AUTH user id', async () => {
    m.getPostById.mockResolvedValue(postRow({ author_id: authorRow().id, status: 'held' }));
    const response = await post('タイトル', 'お前はばかだ');
    expect(response.statusCode).toBe(202);
    expect(response.json().state).toBe('HELD');
    expect(m.insertPost).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ status: 'held' }));
    expect(mm.recordHoldAction).toHaveBeenCalledWith(expect.anything(), 'post', POST_ID, 'filter: NG_WORD');
    expect(mn.createModerationNotice).toHaveBeenCalledWith(expect.anything(), {
      userId: COMMUNITY_USER_ID, // author.user_id (auth), not community_authors.id
      noticeKey: 'post_held.filter',
      targetType: 'post',
      targetId: POST_ID,
    });
  });

  it('a definitive claim -> held; a clean post -> published (201, no hold record, no notice)', async () => {
    m.getPostById.mockResolvedValue(postRow({ author_id: authorRow().id, status: 'held' }));
    expect((await post('タイトル', '必ず儲かる手法です')).statusCode).toBe(202);
    expect(m.insertPost).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ status: 'held' }));
    vi.clearAllMocks();
    m.getPostById.mockResolvedValue(postRow({ author_id: authorRow().id }));
    m.insertPost.mockResolvedValue(POST_ID);
    mm.loadFilterVocabulary.mockResolvedValue({ ngWords: [], urlAllow: [] });
    mm.listRecentAuthorTexts.mockResolvedValue([]);
    m.getAuthorByUserId.mockResolvedValue(authorRow());
    m.getLatestTermsVersion.mockResolvedValue(null);
    m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
    const clean = await post('タイトル', '雇用統計の結果次第で動くと考えています');
    expect(clean.statusCode).toBe(201);
    expect(m.insertPost).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ status: 'published' }));
    expect(mm.recordHoldAction).not.toHaveBeenCalled();
    expect(mn.createModerationNotice).not.toHaveBeenCalled();
  });

  it('a failing notice or hold record never fails the post', async () => {
    m.getPostById.mockResolvedValue(postRow({ author_id: authorRow().id, status: 'held' }));
    mn.createModerationNotice.mockRejectedValue(new Error('x'));
    mm.recordHoldAction.mockRejectedValue(new Error('y'));
    expect((await post('タイトル', 'ばか')).statusCode).toBe(202);
  });
});

describe('comments', () => {
  it('contacts are rejected; an NG word is held (202) with no notice (there is no comment_held key)', async () => {
    expect((await comment('LINE ID 教えます')).statusCode).toBe(422);
    expect(m.insertComment).not.toHaveBeenCalled();
    m.getPostById.mockResolvedValue(postRow());
    m.getCommentById.mockResolvedValue(commentRow({ status: 'held' }));
    const held = await comment('ばかなコメント');
    expect(held.statusCode).toBe(202);
    expect(m.insertComment).toHaveBeenCalledWith(expect.anything(), POST_ID, authorRow().id, 'ばかなコメント', 'held');
    expect(mm.recordHoldAction).toHaveBeenCalledWith(expect.anything(), 'comment', COMMENT_ID, 'filter: NG_WORD');
    expect(mn.createModerationNotice).not.toHaveBeenCalled();
  });

  it('repeating the same comment is rejected', async () => {
    mm.listRecentAuthorTexts.mockResolvedValue(['同じコメント']);
    const response = await comment('同じ コメント');
    expect(response.statusCode).toBe(422);
    expect(response.json().error.reason).toBe('FILTER_DUPLICATE');
    expect(mm.listRecentAuthorTexts).toHaveBeenCalledWith(expect.anything(), authorRow().id, 'comment');
  });
});

describe('edits and display names: any hit is a 422 (never held, never a duplicate check)', () => {
  it('PATCH with a contact or an NG word is 422 and does not edit', async () => {
    for (const body of ['LINE ID は abc', 'ばか', '絶対に上がる']) {
      expect((await call('PATCH', `/community/posts/${POST_ID}`, { body })).statusCode, body).toBe(422);
    }
    expect(m.editPost).not.toHaveBeenCalled();
    expect((await call('PATCH', `/community/posts/${POST_ID}`, { body: '訂正しました' })).statusCode).toBe(200);
    expect(mm.listRecentAuthorTexts).not.toHaveBeenCalled();
  });

  it('PUT /community/me checks the display name', async () => {
    const bad = await call('PUT', '/community/me', { display_name: 'ばか太郎' });
    expect(bad.statusCode).toBe(422);
    expect(bad.json().error.reason).toBe('FILTER_NG_WORD');
    const contact = await call('PUT', '/community/me', { display_name: 'LINE ID abc' });
    expect(contact.json().error.reason).toBe('FILTER_CONTACT');
    expect(m.setAuthorDisplayName).not.toHaveBeenCalled();
    expect((await call('PUT', '/community/me', { display_name: '為替太郎' })).statusCode).toBe(200);
  });
});

describe('B2 content-check registry (B2 itself imports nothing of B5)', () => {
  it('with no check registered nothing is held and nothing is denied; checks combine (deny wins, hold sticks)', async () => {
    expect(communityContentCheckCount()).toBe(0);
    const context = {
      operation: 'post.create' as const,
      userId: 'u',
      author: null,
      supabase: {} as SupabaseClient,
      texts: ['x'],
    };
    expect((await checkCommunityContent(context)).status).toBe('published');

    const calls: string[] = [];
    const unregisterHold = registerCommunityContentCheck(() =>
      Promise.resolve({
        status: 'held',
        afterInsert: () => {
          calls.push('a');
          return Promise.resolve();
        },
      }),
    );
    const unregisterPass = registerCommunityContentCheck(() => Promise.resolve(undefined));
    const decision = await checkCommunityContent(context);
    expect(decision.status).toBe('held');
    await decision.afterInsert({ type: 'post', id: 'p' });
    expect(calls).toEqual(['a']);
    const unregisterDeny = registerCommunityContentCheck(() => Promise.reject(new ApiError('VALIDATION_ERROR', 'no')));
    await expect(checkCommunityContent(context)).rejects.toBeInstanceOf(ApiError);
    unregisterDeny();
    unregisterPass();
    unregisterHold();
    expect(communityContentCheckCount()).toBe(0);
  });
});

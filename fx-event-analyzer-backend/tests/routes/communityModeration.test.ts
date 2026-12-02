/* eslint-disable @typescript-eslint/no-unsafe-member-access -- response bodies are read as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { REPORT_DAILY_LIMIT, REPORT_REASONS } from '../../src/domain/communityModeration.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import {
  authorRow,
  COMMENT_ID,
  COMMUNITY_AUTHOR_ID,
  COMMUNITY_USER_ID,
  OTHER_AUTHOR_ID,
  POST_ID,
} from '../helpers/communityFixtures.js';

/** Reports and blocks (b5a). Repositories mocked (no DB); JWT mocked. */
const TOKEN = 'eyJ.community-moderation.sig';
const OTHER_USER_ID = '99999999-aaaa-4aaa-8aaa-000000000009';
const REPORT_ID = '99999999-0000-4000-8000-000000000001';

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

async function call(
  method: 'GET' | 'POST' | 'PUT' | 'DELETE',
  url: string,
  payload?: unknown,
  token: string | null = TOKEN,
) {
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
    headers: token === null ? {} : { authorization: `Bearer ${token}` },
    ...(payload === undefined ? {} : { payload: payload as object }),
  });
}

const m = vi.mocked(repo);
const mm = vi.mocked(moderationRepo);

beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, user_id: OTHER_USER_ID }));
  mm.countRecentReports.mockResolvedValue(0);
  mm.getContentAuthor.mockResolvedValue({ author_id: OTHER_AUTHOR_ID, status: 'published' });
  mm.insertReport.mockResolvedValue(REPORT_ID);
  mm.autoRestrictIfThreshold.mockResolvedValue(false);
  mm.addBlock.mockResolvedValue(undefined);
  mm.removeBlock.mockResolvedValue(undefined);
  mm.listBlockedAuthors.mockResolvedValue([]);
});

describe('authentication', () => {
  it.each([
    ['POST', '/community/reports'],
    ['PUT', `/community/blocks/${OTHER_AUTHOR_ID}`],
    ['DELETE', `/community/blocks/${OTHER_AUTHOR_ID}`],
    ['GET', '/community/me/blocks'],
    ['GET', '/community/me/access'],
  ] as const)('%s %s requires a JWT', async (method, url) => {
    expect((await call(method, url, undefined, null)).statusCode).toBe(401);
  });
});

describe('POST /community/reports', () => {
  const valid = { target_type: 'post', target_id: POST_ID, reason: 'SPAM' };

  it('accepts each of the six UI reasons', async () => {
    expect([...REPORT_REASONS]).toEqual([
      'SPAM',
      'HARASSMENT',
      'SOLICITATION_FRAUD',
      'PERSONAL_INFO',
      'INAPPROPRIATE',
      'OTHER',
    ]);
    for (const reason of REPORT_REASONS) {
      const response = await call('POST', '/community/reports', { ...valid, reason });
      expect(response.statusCode, reason).toBe(201);
      expect(response.json()).toEqual({ id: REPORT_ID, status: 'open' });
    }
    expect(mm.insertReport).toHaveBeenCalledWith(expect.anything(), {
      reporterId: COMMUNITY_USER_ID,
      targetType: 'post',
      targetId: POST_ID,
      reason: 'OTHER',
      note: null,
    });
  });

  it('rejects an unknown reason, an unknown target type, extra fields and a bad id with 422', async () => {
    for (const body of [
      { ...valid, reason: 'RUDE' },
      { ...valid, reason: 'spam' },
      { ...valid, target_type: 'poll' },
      { ...valid, extra: 1 },
      { ...valid, target_id: 'not-a-uuid' },
      { target_type: 'post', reason: 'SPAM' },
      { ...valid, note: 'あ'.repeat(301) },
    ]) {
      expect((await call('POST', '/community/reports', body)).statusCode, JSON.stringify(body)).toBe(422);
    }
    expect(mm.insertReport).not.toHaveBeenCalled();
  });

  it('stores an optional note (trimmed; empty = none)', async () => {
    await call('POST', '/community/reports', { ...valid, note: '  詳細  ' });
    expect(mm.insertReport).toHaveBeenLastCalledWith(expect.anything(), expect.objectContaining({ note: '詳細' }));
    await call('POST', '/community/reports', { ...valid, note: '   ' });
    expect(mm.insertReport).toHaveBeenLastCalledWith(expect.anything(), expect.objectContaining({ note: null }));
  });

  it('a duplicate report from the same reporter is 409 CONFLICT (ALREADY_REPORTED)', async () => {
    mm.insertReport.mockRejectedValue(
      new ApiError('CONFLICT', 'You have already reported this.', { reason: 'ALREADY_REPORTED' }),
    );
    const response = await call('POST', '/community/reports', valid);
    expect(response.statusCode).toBe(409);
    expect(response.json().error).toMatchObject({ code: 'CONFLICT', reason: 'ALREADY_REPORTED' });
  });

  it('own content cannot be reported (422 CANNOT_REPORT_OWN)', async () => {
    m.getAuthorById.mockResolvedValue(authorRow());
    mm.getContentAuthor.mockResolvedValue({ author_id: COMMUNITY_AUTHOR_ID, status: 'published' });
    const response = await call('POST', '/community/reports', valid);
    expect(response.statusCode).toBe(422);
    expect(response.json().error.reason).toBe('CANNOT_REPORT_OWN');
    expect(mm.insertReport).not.toHaveBeenCalled();
  });

  it('a missing or non-public target looks like 404 (no leak of hidden / held content)', async () => {
    mm.getContentAuthor.mockResolvedValue(null);
    expect((await call('POST', '/community/reports', valid)).statusCode).toBe(404);
    for (const status of ['held', 'hidden', 'removed', 'deleted_by_author']) {
      mm.getContentAuthor.mockResolvedValue({ author_id: OTHER_AUTHOR_ID, status });
      expect((await call('POST', '/community/reports', valid)).statusCode, status).toBe(404);
    }
    expect(mm.insertReport).not.toHaveBeenCalled();
  });

  it('reports a comment and a user (target_id is the author public id)', async () => {
    const comment = await call('POST', '/community/reports', {
      target_type: 'comment',
      target_id: COMMENT_ID,
      reason: 'HARASSMENT',
    });
    expect(comment.statusCode).toBe(201);
    expect(mm.getContentAuthor).toHaveBeenCalledWith(expect.anything(), 'comment', COMMENT_ID);
    const userReport = await call('POST', '/community/reports', {
      target_type: 'user',
      target_id: OTHER_AUTHOR_ID,
      reason: 'SOLICITATION_FRAUD',
    });
    expect(userReport.statusCode).toBe(201);
    m.getAuthorById.mockResolvedValue(null);
    expect(
      (await call('POST', '/community/reports', { target_type: 'user', target_id: OTHER_AUTHOR_ID, reason: 'SPAM' }))
        .statusCode,
    ).toBe(404);
  });

  it('is limited per day (429 RATE_LIMITED, reason DAILY_LIMIT)', async () => {
    mm.countRecentReports.mockResolvedValue(REPORT_DAILY_LIMIT);
    const response = await call('POST', '/community/reports', valid);
    expect(response.statusCode).toBe(429);
    expect(response.json().error).toMatchObject({ code: 'RATE_LIMITED', reason: 'DAILY_LIMIT' });
    expect(mm.insertReport).not.toHaveBeenCalled();
  });
});

describe('auto-restriction (3 distinct reporters)', () => {
  const valid = { target_type: 'post', target_id: POST_ID, reason: 'SPAM' };

  it('every report asks the SQL function with threshold 3; the answer is NOT shown to the reporter', async () => {
    mm.autoRestrictIfThreshold.mockResolvedValue(true);
    const response = await call('POST', '/community/reports', valid);
    expect(response.statusCode).toBe(201);
    expect(response.json()).toEqual({ id: REPORT_ID, status: 'open' });
    expect(mm.autoRestrictIfThreshold).toHaveBeenCalledWith(expect.anything(), 'post', POST_ID, 3);
    await call('POST', '/community/reports', { target_type: 'comment', target_id: COMMENT_ID, reason: 'SPAM' });
    expect(mm.autoRestrictIfThreshold).toHaveBeenLastCalledWith(expect.anything(), 'comment', COMMENT_ID, 3);
  });

  it('a report against a user never restricts content; a failed check never fails the report', async () => {
    await call('POST', '/community/reports', { target_type: 'user', target_id: OTHER_AUTHOR_ID, reason: 'SPAM' });
    expect(mm.autoRestrictIfThreshold).not.toHaveBeenCalled();
    mm.autoRestrictIfThreshold.mockRejectedValue(new Error('rpc failed'));
    expect((await call('POST', '/community/reports', valid)).statusCode).toBe(201);
  });

  it('a rejected duplicate does not count again (the check is not reached)', async () => {
    mm.insertReport.mockRejectedValue(new ApiError('CONFLICT', 'dup', { reason: 'ALREADY_REPORTED' }));
    await call('POST', '/community/reports', valid);
    expect(mm.autoRestrictIfThreshold).not.toHaveBeenCalled();
  });
});

describe('blocks (the :user_id is community_authors.id; the blocks table stores user ids)', () => {
  it('PUT blocks the AUTH user id of that author, idempotently', async () => {
    const response = await call('PUT', `/community/blocks/${OTHER_AUTHOR_ID}`);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ blocked: true });
    expect(mm.addBlock).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, OTHER_USER_ID);
  });

  it('DELETE unblocks', async () => {
    const response = await call('DELETE', `/community/blocks/${OTHER_AUTHOR_ID}`);
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ blocked: false });
    expect(mm.removeBlock).toHaveBeenCalledWith(expect.anything(), COMMUNITY_USER_ID, OTHER_USER_ID);
  });

  it('you cannot block yourself (422) and an unknown / erased author is 404', async () => {
    m.getAuthorById.mockResolvedValue(authorRow());
    const self = await call('PUT', `/community/blocks/${COMMUNITY_AUTHOR_ID}`);
    expect(self.statusCode).toBe(422);
    expect(self.json().error.reason).toBe('CANNOT_BLOCK_SELF');
    m.getAuthorById.mockResolvedValue(null);
    expect((await call('PUT', `/community/blocks/${OTHER_AUTHOR_ID}`)).statusCode).toBe(404);
    m.getAuthorById.mockResolvedValue({ ...authorRow({ id: OTHER_AUTHOR_ID }), user_id: null as unknown as string });
    expect((await call('PUT', `/community/blocks/${OTHER_AUTHOR_ID}`)).statusCode).toBe(404);
    expect(mm.addBlock).not.toHaveBeenCalled();
  });

  it('rejects a non-uuid id with 422', async () => {
    expect((await call('PUT', '/community/blocks/abc')).statusCode).toBe(422);
  });

  it('GET /community/me/blocks lists id and display name only (no user id, no email)', async () => {
    mm.listBlockedAuthors.mockResolvedValue([
      { id: OTHER_AUTHOR_ID, display_name: 'ユーザー0002', blocked_at: '2026-12-02T01:00:00+00:00' },
    ]);
    const response = await call('GET', '/community/me/blocks');
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      items: [{ id: OTHER_AUTHOR_ID, display_name: 'ユーザー0002', blocked_at: '2026-12-02T01:00:00Z' }],
    });
  });
});

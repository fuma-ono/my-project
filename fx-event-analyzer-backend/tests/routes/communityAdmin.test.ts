/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment -- response bodies are read as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { configuredAdminSecrets, matchesAdminSecret } from '../../src/auth/adminKey.js';
import { loadEnv } from '../../src/config/env.js';
import { NOTICE_BASE_KEYS } from '../../src/domain/communityNotices.js';
import { buildActionReason, noticeFor } from '../../src/domain/communityModeration.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as noticesRepo from '../../src/repositories/communityNoticesRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, COMMENT_ID, OTHER_AUTHOR_ID, POST_ID } from '../helpers/communityFixtures.js';

/** BASIC /admin (b5a): owner-secret authentication and the action API. */
const KEY = 'a'.repeat(32) + '-owner-secret';
const NEXT_KEY = 'b'.repeat(40);
const AUTH_USER_OF_AUTHOR = '99999999-aaaa-4aaa-8aaa-000000000009';
const REPORT_ID = '99999999-0000-4000-8000-000000000001';

vi.mock('../../src/repositories/communityPostsRepository.js');
vi.mock('../../src/repositories/communityModerationRepository.js');
vi.mock('../../src/repositories/communityNoticesRepository.js');
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve('open'),
  changeWriteMode: () => Promise.resolve('open'),
}));

beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function makeApp(env: Record<string, string> = { ADMIN_API_KEY_OWNER: KEY }) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key', ...env }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app;
}

function admin(
  app: FastifyInstance,
  method: 'GET' | 'POST',
  url: string,
  payload?: unknown,
  headers: Record<string, string> = { 'x-admin-api-key': KEY },
) {
  return app.inject({
    method,
    url: `/admin${url}`,
    headers,
    ...(payload === undefined ? {} : { payload: payload as object }),
  });
}

const m = vi.mocked(repo);
const mm = vi.mocked(moderationRepo);
const mn = vi.mocked(noticesRepo);

beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorById.mockResolvedValue(authorRow({ id: OTHER_AUTHOR_ID, user_id: AUTH_USER_OF_AUTHOR }));
  mm.listOpenReports.mockResolvedValue([{ report_id: REPORT_ID, target_body: '本文' }]);
  mm.listHeldContent.mockResolvedValue({ posts: [], comments: [] });
  mm.applyContentAction.mockResolvedValue({
    previous_status: 'published',
    new_status: 'hidden',
    author_id: OTHER_AUTHOR_ID,
  });
  mm.applyUserAction.mockResolvedValue({
    previous_status: 'active',
    new_status: 'suspended',
    user_id: AUTH_USER_OF_AUTHOR,
  });
  mm.dismissReport.mockResolvedValue(undefined);
  mn.createModerationNotice.mockResolvedValue('notice-1');
});

describe('authentication: the owner secret (X-Admin-Api-Key), outside the JWT hook', () => {
  const routes: ['GET' | 'POST', string, unknown?][] = [
    ['GET', '/community/reports'],
    ['GET', '/community/held'],
    ['GET', '/community/kill-switch'],
    ['POST', '/community/actions', { action: 'dismiss_report', report_id: REPORT_ID }],
    ['POST', '/community/kill-switch', { write_mode: 'open' }],
  ];

  it.each(routes)('%s %s without a secret is 401', async (method, url, body) => {
    const app = await makeApp();
    const response = await admin(app, method, url, body, {});
    expect(response.statusCode).toBe(401);
    expect(response.json().error.code).toBe('UNAUTHORIZED');
  });

  it.each(routes)('%s %s with a wrong secret (or a user JWT in Authorization) is 401', async (method, url, body) => {
    const app = await makeApp();
    expect((await admin(app, method, url, body, { 'x-admin-api-key': 'wrong' })).statusCode).toBe(401);
    expect((await admin(app, method, url, body, { 'x-admin-api-key': KEY.slice(0, -1) })).statusCode).toBe(401);
    expect((await admin(app, method, url, body, { authorization: `Bearer ${KEY}` })).statusCode).toBe(401);
  });

  it('works with the secret; nothing is read before it is checked', async () => {
    const app = await makeApp();
    expect((await admin(app, 'GET', '/community/reports')).statusCode).toBe(200);
    expect(mm.listOpenReports).toHaveBeenCalledTimes(1);
    const denied = await makeApp();
    await admin(denied, 'GET', '/community/reports', undefined, {});
    expect(mm.listOpenReports).toHaveBeenCalledTimes(1);
  });

  it('accepts the NEXT secret while rotating, and both at once', async () => {
    const app = await makeApp({ ADMIN_API_KEY_OWNER: KEY, ADMIN_API_KEY_OWNER_NEXT: NEXT_KEY });
    expect((await admin(app, 'GET', '/community/reports', undefined, { 'x-admin-api-key': KEY })).statusCode).toBe(200);
    expect((await admin(app, 'GET', '/community/reports', undefined, { 'x-admin-api-key': NEXT_KEY })).statusCode).toBe(
      200,
    );
  });

  it('is disabled (401 always) when no secret is configured, or when it is shorter than 32 characters', async () => {
    for (const env of [{}, { ADMIN_API_KEY_OWNER: '' }, { ADMIN_API_KEY_OWNER: 'short' }]) {
      const app = await makeApp(env);
      for (const header of [
        {},
        { 'x-admin-api-key': '' },
        { 'x-admin-api-key': 'short' },
        { 'x-admin-api-key': KEY },
      ]) {
        expect((await admin(app, 'GET', '/community/reports', undefined, header)).statusCode).toBe(401);
      }
    }
  });

  it('unit: secrets of 32+ characters only; constant-time comparison helper', () => {
    expect(
      configuredAdminSecrets({ ADMIN_API_KEY_OWNER: 'x'.repeat(31), ADMIN_API_KEY_OWNER_NEXT: 'y'.repeat(32) }),
    ).toEqual(['y'.repeat(32)]);
    expect(matchesAdminSecret(KEY, [KEY])).toBe(true);
    expect(matchesAdminSecret(KEY, [])).toBe(false);
    expect(matchesAdminSecret(undefined, [KEY])).toBe(false);
    expect(matchesAdminSecret('', [KEY])).toBe(false);
  });
});

describe('POST /admin/community/actions on posts and comments', () => {
  it('hide: applies the action as the owner, records the reason code, and notifies the AUTH user id', async () => {
    const app = await makeApp();
    const response = await admin(app, 'POST', '/community/actions', {
      action: 'hide',
      target_type: 'post',
      target_id: POST_ID,
      reason_code: 'spam',
      note: '宣伝',
      report_id: REPORT_ID,
    });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      action: 'hide',
      previous_status: 'published',
      new_status: 'hidden',
      notice_sent: true,
    });
    expect(mm.applyContentAction).toHaveBeenCalledWith(expect.anything(), {
      action: 'hide',
      targetType: 'post',
      targetId: POST_ID,
      actor: 'owner',
      reason: 'spam: 宣伝',
      reportId: REPORT_ID,
      requestId: expect.any(String),
      isOwner: true,
    });
    expect(mn.createModerationNotice).toHaveBeenCalledWith(expect.anything(), {
      userId: AUTH_USER_OF_AUTHOR, // profiles.id, NOT community_authors.id
      noticeKey: 'post_hidden.spam',
      targetType: 'post',
      targetId: POST_ID,
    });
    expect(mn.createModerationNotice.mock.calls[0]?.[1].userId).not.toBe(OTHER_AUTHOR_ID);
  });

  it('remove comment / restore post / approve held post', async () => {
    const app = await makeApp();
    mm.applyContentAction.mockResolvedValue({
      previous_status: 'published',
      new_status: 'removed',
      author_id: OTHER_AUTHOR_ID,
    });
    await admin(app, 'POST', '/community/actions', {
      action: 'remove',
      target_type: 'comment',
      target_id: COMMENT_ID,
      reason_code: 'harassment',
    });
    expect(mn.createModerationNotice).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({ noticeKey: 'comment_removed.harassment', targetType: 'comment' }),
    );
    mm.applyContentAction.mockResolvedValue({
      previous_status: 'held',
      new_status: 'published',
      author_id: OTHER_AUTHOR_ID,
    });
    const approve = await admin(app, 'POST', '/community/actions', {
      action: 'approve',
      target_type: 'post',
      target_id: POST_ID,
    });
    expect(approve.json().new_status).toBe('published');
    expect(mn.createModerationNotice).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({ noticeKey: 'post_restored' }),
    );
    await admin(app, 'POST', '/community/actions', { action: 'restore', target_type: 'post', target_id: POST_ID });
    expect(mm.applyContentAction).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({ action: 'restore', reason: 'other' }),
    );
  });

  it('a notice failure never undoes the action (200, notice_sent false)', async () => {
    mn.createModerationNotice.mockRejectedValue(new Error('insert failed'));
    const app = await makeApp();
    const response = await admin(app, 'POST', '/community/actions', {
      action: 'hide',
      target_type: 'post',
      target_id: POST_ID,
      reason_code: 'other',
    });
    expect(response.statusCode).toBe(200);
    expect(response.json().notice_sent).toBe(false);
  });

  it('a transition that is not allowed is 409 CONFLICT; an unknown target is 404', async () => {
    const app = await makeApp();
    mm.applyContentAction.mockRejectedValue(new ApiError('CONFLICT', 'not possible', { reason: 'INVALID_TRANSITION' }));
    expect(
      (await admin(app, 'POST', '/community/actions', { action: 'approve', target_type: 'post', target_id: POST_ID }))
        .statusCode,
    ).toBe(409);
    mm.applyContentAction.mockRejectedValue(ApiError.notFound());
    expect(
      (
        await admin(app, 'POST', '/community/actions', {
          action: 'hide',
          target_type: 'post',
          target_id: POST_ID,
          reason_code: 'other',
        })
      ).statusCode,
    ).toBe(404);
    expect(mn.createModerationNotice).not.toHaveBeenCalled();
  });

  it('combinations that make no sense are 422 and touch nothing', async () => {
    const app = await makeApp();
    for (const body of [
      { action: 'ban', target_type: 'post', target_id: POST_ID },
      { action: 'hide', target_type: 'user', target_id: OTHER_AUTHOR_ID },
      { action: 'approve', target_type: 'user', target_id: OTHER_AUTHOR_ID },
      { action: 'hide' },
      { action: 'dismiss_report' },
      { action: 'hide', target_type: 'post', target_id: 'nope' },
      { action: 'delete', target_type: 'post', target_id: POST_ID },
      { action: 'hide', target_type: 'post', target_id: POST_ID, reason_code: 'rude' },
      { action: 'hide', target_type: 'post', target_id: POST_ID, extra: true },
    ]) {
      expect((await admin(app, 'POST', '/community/actions', body)).statusCode, JSON.stringify(body)).toBe(422);
    }
    expect(mm.applyContentAction).not.toHaveBeenCalled();
    expect(mm.applyUserAction).not.toHaveBeenCalled();
  });
});

describe('POST /admin/community/actions on users and reports', () => {
  it('suspend: status change as the owner; the AUTH user id gets user_suspended.<reason>', async () => {
    const app = await makeApp();
    const response = await admin(app, 'POST', '/community/actions', {
      action: 'suspend',
      target_type: 'user',
      target_id: OTHER_AUTHOR_ID,
      reason_code: 'harassment',
    });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      action: 'suspend',
      previous_status: 'active',
      new_status: 'suspended',
      notice_sent: true,
    });
    expect(mm.applyUserAction).toHaveBeenCalledWith(expect.anything(), {
      action: 'suspend',
      authorId: OTHER_AUTHOR_ID,
      actor: 'owner',
      reason: 'harassment',
      reportId: null,
      requestId: expect.any(String),
      isOwner: true,
    });
    expect(mn.createModerationNotice).toHaveBeenCalledWith(expect.anything(), {
      userId: AUTH_USER_OF_AUTHOR,
      noticeKey: 'user_suspended.harassment',
      targetType: 'user',
      targetId: OTHER_AUTHOR_ID,
    });
  });

  it('reinstating a user sends no notice (no key for it)', async () => {
    mm.applyUserAction.mockResolvedValue({
      previous_status: 'suspended',
      new_status: 'active',
      user_id: AUTH_USER_OF_AUTHOR,
    });
    const app = await makeApp();
    const response = await admin(app, 'POST', '/community/actions', {
      action: 'restore',
      target_type: 'user',
      target_id: OTHER_AUTHOR_ID,
    });
    expect(response.json().notice_sent).toBe(false);
    expect(mn.createModerationNotice).not.toHaveBeenCalled();
  });

  it('dismiss_report records the report and sends no notice to anyone (the reporter is never told)', async () => {
    const app = await makeApp();
    const response = await admin(app, 'POST', '/community/actions', {
      action: 'dismiss_report',
      report_id: REPORT_ID,
      note: '問題なし',
    });
    expect(response.statusCode).toBe(200);
    expect(mm.dismissReport).toHaveBeenCalledWith(
      expect.anything(),
      REPORT_ID,
      'owner',
      'other: 問題なし',
      expect.any(String),
    );
    expect(mn.createModerationNotice).not.toHaveBeenCalled();
  });
});

describe('lists', () => {
  it('GET reports paginates with limit / offset and rejects bad values', async () => {
    const app = await makeApp();
    const ok = await admin(app, 'GET', '/community/reports?limit=10&offset=20');
    expect(ok.statusCode).toBe(200);
    expect(mm.listOpenReports).toHaveBeenCalledWith(expect.anything(), 10, 20);
    expect((await admin(app, 'GET', '/community/reports?limit=500')).statusCode).toBe(422);
  });

  it('GET held lists held posts and comments', async () => {
    const app = await makeApp();
    expect((await admin(app, 'GET', '/community/held')).json()).toEqual({ posts: [], comments: [] });
  });
});

describe('notice keys use B8 base keys', () => {
  it('every base key B5 can produce is one of B8 NOTICE_BASE_KEYS', () => {
    const produced = new Set<string>();
    for (const action of ['hold', 'hide', 'remove', 'restore', 'approve', 'warn', 'mute', 'suspend', 'ban'] as const) {
      for (const target of ['post', 'comment', 'user'] as const) {
        const plan = noticeFor(action, target, 'spam');
        if (plan !== null) produced.add(plan.noticeKey.split('.')[0]!);
      }
    }
    for (const key of produced) expect(NOTICE_BASE_KEYS as readonly string[]).toContain(key);
    expect(noticeFor('hold', 'post', 'filter')).toEqual({ noticeKey: 'post_held.filter', targetType: 'post' });
    expect(noticeFor('hold', 'comment', 'filter')).toBeNull();
  });

  it('the reason text is "<code>[: <note>]" within 300 characters', () => {
    expect(buildActionReason(undefined, undefined)).toBe('other');
    expect(buildActionReason('spam', '  ')).toBe('spam');
    expect([...buildActionReason('spam', 'あ'.repeat(400))].length).toBe(300);
  });
});

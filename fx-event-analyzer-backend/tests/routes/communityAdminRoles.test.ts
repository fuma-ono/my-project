/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-argument -- response bodies are read as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import {
  DELEGATE_SCOPES,
  generateDelegateToken,
  hashDelegateToken,
  OWNER_ONLY_SCOPES,
} from '../../src/domain/communityAdminRoles.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as tokensRepo from '../../src/repositories/communityAdminTokensRepository.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as noticesRepo from '../../src/repositories/communityNoticesRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, COMMENT_ID, OTHER_AUTHOR_ID, POST_ID } from '../helpers/communityFixtures.js';

/** B11: roles (owner / one delegate token) of /admin/community/*: the operation x role table, token states, rate limits. */
const OWNER_KEY = 'o'.repeat(40);
const PEPPER = 'p'.repeat(40);
const TOKEN_ID = '99999999-0000-4000-8000-0000000000aa';
const REPORT_ID = '99999999-0000-4000-8000-000000000001';
const AUTH_USER_OF_AUTHOR = '99999999-aaaa-4aaa-8aaa-000000000009';
const writeMode = vi.hoisted(() => ({ change: vi.fn() }));

vi.mock('../../src/repositories/communityPostsRepository.js');
vi.mock('../../src/repositories/communityModerationRepository.js');
vi.mock('../../src/repositories/communityNoticesRepository.js');
vi.mock('../../src/repositories/communityAdminTokensRepository.js');
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve('open'),
  changeWriteMode: writeMode.change,
}));

beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function makeApp(env: Record<string, string> = { ADMIN_API_KEY_OWNER: OWNER_KEY, ADMIN_TOKEN_PEPPER: PEPPER }) {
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

const m = vi.mocked(repo);
const mm = vi.mocked(moderationRepo);
const mn = vi.mocked(noticesRepo);
const mt = vi.mocked(tokensRepo);

/** A stored token row for `token`, valid for 30 days unless overridden. */
function tokenRow(token: string, overrides: Partial<tokensRepo.StoredAdminToken> = {}): tokensRepo.StoredAdminToken {
  return {
    id: TOKEN_ID,
    token_hash: hashDelegateToken(token, PEPPER),
    scopes: [...DELEGATE_SCOPES],
    expires_at: new Date(Date.now() + 30 * 86_400_000).toISOString(),
    revoked_at: null,
    ...overrides,
  };
}

let token: string;
beforeEach(() => {
  vi.resetAllMocks();
  token = generateDelegateToken();
  mt.findAdminTokenByHash.mockImplementation((_s, hash) =>
    Promise.resolve(hash === hashDelegateToken(token, PEPPER) ? tokenRow(token) : null),
  );
  mt.touchAdminToken.mockResolvedValue(undefined);
  mt.recordAdminAccess.mockResolvedValue(undefined);
  mt.listAuditLog.mockResolvedValue([]);
  mt.listAdminTokens.mockResolvedValue([]);
  mt.revokeAdminToken.mockResolvedValue(undefined);
  mt.createAdminToken.mockResolvedValue({ id: TOKEN_ID, expires_at: '2027-01-01T00:00:00.000Z' });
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
  writeMode.change.mockReset();
  writeMode.change.mockResolvedValue('open');
});

type Role = 'owner' | 'delegate';
const headers = (role: Role): Record<string, string> =>
  role === 'owner' ? { 'x-admin-api-key': OWNER_KEY } : { 'x-community-admin-token': token };

function call(
  app: FastifyInstance,
  role: Role | Record<string, string>,
  method: 'GET' | 'POST' | 'DELETE',
  url: string,
  payload?: object,
) {
  return app.inject({
    method,
    url: `/admin${url}`,
    headers: typeof role === 'string' ? headers(role) : role,
    ...(payload === undefined ? {} : { payload }),
  });
}

describe('delegate token authentication', () => {
  it('a valid token works (X-Community-Admin-Token), touches last_used_at, and never reaches the JWT hook', async () => {
    const app = await makeApp();
    const response = await call(app, 'delegate', 'GET', '/community/reports');
    expect(response.statusCode).toBe(200);
    expect(mt.touchAdminToken).toHaveBeenCalledWith(expect.anything(), TOKEN_ID);
  });

  it('the stored hash is looked up, never the plain token', async () => {
    const app = await makeApp();
    await call(app, 'delegate', 'GET', '/community/reports');
    const lookedUp = mt.findAdminTokenByHash.mock.calls[0]?.[1];
    expect(lookedUp).toBe(hashDelegateToken(token, PEPPER));
    expect(lookedUp).not.toContain(token);
    expect(lookedUp).toMatch(/^[0-9a-f]{64}$/);
  });

  it.each([
    ['unknown token', () => ({ 'x-community-admin-token': generateDelegateToken() })],
    ['malformed token', () => ({ 'x-community-admin-token': 'not-a-token' })],
    ['empty token', () => ({ 'x-community-admin-token': '' })],
    ['token in Authorization', () => ({ authorization: `Bearer ${token}` })],
    ['no credential', () => ({})],
    ['owner key sent as the delegate token', () => ({ 'x-community-admin-token': OWNER_KEY })],
    ['delegate token sent as the owner key', () => ({ 'x-admin-api-key': token })],
    [
      'a wrong owner key together with a valid token',
      () => ({ 'x-admin-api-key': 'x'.repeat(40), 'x-community-admin-token': token }),
    ],
  ])('%s is 401', async (_name, build) => {
    const app = await makeApp();
    const response = await call(app, build(), 'GET', '/community/reports');
    expect(response.statusCode).toBe(401);
    expect(response.json().error.code).toBe('UNAUTHORIZED');
    expect(mm.listOpenReports).not.toHaveBeenCalled();
  });

  it('an expired token is 401', async () => {
    mt.findAdminTokenByHash.mockResolvedValue(
      tokenRow(token, { expires_at: new Date(Date.now() - 1000).toISOString() }),
    );
    const app = await makeApp();
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(401);
  });

  it('a revoked token is 401 at once (revoked_at set)', async () => {
    const app = await makeApp();
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(200);
    mt.findAdminTokenByHash.mockResolvedValue(tokenRow(token, { revoked_at: new Date().toISOString() }));
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(401);
  });

  it('a stored hash that differs from the computed one is 401 (constant-time compare of the hashes)', async () => {
    mt.findAdminTokenByHash.mockResolvedValue(tokenRow(token, { token_hash: 'f'.repeat(64) }));
    const app = await makeApp();
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(401);
  });

  it('without ADMIN_TOKEN_PEPPER (or a short one) no delegate token is accepted; the owner still works', async () => {
    for (const env of [
      { ADMIN_API_KEY_OWNER: OWNER_KEY },
      { ADMIN_API_KEY_OWNER: OWNER_KEY, ADMIN_TOKEN_PEPPER: 'short' },
    ]) {
      const app = await makeApp(env);
      expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(401);
      expect((await call(app, 'owner', 'GET', '/community/reports')).statusCode).toBe(200);
    }
    expect(mt.findAdminTokenByHash).not.toHaveBeenCalled();
  });

  it('a DB error while checking the token is never "allowed" (500)', async () => {
    mt.findAdminTokenByHash.mockRejectedValue(new Error('db down'));
    const app = await makeApp();
    const response = await call(app, 'delegate', 'GET', '/community/reports');
    expect(response.statusCode).toBe(500);
    expect(mm.listOpenReports).not.toHaveBeenCalled();
  });

  it('a failure to update last_used_at does not block the request', async () => {
    mt.touchAdminToken.mockRejectedValue(new Error('db down'));
    const app = await makeApp();
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(200);
  });
});

describe('operation x role table (admin_design.txt chapter 2)', () => {
  const target = { target_type: 'post', target_id: POST_ID };
  const user = { target_type: 'user', target_id: OTHER_AUTHOR_ID };

  // [name, method, url, payload, delegate status, owner status]
  const table: [string, 'GET' | 'POST', string, object | undefined, number, number][] = [
    ['read reports', 'GET', '/community/reports', undefined, 200, 200],
    ['read held', 'GET', '/community/held', undefined, 200, 200],
    ['hide a post', 'POST', '/community/actions', { action: 'hide', ...target, reason_code: 'spam' }, 200, 200],
    ['restore a post', 'POST', '/community/actions', { action: 'restore', ...target }, 200, 200],
    ['approve a held post', 'POST', '/community/actions', { action: 'approve', ...target }, 200, 200],
    ['dismiss a report', 'POST', '/community/actions', { action: 'dismiss_report', report_id: REPORT_ID }, 200, 200],
    ['warn (fixed notice)', 'POST', '/community/actions', { action: 'warn', ...user, reason_code: 'spam' }, 200, 200],
    [
      'suspend for 7 days',
      'POST',
      '/community/actions',
      { action: 'suspend', ...user, reason_code: 'spam', duration_days: 7 },
      200,
      200,
    ],
    [
      'mute for 3 days',
      'POST',
      '/community/actions',
      { action: 'mute', ...user, reason_code: 'spam', duration_days: 3 },
      200,
      200,
    ],
    ['reinstate a user', 'POST', '/community/actions', { action: 'restore', ...user }, 200, 200],
    ['PAUSE the kill switch', 'POST', '/community/kill-switch', { write_mode: 'paused_all' }, 200, 200],
    ['read the kill switch', 'GET', '/community/kill-switch', undefined, 200, 200],
    ['read the audit log', 'GET', '/community/audit-log', undefined, 200, 200],
    // owner only
    ['ban a user', 'POST', '/community/actions', { action: 'ban', ...user, reason_code: 'spam' }, 403, 200],
    ['remove a post', 'POST', '/community/actions', { action: 'remove', ...target, reason_code: 'spam' }, 403, 200],
    ['RESUME writes (kill switch open)', 'POST', '/community/kill-switch', { write_mode: 'open' }, 403, 200],
    ['create the token', 'POST', '/community/tokens', { label: 'helper' }, 403, 201],
    ['list the tokens', 'GET', '/community/tokens', undefined, 403, 200],
    ['revoke the token', 'DELETE', `/community/tokens/${TOKEN_ID}`, undefined, 403, 200],
  ] as never;

  it.each(table)('%s: delegate %s / owner %s', async (_name, method, url, payload, delegateStatus, ownerStatus) => {
    const app = await makeApp();
    expect((await call(app, 'delegate', method, url, payload)).statusCode, 'delegate').toBe(delegateStatus);
    expect((await call(app, 'owner', method, url, payload)).statusCode, 'owner').toBe(ownerStatus);
  });

  it('a delegate 403 has no side effect (nothing was written, no token created, no mode changed)', async () => {
    const app = await makeApp();
    await call(app, 'delegate', 'POST', '/community/actions', { action: 'ban', ...user, reason_code: 'spam' });
    await call(app, 'delegate', 'POST', '/community/actions', { action: 'remove', ...target, reason_code: 'spam' });
    await call(app, 'delegate', 'POST', '/community/kill-switch', { write_mode: 'open' });
    await call(app, 'delegate', 'POST', '/community/tokens', { label: 'x' });
    await call(app, 'delegate', 'DELETE', `/community/tokens/${TOKEN_ID}`);
    expect(mm.applyUserAction).not.toHaveBeenCalled();
    expect(mm.applyContentAction).not.toHaveBeenCalled();
    expect(writeMode.change).not.toHaveBeenCalled();
    expect(mt.createAdminToken).not.toHaveBeenCalled();
    expect(mt.revokeAdminToken).not.toHaveBeenCalled();
  });

  it('a token without a scope is 403 for that action only (scopes are enforced, not just the role)', async () => {
    mt.findAdminTokenByHash.mockImplementation((_s, hash) =>
      Promise.resolve(
        hash === hashDelegateToken(token, PEPPER) ? tokenRow(token, { scopes: ['reports:read', 'posts:hide'] }) : null,
      ),
    );
    const app = await makeApp();
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(200);
    expect(
      (await call(app, 'delegate', 'POST', '/community/actions', { action: 'hide', ...target, reason_code: 'spam' }))
        .statusCode,
    ).toBe(200);
    expect(
      (await call(app, 'delegate', 'POST', '/community/actions', { action: 'restore', ...target })).statusCode,
    ).toBe(403);
    expect(
      (await call(app, 'delegate', 'POST', '/community/kill-switch', { write_mode: 'paused_all' })).statusCode,
    ).toBe(403);
  });

  it('owner-only scopes can never be on a delegate token, even if a row says so', async () => {
    mt.findAdminTokenByHash.mockImplementation((_s, hash) =>
      Promise.resolve(
        hash === hashDelegateToken(token, PEPPER)
          ? tokenRow(token, { scopes: [...DELEGATE_SCOPES, ...OWNER_ONLY_SCOPES] })
          : null,
      ),
    );
    const app = await makeApp();
    expect(
      (await call(app, 'delegate', 'POST', '/community/actions', { action: 'ban', ...user, reason_code: 'spam' }))
        .statusCode,
    ).toBe(403);
    expect((await call(app, 'delegate', 'POST', '/community/kill-switch', { write_mode: 'open' })).statusCode).toBe(
      403,
    );
    expect((await call(app, 'delegate', 'GET', '/community/tokens')).statusCode).toBe(403);
  });
});

describe('actor and audit data passed to the SQL layer', () => {
  it('a delegate action carries actor "delegate:<token id>", isOwner false and the request id', async () => {
    const app = await makeApp();
    await call(app, 'delegate', 'POST', '/community/actions', {
      action: 'hide',
      target_type: 'post',
      target_id: POST_ID,
      reason_code: 'spam',
      note: 'ad',
    });
    expect(mm.applyContentAction).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        actor: `delegate:${TOKEN_ID}`,
        isOwner: false,
        reason: 'spam: ad',
        requestId: expect.any(String),
      }),
    );
  });

  it('an owner action carries actor "owner" and isOwner true', async () => {
    const app = await makeApp();
    await call(app, 'owner', 'POST', '/community/actions', {
      action: 'ban',
      target_type: 'user',
      target_id: OTHER_AUTHOR_ID,
      reason_code: 'spam',
    });
    expect(mm.applyUserAction).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ actor: 'owner', isOwner: true, action: 'ban' }),
    );
  });

  it('kill switch: a delegate pause is recorded with the delegate actor; the owner resume with "owner" (DoD 7)', async () => {
    const app = await makeApp();
    const pause = await call(app, 'delegate', 'POST', '/community/kill-switch', { write_mode: 'paused_posts' });
    expect(pause.statusCode).toBe(200);
    expect(writeMode.change).toHaveBeenLastCalledWith(
      expect.anything(),
      'paused_posts',
      `delegate:${TOKEN_ID}`,
      expect.any(String),
    );
    writeMode.change.mockResolvedValue('paused_posts');
    const resume = await call(app, 'owner', 'POST', '/community/kill-switch', { write_mode: 'open' });
    expect(resume.statusCode).toBe(200);
    expect(resume.json()).toEqual({ write_mode: 'open', previous_write_mode: 'paused_posts' });
    expect(writeMode.change).toHaveBeenLastCalledWith(expect.anything(), 'open', 'owner', expect.any(String));
    expect(writeMode.change).toHaveBeenCalledTimes(2);
  });

  it('a delegate reading reports / held items leaves an access-log row; the owner does not', async () => {
    const app = await makeApp();
    await call(app, 'delegate', 'GET', '/community/reports');
    await call(app, 'delegate', 'GET', '/community/held');
    await call(app, 'owner', 'GET', '/community/reports');
    expect(mt.recordAdminAccess).toHaveBeenCalledTimes(2);
    expect(mt.recordAdminAccess).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ tokenId: TOKEN_ID, route: 'GET /community/reports' }),
    );
  });

  it('if the access log cannot be written, the delegate gets no data (fail closed)', async () => {
    mt.recordAdminAccess.mockRejectedValue(new Error('db down'));
    const app = await makeApp();
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(500);
    expect(mm.listOpenReports).not.toHaveBeenCalled();
  });

  it('the audit log: the owner sees all, a delegate only its own entries', async () => {
    const app = await makeApp();
    await call(app, 'owner', 'GET', '/community/audit-log');
    expect(mt.listAuditLog).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({ actorRef: undefined }),
    );
    await call(app, 'delegate', 'GET', '/community/audit-log');
    expect(mt.listAuditLog).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({ actorRef: TOKEN_ID }),
    );
  });
});

describe('reason and duration rules', () => {
  const user = { target_type: 'user', target_id: OTHER_AUTHOR_ID };

  it.each(['hide', 'remove', 'warn', 'mute', 'suspend', 'ban'])(
    '%s without reason_code is 422 REASON_REQUIRED (nothing written)',
    async (action) => {
      const app = await makeApp();
      const body =
        action === 'hide' || action === 'remove'
          ? { action, target_type: 'post', target_id: POST_ID }
          : { action, ...user, duration_days: 2 };
      const response = await call(app, 'owner', 'POST', '/community/actions', body);
      expect(response.statusCode).toBe(422);
      expect(response.json().error.reason).toBe('REASON_REQUIRED');
      expect(mm.applyContentAction).not.toHaveBeenCalled();
      expect(mm.applyUserAction).not.toHaveBeenCalled();
    },
  );

  it('a delegate restriction needs duration_days 1..7 (422 DURATION_REQUIRED / DURATION_TOO_LONG); 0 and 8 are refused', async () => {
    const app = await makeApp();
    const send = (duration_days?: number) =>
      call(app, 'delegate', 'POST', '/community/actions', {
        action: 'suspend',
        ...user,
        reason_code: 'spam',
        ...(duration_days === undefined ? {} : { duration_days }),
      });
    const missing = await send();
    expect(missing.statusCode).toBe(422);
    expect(missing.json().error.reason).toBe('DURATION_REQUIRED');
    const tooLong = await send(8);
    expect(tooLong.statusCode).toBe(422);
    expect(tooLong.json().error.reason).toBe('DURATION_TOO_LONG');
    expect((await send(0)).statusCode).toBe(422);
    expect(mm.applyUserAction).not.toHaveBeenCalled();
    expect((await send(7)).statusCode).toBe(200);
    expect(mm.applyUserAction).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ durationDays: 7, isOwner: false }),
    );
  });

  it('the owner may restrict without an expiry; duration_days on other actions is 422', async () => {
    const app = await makeApp();
    expect(
      (await call(app, 'owner', 'POST', '/community/actions', { action: 'suspend', ...user, reason_code: 'spam' }))
        .statusCode,
    ).toBe(200);
    expect(
      (
        await call(app, 'owner', 'POST', '/community/actions', {
          action: 'ban',
          ...user,
          reason_code: 'spam',
          duration_days: 3,
        })
      ).statusCode,
    ).toBe(422);
  });

  it('an owner-only refusal from the SQL function (P0403) is a 403, not a 500', async () => {
    mm.applyUserAction.mockRejectedValue(new ApiError('FORBIDDEN', 'owner only', { reason: 'OWNER_ONLY' }));
    const app = await makeApp();
    const response = await call(app, 'delegate', 'POST', '/community/actions', { action: 'restore', ...user });
    expect(response.statusCode).toBe(403);
    expect(response.json().error.reason).toBe('OWNER_ONLY');
  });
});

describe('token create / list / revoke (owner only)', () => {
  it('create: 201, the plain token once, only its HMAC hash is stored, scopes are the delegate scopes, no-store', async () => {
    const app = await makeApp();
    const response = await call(app, 'owner', 'POST', '/community/tokens', { label: 'helper-1', expires_in_days: 10 });
    expect(response.statusCode).toBe(201);
    expect(response.headers['cache-control']).toBe('no-store');
    const body = response.json();
    expect(body.token).toMatch(/^cadm_[A-Za-z0-9_-]{43}$/);
    expect(body.scopes).toEqual([...DELEGATE_SCOPES]);
    const stored = mt.createAdminToken.mock.calls[0]?.[1];
    expect(stored?.tokenHash).toBe(hashDelegateToken(body.token, PEPPER));
    expect(JSON.stringify(stored)).not.toContain(body.token);
    expect(stored?.scopes).toEqual([...DELEGATE_SCOPES]);
    expect(stored?.createdBy).toBe('owner');
    const days = ((stored?.expiresAt.getTime() ?? 0) - Date.now()) / 86_400_000;
    expect(days).toBeGreaterThan(9.9);
    expect(days).toBeLessThan(10.1);
    // the new token is not listed anywhere with its secret
    mt.listAdminTokens.mockResolvedValue([
      {
        id: TOKEN_ID,
        role: 'DELEGATE',
        label: 'helper-1',
        scopes: [],
        created_by: 'owner',
        created_at: 'x',
        expires_at: 'y',
        revoked_at: null,
        last_used_at: null,
      },
    ]);
    const list = await call(app, 'owner', 'GET', '/community/tokens');
    expect(JSON.stringify(list.json())).not.toContain(body.token);
    expect(JSON.stringify(list.json())).not.toContain('token_hash');
  });

  it('the default expiry is 30 days; more than 90 days or a label with "@" is 422', async () => {
    const app = await makeApp();
    await call(app, 'owner', 'POST', '/community/tokens', { label: 'helper' });
    const days = ((mt.createAdminToken.mock.calls[0]?.[1].expiresAt.getTime() ?? 0) - Date.now()) / 86_400_000;
    expect(days).toBeGreaterThan(29.9);
    expect(days).toBeLessThan(30.1);
    expect(
      (await call(app, 'owner', 'POST', '/community/tokens', { label: 'h', expires_in_days: 91 })).statusCode,
    ).toBe(422);
    expect((await call(app, 'owner', 'POST', '/community/tokens', { label: 'a@example.com' })).statusCode).toBe(422);
    expect(
      (await call(app, 'owner', 'POST', '/community/tokens', { label: 'h', scopes: ['users:ban'] })).statusCode,
    ).toBe(422);
  });

  it('a second active token is 409 ACTIVE_TOKEN_EXISTS (the DB function decides; the API passes it through)', async () => {
    mt.createAdminToken.mockRejectedValue(new ApiError('CONFLICT', 'exists', { reason: 'ACTIVE_TOKEN_EXISTS' }));
    const app = await makeApp();
    const response = await call(app, 'owner', 'POST', '/community/tokens', { label: 'second' });
    expect(response.statusCode).toBe(409);
    expect(response.json().error.reason).toBe('ACTIVE_TOKEN_EXISTS');
  });

  it('without ADMIN_TOKEN_PEPPER creating a token is 503 and nothing is stored', async () => {
    const app = await makeApp({ ADMIN_API_KEY_OWNER: OWNER_KEY });
    const response = await call(app, 'owner', 'POST', '/community/tokens', { label: 'helper' });
    expect(response.statusCode).toBe(503);
    expect(mt.createAdminToken).not.toHaveBeenCalled();
  });

  it('revoke: DELETE sets revoked_at through the SQL function with the owner as actor; unknown id is 404', async () => {
    const app = await makeApp();
    const response = await call(app, 'owner', 'DELETE', `/community/tokens/${TOKEN_ID}`);
    expect(response.statusCode).toBe(200);
    expect(mt.revokeAdminToken).toHaveBeenCalledWith(expect.anything(), TOKEN_ID, 'owner', expect.any(String));
    mt.revokeAdminToken.mockRejectedValue(ApiError.notFound());
    expect((await call(app, 'owner', 'DELETE', `/community/tokens/${TOKEN_ID}`)).statusCode).toBe(404);
    expect((await call(app, 'owner', 'DELETE', '/community/tokens/not-a-uuid')).statusCode).toBe(422);
  });

  it('there is no route that deletes data: DELETE exists only for the token revocation (revoked_at); other targets are 404', async () => {
    const app = await makeApp();
    for (const path of [
      '/admin/community/posts/' + POST_ID,
      '/admin/community/users/' + OTHER_AUTHOR_ID,
      `/admin/community/comments/${COMMENT_ID}`,
    ]) {
      const response = await app.inject({ method: 'DELETE', url: path, headers: headers('owner') });
      expect(response.statusCode).toBe(404);
    }
  });
});

describe('rate limits (admin_design.txt 3.2)', () => {
  it('a delegate: 60 requests per minute per token; the 61st is 429 RATE_LIMITED', async () => {
    const app = await makeApp();
    for (let i = 0; i < 60; i += 1) {
      expect((await call(app, 'delegate', 'GET', '/community/kill-switch')).statusCode, `request ${i + 1}`).toBe(200);
    }
    const over = await call(app, 'delegate', 'GET', '/community/kill-switch');
    expect(over.statusCode).toBe(429);
    expect(over.json().error.code).toBe('RATE_LIMITED');
    // the owner has a limit of its own and is not affected
    expect((await call(app, 'owner', 'GET', '/community/kill-switch')).statusCode).toBe(200);
  });

  it('the owner: 120 per minute; the 121st is 429', async () => {
    const app = await makeApp();
    for (let i = 0; i < 120; i += 1) {
      expect((await call(app, 'owner', 'GET', '/community/kill-switch')).statusCode, `request ${i + 1}`).toBe(200);
    }
    expect((await call(app, 'owner', 'GET', '/community/kill-switch')).statusCode).toBe(429);
  });

  it('restrictions by a delegate: 10 per hour; the 11th is 429 and writes nothing; the owner is not limited this way', async () => {
    const app = await makeApp();
    const restrict = (role: Role) =>
      call(app, role, 'POST', '/community/actions', {
        action: 'mute',
        target_type: 'user',
        target_id: OTHER_AUTHOR_ID,
        reason_code: 'spam',
        duration_days: 1,
      });
    for (let i = 0; i < 10; i += 1) expect((await restrict('delegate')).statusCode, `restriction ${i + 1}`).toBe(200);
    const over = await restrict('delegate');
    expect(over.statusCode).toBe(429);
    expect(mm.applyUserAction).toHaveBeenCalledTimes(10);
    expect((await restrict('owner')).statusCode).toBe(200);
  });

  it('unauthenticated requests do not use up the limit of a valid token', async () => {
    const app = await makeApp();
    for (let i = 0; i < 70; i += 1)
      await call(app, { 'x-community-admin-token': generateDelegateToken() }, 'GET', '/community/reports');
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(200);
  });
});

describe('owner secret rotation still works next to the delegate token (DoD 6)', () => {
  it('both ADMIN_API_KEY_OWNER and _NEXT are accepted while rotating; the delegate token is unaffected', async () => {
    const next = 'n'.repeat(40);
    const app = await makeApp({
      ADMIN_API_KEY_OWNER: OWNER_KEY,
      ADMIN_API_KEY_OWNER_NEXT: next,
      ADMIN_TOKEN_PEPPER: PEPPER,
    });
    expect((await call(app, { 'x-admin-api-key': OWNER_KEY }, 'GET', '/community/reports')).statusCode).toBe(200);
    expect((await call(app, { 'x-admin-api-key': next }, 'GET', '/community/reports')).statusCode).toBe(200);
    expect((await call(app, 'delegate', 'GET', '/community/reports')).statusCode).toBe(200);
  });
});

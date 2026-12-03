import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { DELEGATE_SCOPES, generateDelegateToken, hashDelegateToken } from '../../src/domain/communityAdminRoles.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as tokensRepo from '../../src/repositories/communityAdminTokensRepository.js';
import * as allowlist from '../../src/repositories/communityAllowlistRepository.js';

/** B10b-2: /admin/community/allowlist behind the B11 authentication: owner key (X-Admin-Api-Key) or delegate token with allowlist:edit. */
const KEY = 'k'.repeat(32) + '-owner-secret';
const USER = 'aaaaaaaa-1111-4222-8333-555555555555';
const PEPPER = 'p'.repeat(40);
const TOKEN_ID = '99999999-0000-4000-8000-0000000000aa';

vi.mock('../../src/repositories/communityAllowlistRepository.js');
vi.mock('../../src/repositories/communityAdminTokensRepository.js');
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve('open'),
  changeWriteMode: () => Promise.resolve('open'),
}));

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});
const m = vi.mocked(allowlist);
const mt = vi.mocked(tokensRepo);
let token: string;
let scopes: string[];
beforeEach(() => {
  vi.resetAllMocks();
  token = generateDelegateToken();
  scopes = [...DELEGATE_SCOPES];
  mt.findAdminTokenByHash.mockImplementation((_s, hash) =>
    Promise.resolve(
      hash === hashDelegateToken(token, PEPPER)
        ? {
            id: TOKEN_ID,
            token_hash: hash,
            scopes,
            expires_at: new Date(Date.now() + 86_400_000).toISOString(),
            revoked_at: null,
          }
        : null,
    ),
  );
  mt.touchAdminToken.mockResolvedValue(undefined);
  m.listBetaMembers.mockResolvedValue([
    { user_id: USER, added_by: 'owner', note: null, created_at: '2026-12-02T00:00:00Z' },
  ]);
  m.addBetaMember.mockResolvedValue(true);
  m.removeBetaMember.mockResolvedValue(true);
});

async function call(
  method: 'GET' | 'POST' | 'DELETE',
  url: string,
  options: { payload?: unknown; headers?: Record<string, string>; env?: Record<string, string> } = {},
) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      ADMIN_API_KEY_OWNER: KEY,
      ADMIN_TOKEN_PEPPER: PEPPER,
      ...options.env,
    }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app.inject({
    method,
    url: `/admin/community/allowlist${url}`,
    headers: options.headers ?? { 'x-admin-api-key': KEY },
    ...(options.payload === undefined ? {} : { payload: options.payload as object }),
  });
}

describe('authentication (owner key)', () => {
  it.each([
    ['GET', ''],
    ['POST', ''],
    ['DELETE', `/${USER}`],
  ] as const)('%s without or with a wrong key is 401 and touches nothing', async (method, url) => {
    expect((await call(method, url, { headers: {}, payload: { user_id: USER } })).statusCode).toBe(401);
    expect((await call(method, url, { headers: { 'x-admin-api-key': 'x'.repeat(40) } })).statusCode).toBe(401);
    expect((await call(method, url, { headers: { authorization: `Bearer ${KEY}` } })).statusCode).toBe(401);
    expect(m.listBetaMembers).not.toHaveBeenCalled();
    expect(m.addBetaMember).not.toHaveBeenCalled();
    expect(m.removeBetaMember).not.toHaveBeenCalled();
  });

  it('with no usable secret in the environment the routes are disabled (401 even with a header)', async () => {
    const response = await call('GET', '', { env: { ADMIN_API_KEY_OWNER: 'short' } });
    expect(response.statusCode).toBe(401);
  });
});

describe('GET /admin/community/allowlist', () => {
  it('lists members', async () => {
    const response = await call('GET', '');
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      items: [{ user_id: USER, added_by: 'owner', note: null, created_at: '2026-12-02T00:00:00Z' }],
    });
  });
});

describe('POST /admin/community/allowlist', () => {
  it('adds by user id with actor owner (audit is written by the SQL function)', async () => {
    const response = await call('POST', '', { payload: { user_id: USER, note: ' beta tester 1 ' } });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ user_id: USER, added: true });
    expect(m.addBetaMember).toHaveBeenCalledWith(expect.anything(), {
      user_id: USER,
      added_by: 'owner',
      note: 'beta tester 1',
      request_id: expect.any(String) as string,
    });
  });

  it('is idempotent (added: false when already a member)', async () => {
    m.addBetaMember.mockResolvedValue(false);
    const response = await call('POST', '', { payload: { user_id: USER } });
    expect(response.json()).toEqual({ user_id: USER, added: false });
  });

  it('an unknown auth user is 404 (not a 500 FK failure)', async () => {
    m.addBetaMember.mockRejectedValue(ApiError.notFound('User not found.'));
    expect((await call('POST', '', { payload: { user_id: USER } })).statusCode).toBe(404);
  });

  it.each([
    ['e-mail instead of user id', { email: 'a@example.com' }],
    ['not a uuid', { user_id: 'abc' }],
    ['extra key', { user_id: USER, role: 'admin' }],
    ['note too long', { user_id: USER, note: 'x'.repeat(201) }],
  ])('rejects %s with 422 and writes nothing', async (_name, payload) => {
    expect((await call('POST', '', { payload })).statusCode).toBe(422);
    expect(m.addBetaMember).not.toHaveBeenCalled();
  });
});

describe('DELETE /admin/community/allowlist/:user_id', () => {
  it('removes with actor owner and is idempotent', async () => {
    expect((await call('DELETE', `/${USER}`)).json()).toEqual({ user_id: USER, removed: true });
    expect(m.removeBetaMember).toHaveBeenCalledWith(expect.anything(), USER, 'owner', expect.any(String));
    m.removeBetaMember.mockResolvedValue(false);
    expect((await call('DELETE', `/${USER}`)).json()).toEqual({ user_id: USER, removed: false });
  });

  it('rejects a non-uuid id with 422', async () => {
    expect((await call('DELETE', '/abc')).statusCode).toBe(422);
    expect(m.removeBetaMember).not.toHaveBeenCalled();
  });
});

describe('delegate token (B11 authentication; actor goes to the audit row)', () => {
  const delegate = () => ({ 'x-community-admin-token': token });

  it('a delegate with allowlist:edit can list, add and remove; the actor is delegate:<token id>', async () => {
    expect((await call('GET', '', { headers: delegate() })).statusCode).toBe(200);
    const added = await call('POST', '', { headers: delegate(), payload: { user_id: USER } });
    expect(added.statusCode).toBe(200);
    expect(m.addBetaMember).toHaveBeenCalledWith(expect.anything(), {
      user_id: USER,
      added_by: `delegate:${TOKEN_ID}`,
      note: null,
      request_id: expect.any(String) as string,
    });
    expect((await call('DELETE', `/${USER}`, { headers: delegate() })).statusCode).toBe(200);
    expect(m.removeBetaMember).toHaveBeenCalledWith(
      expect.anything(),
      USER,
      `delegate:${TOKEN_ID}`,
      expect.any(String),
    );
  });

  it('a delegate token WITHOUT allowlist:edit is 403 FORBIDDEN_FOR_ROLE and touches nothing', async () => {
    scopes = ['reports:read'];
    for (const [method, url] of [
      ['GET', ''],
      ['POST', ''],
      ['DELETE', `/${USER}`],
    ] as const) {
      const response = await call(method, url, { headers: delegate(), payload: { user_id: USER } });
      expect(response.statusCode).toBe(403);
      expect(response.json<{ error: { reason?: string } }>().error.reason).toBe('FORBIDDEN_FOR_ROLE');
    }
    expect(m.listBetaMembers).not.toHaveBeenCalled();
    expect(m.addBetaMember).not.toHaveBeenCalled();
    expect(m.removeBetaMember).not.toHaveBeenCalled();
  });

  it('an unknown delegate token is 401', async () => {
    const response = await call('GET', '', { headers: { 'x-community-admin-token': generateDelegateToken() } });
    expect(response.statusCode).toBe(401);
  });
});

import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';

const TOKEN = 'eyJ.community-access.sig';
const USER_ID = '11111111-2222-3333-4444-555555555555';

vi.mock('../../src/auth/jwt.js', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../../src/auth/jwt.js')>();
  return {
    ...actual,
    verifySupabaseJwt: vi.fn((token: string | undefined) =>
      Promise.resolve(
        token === TOKEN
          ? { ok: true, payload: { sub: USER_ID, email: 'a@example.com', exp: 9_999_999_999 } }
          : { ok: false, reason: token ? 'invalid' : 'missing' },
      ),
    ),
  };
});

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

type Lookup = 'member' | 'non-member' | 'error';

async function call(headers: Record<string, string>, options: { flag?: string | undefined; lookup?: Lookup } = {}) {
  const { buildApp } = await import('../../src/app.js');
  const reads: string[] = [];
  const result = {
    member: { data: { user_id: USER_ID }, error: null },
    'non-member': { data: null, error: null },
    error: { data: null, error: { message: 'db down' } },
  }[options.lookup ?? 'non-member'];
  const client = {
    from: (table: string) => {
      reads.push(table);
      const chain = { select: () => chain, eq: () => chain, maybeSingle: () => Promise.resolve(result) };
      return chain;
    },
  } as unknown as SupabaseClient;
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      ...(options.flag === undefined ? {} : { COMMUNITY_BETA_ALLOWLIST_ENABLED: options.flag }),
    }),
    supabase: client,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  const response = await app.inject({ method: 'GET', url: '/api/v1/community/me/access', headers });
  return { response, reads };
}

const AUTH = { authorization: `Bearer ${TOKEN}` };

describe('GET /community/me/access (B10b)', () => {
  it('requires authentication', async () => {
    const { response } = await call({});
    expect(response.statusCode).toBe(401);
  });

  it.each([undefined, '', 'false', '1', 'TRUE'])(
    'flag %j (OFF): mode open, everything allowed, no DB read',
    async (flag) => {
      const { response, reads } = await call(AUTH, { flag });
      expect(response.statusCode).toBe(200);
      expect(response.json()).toEqual({ mode: 'open', can_post: true, can_comment: true, reason: null });
      expect(reads).toEqual([]);
    },
  );

  it('flag ON, allow-listed user: invite_only, allowed', async () => {
    const { response, reads } = await call(AUTH, { flag: 'true', lookup: 'member' });
    expect(response.json()).toEqual({ mode: 'invite_only', can_post: true, can_comment: true, reason: null });
    expect(reads).toEqual(['community_beta_members']);
  });

  it('flag ON, user not on the list: cannot post or comment, reason NOT_INVITED', async () => {
    const { response } = await call(AUTH, { flag: 'true', lookup: 'non-member' });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({
      mode: 'invite_only',
      can_post: false,
      can_comment: false,
      reason: 'NOT_INVITED',
    });
  });

  it('flag ON, lookup failure: the request fails (500) and never reports allowed', async () => {
    const { response } = await call(AUTH, { flag: 'true', lookup: 'error' });
    expect(response.statusCode).toBe(500);
    expect(response.json()).not.toHaveProperty('can_post');
  });
});

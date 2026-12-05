import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { fakeSupabaseClient } from '../helpers/fakeSupabaseClient.js';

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

async function call(headers: Record<string, string>) {
  const { buildApp } = await import('../../src/app.js');
  const inner = fakeSupabaseClient({});
  const reads: string[] = [];
  const client = {
    from: (table: string) => {
      reads.push(table);
      return inner.from(table);
    },
  } as unknown as SupabaseClient;
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
    supabase: client,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  const response = await app.inject({ method: 'GET', url: '/api/v1/community/me/access', headers });
  return { response, reads };
}

describe('GET /community/me/access (B10a skeleton)', () => {
  it('requires authentication', async () => {
    const { response } = await call({});
    expect(response.statusCode).toBe(401);
  });

  it('shipped skeleton: allowed, no reason, and no DB read', async () => {
    const { response, reads } = await call({ authorization: `Bearer ${TOKEN}` });
    expect(response.statusCode).toBe(200);
    expect(response.json()).toEqual({ can_post: true, can_comment: true, reason: null });
    expect(reads).toEqual([]);
  });
});

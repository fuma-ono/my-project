import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow } from '../helpers/communityFixtures.js';

/**
 * Composition test (routes/api.ts): the REAL B5 kill-switch hook and the REAL allow-list hook, in the order api.ts
 * registers them (kill switch first). A double denial must report 503 WRITES_PAUSED (owner/HQ rule), not 403 NOT_INVITED.
 * The reverse order is shown with stand-in hooks in tests/authorization/communityAllowlist.test.ts.
 */
const TOKEN = 'eyJ.community-order.sig';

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
const settings = vi.hoisted((): { writeMode: string | null } => ({ writeMode: 'open' }));
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve(settings.writeMode),
  changeWriteMode: () => Promise.resolve('open'),
}));
vi.mock('../../src/repositories/communityPostsRepository.js');
vi.mock('../../src/repositories/communityModerationRepository.js');
vi.mock('../../src/repositories/communityNoticesRepository.js');

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});
const m = vi.mocked(repo);
beforeEach(() => {
  vi.resetAllMocks();
  settings.writeMode = 'open';
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
});

async function post(isMember: boolean): Promise<{ status: number; reason: string | undefined }> {
  const { buildApp } = await import('../../src/app.js');
  const client = {
    from: () => {
      const chain = {
        select: () => chain,
        eq: () => chain,
        maybeSingle: () => Promise.resolve({ data: isMember ? { user_id: 'x' } : null, error: null }),
      };
      return chain;
    },
  } as unknown as SupabaseClient;
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      COMMUNITY_BETA_ALLOWLIST_ENABLED: 'true',
    }),
    supabase: client,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  const response = await app.inject({
    method: 'POST',
    url: '/api/v1/community/posts',
    headers: { authorization: `Bearer ${TOKEN}` },
    payload: { title: 't', body: 'b' },
  });
  const body = response.json<{ error?: { reason?: string } }>();
  return { status: response.statusCode, reason: body.error?.reason };
}

describe('write guard composition: kill switch first, allow-list second (real hooks)', () => {
  it('both deny -> 503 WRITES_PAUSED (kill switch wins)', async () => {
    settings.writeMode = 'paused_all';
    expect(await post(false)).toEqual({ status: 503, reason: 'WRITES_PAUSED' });
  });

  it('only the kill switch denies (member) -> 503 WRITES_PAUSED', async () => {
    settings.writeMode = 'paused_all';
    expect(await post(true)).toEqual({ status: 503, reason: 'WRITES_PAUSED' });
  });

  it('only the allow-list denies (writes open, non-member) -> 403 NOT_INVITED', async () => {
    expect(await post(false)).toEqual({ status: 403, reason: 'NOT_INVITED' });
  });

  it('write mode unreadable (fail-closed) still wins over NOT_INVITED', async () => {
    settings.writeMode = null;
    const result = await post(false);
    expect(result.status).toBe(503);
    expect(result.reason).not.toBe('NOT_INVITED');
  });
});

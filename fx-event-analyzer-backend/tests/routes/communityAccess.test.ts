import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import * as postsRepo from '../../src/repositories/communityPostsRepository.js';
import { authorRow } from '../helpers/communityFixtures.js';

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

const settings = vi.hoisted((): { writeMode: string | null } => ({ writeMode: 'open' }));
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () => Promise.resolve(settings.writeMode),
  changeWriteMode: () => Promise.resolve('open'),
}));
vi.mock('../../src/repositories/communityPostsRepository.js');

const m = vi.mocked(postsRepo);
beforeEach(() => {
  vi.resetAllMocks();
  settings.writeMode = 'open';
  m.getAuthorByUserId.mockResolvedValue(authorRow());
});

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

type Lookup = 'member' | 'non-member' | 'error';

async function call(
  headers: Record<string, string>,
  options: { flag?: string | undefined; lookup?: Lookup; env?: Record<string, string> } = {},
) {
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
      ...options.env,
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
      expect(response.json()).toEqual({
        mode: 'open',
        can_post: true,
        can_comment: true,
        reason: null,
        write_mode: 'open',
        features: {
          predictions_enabled: false,
          polls_enabled: true,
          withdrawal_entry_enabled: false,
          follow_enabled: true,
          recommended_enabled: true,
          comment_likes_enabled: true,
        },
      });
      expect(reads).toEqual([]);
    },
  );

  it('flag ON, allow-listed user: invite_only, allowed', async () => {
    const { response, reads } = await call(AUTH, { flag: 'true', lookup: 'member' });
    expect(response.json()).toEqual({
      mode: 'invite_only',
      can_post: true,
      can_comment: true,
      reason: null,
      write_mode: 'open',
      features: {
        predictions_enabled: false,
        polls_enabled: true,
        withdrawal_entry_enabled: false,
        follow_enabled: true,
        recommended_enabled: true,
        comment_likes_enabled: true,
      },
    });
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
      write_mode: 'open',
      features: {
        predictions_enabled: false,
        polls_enabled: true,
        withdrawal_entry_enabled: false,
        follow_enabled: true,
        recommended_enabled: true,
        comment_likes_enabled: true,
      },
    });
  });

  it('flag ON, lookup failure: the request fails (500) and never reports allowed', async () => {
    const { response } = await call(AUTH, { flag: 'true', lookup: 'error' });
    expect(response.statusCode).toBe(500);
    expect(response.json()).not.toHaveProperty('can_post');
  });

  it('precedence of reason: write mode, then account, then allow-list', async () => {
    settings.writeMode = 'paused_all';
    const paused = await call(AUTH, { flag: 'true', lookup: 'non-member' });
    expect(paused.response.json()).toMatchObject({
      can_post: false,
      reason: 'WRITES_PAUSED',
      write_mode: 'paused_all',
    });
    settings.writeMode = 'open';
    m.getAuthorByUserId.mockResolvedValue(authorRow({ status: 'banned' }));
    const banned = await call(AUTH, { flag: 'true', lookup: 'non-member' });
    expect(banned.response.json()).toMatchObject({ can_post: false, reason: 'ACCOUNT_RESTRICTED' });
  });

  it('write mode unreadable: fail-closed WRITE_MODE_UNAVAILABLE even with the flag OFF', async () => {
    settings.writeMode = null;
    const { response } = await call(AUTH, {});
    expect(response.json()).toMatchObject({ can_post: false, can_comment: false, reason: 'WRITE_MODE_UNAVAILABLE' });
  });

  it('only the comment is paused: can_post true, can_comment false', async () => {
    settings.writeMode = 'paused_comments';
    const { response } = await call(AUTH, {});
    expect(response.json()).toMatchObject({ can_post: true, can_comment: false, reason: 'WRITES_PAUSED' });
  });
});

describe('features in GET /community/me/access', () => {
  it('unset env: predictions OFF, polls ON, withdrawal entry OFF (safe defaults)', async () => {
    const { response } = await call(AUTH, {});
    expect(response.json()).toMatchObject({
      features: {
        predictions_enabled: false,
        polls_enabled: true,
        withdrawal_entry_enabled: false,
      },
    });
  });

  it('each flag is controlled individually by its env', async () => {
    const { response } = await call(AUTH, {
      env: {
        COMMUNITY_PREDICTIONS_ENABLED: 'true',
        COMMUNITY_POLLS_ENABLED: 'false',
        COMMUNITY_WITHDRAWAL_ENTRY_ENABLED: 'true',
      },
    });
    expect(response.json()).toMatchObject({
      features: {
        predictions_enabled: true,
        polls_enabled: false,
        withdrawal_entry_enabled: true,
      },
    });
  });

  it('follow and recommended default ON and are switched off by "false"', async () => {
    const on = await call(AUTH, {});
    expect(on.response.json()).toMatchObject({ features: { follow_enabled: true, recommended_enabled: true } });
    const off = await call(AUTH, {
      env: { COMMUNITY_FOLLOW_ENABLED: 'false', COMMUNITY_RECOMMENDED_ENABLED: 'false' },
    });
    expect(off.response.json()).toMatchObject({ features: { follow_enabled: false, recommended_enabled: false } });
  });

  it('garbage values fall back to the defaults', async () => {
    const { response } = await call(AUTH, {
      env: {
        COMMUNITY_PREDICTIONS_ENABLED: 'TRUE',
        COMMUNITY_POLLS_ENABLED: 'nope',
        COMMUNITY_WITHDRAWAL_ENTRY_ENABLED: '1',
      },
    });
    expect(response.json()).toMatchObject({
      features: {
        predictions_enabled: false,
        polls_enabled: true,
        withdrawal_entry_enabled: false,
      },
    });
  });

  it('features are present even when writes are paused (flags are independent of write mode)', async () => {
    settings.writeMode = 'paused_all';
    const { response } = await call(AUTH, {});
    expect(response.json()).toMatchObject({ reason: 'WRITES_PAUSED', features: { polls_enabled: true } });
  });
});

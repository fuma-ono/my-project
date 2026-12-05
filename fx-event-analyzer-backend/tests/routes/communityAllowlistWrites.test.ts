import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { communityWriteHookCount } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { COMMUNITY_ROUTE_CLASSES } from '../../src/domain/communityRouteClasses.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, POST_ID, postRow } from '../helpers/communityFixtures.js';

/**
 * B10b: with the allow-list ON and a user who is NOT on it, the three STOPPED writes are 403 NOT_INVITED and every
 * other community route (reads, likes, saves, profile, terms, deletes) is unaffected and never reads the list.
 */
const TOKEN = 'eyJ.community-allowlist.sig';
const ID = POST_ID;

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
  changeWriteMode: () => Promise.resolve('open'),
}));

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

const m = vi.mocked(repo);
beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
  m.getPostById.mockResolvedValue(postRow());
  m.ensureAuthor.mockResolvedValue(authorRow());
  m.setAuthorDisplayName.mockResolvedValue(authorRow());
  m.setAuthorTerms.mockResolvedValue(authorRow());
  m.fxPairExists.mockResolvedValue(true);
  m.eventExists.mockResolvedValue(true);
});

async function makeApp(flag: string | undefined, isMember: boolean) {
  const { buildApp } = await import('../../src/app.js');
  const reads: string[] = [];
  const client = {
    from: (table: string) => {
      reads.push(table);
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
      ...(flag === undefined ? {} : { COMMUNITY_BETA_ALLOWLIST_ENABLED: flag }),
    }),
    supabase: client,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return { app, reads };
}

const payloads: Record<string, object | undefined> = {
  'POST /community/posts': { title: 't', body: 'b' },
  'PATCH /community/posts/:id': { body: 'b' },
  'POST /community/posts/:id/comments': { body: 'c' },
  'PUT /community/me': { display_name: 'name' },
  'POST /community/terms/accept': { version: 1 },
};

async function send(app: FastifyInstance, key: string) {
  const [method, path] = key.split(' ') as ['POST', string];
  const payload = payloads[key];
  return app.inject({
    method,
    url: `/api/v1${path.replace(/:[A-Za-z_]+/g, ID)}`,
    headers: { authorization: `Bearer ${TOKEN}` },
    ...(payload === undefined ? {} : { payload }),
  });
}

function reasonOf(response: { body: string; json: () => { error?: { reason?: string } } }): string | undefined {
  return response.body === '' ? undefined : response.json().error?.reason;
}

const allKeys = Object.keys(COMMUNITY_ROUTE_CLASSES);
const stoppedKeys = allKeys.filter((k) => COMMUNITY_ROUTE_CLASSES[k]!.class === 'STOPPED');
const otherKeys = allKeys.filter((k) => COMMUNITY_ROUTE_CLASSES[k]!.class !== 'STOPPED' && !k.includes(' /admin/'));

describe('allow-list wired into the write guard (flag ON)', () => {
  it('the controlled routes are exactly the three STOPPED writes', () => {
    expect([...stoppedKeys].sort()).toEqual([
      'PATCH /community/posts/:id',
      'POST /community/posts',
      'POST /community/posts/:id/comments',
    ]);
  });

  it.each(stoppedKeys)('non-member: %s is 403 NOT_INVITED with no side effect', async (key) => {
    const { app } = await makeApp('true', false);
    const response = await send(app, key);
    expect(response.statusCode).toBe(403);
    expect(reasonOf(response)).toBe('NOT_INVITED');
    expect(m.insertPost).not.toHaveBeenCalled();
    expect(m.editPost).not.toHaveBeenCalled();
  });

  it.each(stoppedKeys)('member: %s is not blocked by the allow-list', async (key) => {
    const { app } = await makeApp('true', true);
    expect(reasonOf(await send(app, key))).not.toBe('NOT_INVITED');
  });

  it.each(otherKeys)('non-member: %s (not a controlled write) is unaffected and reads no list', async (key) => {
    const { app, reads } = await makeApp('true', false);
    const response = await send(app, key);
    expect(reasonOf(response)).not.toBe('NOT_INVITED');
    expect(reads).toEqual([]);
  });

  it('non-member: reads are unaffected', async () => {
    const { app, reads } = await makeApp('true', false);
    for (const url of ['/community/posts', `/community/posts/${ID}`, '/community/me']) {
      const response = await app.inject({
        method: 'GET',
        url: `/api/v1${url}`,
        headers: { authorization: `Bearer ${TOKEN}` },
      });
      expect(reasonOf(response), url).not.toBe('NOT_INVITED');
    }
    expect(reads).toEqual([]);
  });
});

describe('allow-list OFF (default)', () => {
  // B5's kill-switch hook is always registered (1 hook); the allow-list adds a second hook only when the flag is ON.
  it.each([undefined, 'false', '1'])(
    'flag %j: no allow-list hook is registered; a non-member can write',
    async (flag) => {
      const { app, reads } = await makeApp(flag, false);
      expect(communityWriteHookCount()).toBe(1);
      expect(reasonOf(await send(app, 'POST /community/posts'))).not.toBe('NOT_INVITED');
      expect(reads).toEqual([]);
    },
  );

  it('closing an app removes its hooks', async () => {
    const { app } = await makeApp('true', false);
    expect(communityWriteHookCount()).toBe(2);
    await app.close();
    apps.splice(apps.indexOf(app), 1);
    expect(communityWriteHookCount()).toBe(0);
  });
});

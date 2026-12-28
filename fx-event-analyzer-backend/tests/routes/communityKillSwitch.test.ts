/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment -- response bodies are read as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, COMMENT_ID, commentRow, OTHER_AUTHOR_ID, POST_ID, postRow } from '../helpers/communityFixtures.js';

/**
 * Kill-switch route tests (K-1..K-8 at route level). The stored write_mode is a fake community_settings table behind a
 * fake supabase client, so the REAL settings repository, resolver, hook and admin route run; the other repositories are mocked.
 */
const TOKEN = 'eyJ.community-killswitch.sig';
const ADMIN_KEY = 'o'.repeat(40);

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

beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

interface FakeDb {
  value: string | null;
  failRead: boolean;
  failWrite: boolean;
  actions: { action: string; actor: string; reason: string }[];
}

function fakeSupabase(db: FakeDb): SupabaseClient {
  return {
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: () =>
            Promise.resolve(
              db.failRead
                ? { data: null, error: new Error('settings read failed') }
                : { data: db.value === null ? null : { value: db.value }, error: null },
            ),
        }),
      }),
    }),
    rpc: (name: string, args: { p_mode: string; p_actor: string }) => {
      if (name !== 'community_set_write_mode')
        return Promise.resolve({ data: null, error: new Error('unexpected rpc') });
      if (db.failWrite) return Promise.resolve({ data: null, error: new Error('write failed') });
      const previous = db.value;
      db.value = args.p_mode;
      db.actions.push({
        action: 'kill_switch',
        actor: args.p_actor,
        reason: `write_mode: ${previous ?? '(none)'} -> ${args.p_mode}`,
      });
      return Promise.resolve({ data: previous, error: null });
    },
  } as unknown as SupabaseClient;
}

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function makeApp(db: FakeDb, extraEnv: Record<string, string> = {}) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      ADMIN_API_KEY_OWNER: ADMIN_KEY,
      ...extraEnv,
    }),
    supabase: fakeSupabase(db),
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return app;
}

function user(
  app: FastifyInstance,
  method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
  url: string,
  payload?: object,
) {
  return app.inject({
    method,
    url: `/api/v1${url}`,
    headers: { authorization: `Bearer ${TOKEN}` },
    ...(payload === undefined ? {} : { payload }),
  });
}

function admin(app: FastifyInstance, method: 'GET' | 'POST', url: string, payload?: object) {
  return app.inject({
    method,
    url: `/admin${url}`,
    headers: { 'x-admin-api-key': ADMIN_KEY },
    ...(payload === undefined ? {} : { payload }),
  });
}

const m = vi.mocked(repo);
const mm = vi.mocked(moderationRepo);
let db: FakeDb;

beforeEach(() => {
  vi.resetAllMocks();
  db = { value: 'open', failRead: false, failWrite: false, actions: [] };
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getAuthorById.mockResolvedValue(
    authorRow({ id: OTHER_AUTHOR_ID, user_id: '99999999-aaaa-4aaa-8aaa-000000000009' }),
  );
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
  m.getPostById.mockResolvedValue(postRow({ author_id: authorRow().id }));
  m.insertPost.mockResolvedValue(POST_ID);
  m.editPost.mockResolvedValue(undefined);
  m.insertComment.mockResolvedValue(COMMENT_ID);
  m.getCommentById.mockResolvedValue(commentRow());
  m.hasBlocked.mockResolvedValue(false);
  m.softDeletePost.mockResolvedValue(true);
  m.deleteComment.mockResolvedValue(undefined);
  m.setReaction.mockResolvedValue(true);
  m.listPosts.mockResolvedValue([]);
  mm.loadFilterVocabulary.mockResolvedValue({ ngWords: [], urlAllow: [] });
  mm.listRecentAuthorTexts.mockResolvedValue([]);
  mm.countRecentReports.mockResolvedValue(0);
  mm.getContentAuthor.mockResolvedValue({ author_id: OTHER_AUTHOR_ID, status: 'published' });
  mm.insertReport.mockResolvedValue('99999999-0000-4000-8000-000000000001');
  mm.autoRestrictIfThreshold.mockResolvedValue(false);
  mm.addBlock.mockResolvedValue(undefined);
  mm.removeBlock.mockResolvedValue(undefined);
  mm.listOpenReports.mockResolvedValue([]);
  mm.applyContentAction.mockResolvedValue({
    previous_status: 'published',
    new_status: 'hidden',
    author_id: OTHER_AUTHOR_ID,
  });
  mm.dismissReport.mockResolvedValue(undefined);
});

const WRITES = {
  'post.create': (app: FastifyInstance) => user(app, 'POST', '/community/posts', { title: 't', body: 'b' }),
  'post.edit': (app: FastifyInstance) => user(app, 'PATCH', `/community/posts/${POST_ID}`, { body: 'b2' }),
  'comment.create': (app: FastifyInstance) => user(app, 'POST', `/community/posts/${POST_ID}/comments`, { body: 'c' }),
} as const;

/** Writes that must keep working in every mode (K-3). */
const NEVER_STOPPED: [string, (app: FastifyInstance) => ReturnType<typeof user>][] = [
  ['GET posts', (app) => user(app, 'GET', '/community/posts')],
  ['GET post', (app) => user(app, 'GET', `/community/posts/${POST_ID}`)],
  ['like', (app) => user(app, 'PUT', `/community/posts/${POST_ID}/like`)],
  ['unsave', (app) => user(app, 'DELETE', `/community/posts/${POST_ID}/save`)],
  ['delete own post', (app) => user(app, 'DELETE', `/community/posts/${POST_ID}`)],
  ['delete own comment', (app) => user(app, 'DELETE', `/community/comments/${COMMENT_ID}`)],
  [
    'report',
    (app) => user(app, 'POST', '/community/reports', { target_type: 'post', target_id: POST_ID, reason: 'SPAM' }),
  ],
  ['block', (app) => user(app, 'PUT', `/community/blocks/${OTHER_AUTHOR_ID}`)],
  ['unblock', (app) => user(app, 'DELETE', `/community/blocks/${OTHER_AUTHOR_ID}`)],
  ['access', (app) => user(app, 'GET', '/community/me/access')],
];

describe('K-1 open: everything works', () => {
  it('writes succeed and the access view says so', async () => {
    const app = await makeApp(db);
    expect((await WRITES['post.create'](app)).statusCode).toBe(201);
    expect((await WRITES['post.edit'](app)).statusCode).toBe(200);
    expect((await WRITES['comment.create'](app)).statusCode).toBe(201);
    expect((await user(app, 'GET', '/community/me/access')).json()).toEqual({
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
  });
});

describe('K-2 mode x operation table', () => {
  const table: [string, Record<keyof typeof WRITES, number>][] = [
    ['open', { 'post.create': 201, 'post.edit': 200, 'comment.create': 201 }],
    ['paused_posts', { 'post.create': 503, 'post.edit': 503, 'comment.create': 201 }],
    ['paused_comments', { 'post.create': 201, 'post.edit': 200, 'comment.create': 503 }],
    ['paused_all', { 'post.create': 503, 'post.edit': 503, 'comment.create': 503 }],
  ];
  it.each(table)('%s', async (mode, expected) => {
    db.value = mode;
    const app = await makeApp(db);
    for (const [operation, send] of Object.entries(WRITES)) {
      const response = await send(app);
      expect(response.statusCode, `${mode} ${operation}`).toBe(expected[operation as keyof typeof WRITES]);
      if (response.statusCode === 503) {
        const body = response.json();
        expect(body.error.code).toBe('SERVICE_UNAVAILABLE');
        expect(body.error.reason).toBe('WRITES_PAUSED');
        expect(body.error.write_mode).toBe(mode);
        expect(response.headers['retry-after']).toBeUndefined();
      }
    }
  });

  it('a paused write has no side effect', async () => {
    db.value = 'paused_all';
    const app = await makeApp(db);
    for (const send of Object.values(WRITES)) await send(app);
    expect(m.insertPost).not.toHaveBeenCalled();
    expect(m.editPost).not.toHaveBeenCalled();
    expect(m.insertComment).not.toHaveBeenCalled();
  });

  it('a retried request is evaluated again (the pause is not cached per request)', async () => {
    db.value = 'paused_all';
    const app = await makeApp(db);
    expect((await WRITES['post.create'](app)).statusCode).toBe(503);
    expect((await WRITES['post.create'](app)).statusCode).toBe(503);
  });
});

describe('K-3 reading, likes, saves, deletes, reports, blocks are never stopped', () => {
  it.each(['paused_posts', 'paused_comments', 'paused_all'])('%s', async (mode) => {
    db.value = mode;
    const app = await makeApp(db);
    for (const [name, send] of NEVER_STOPPED) {
      const response = await send(app);
      expect(response.statusCode, `${mode} ${name} -> ${response.statusCode}`).toBeLessThan(400);
    }
  });
});

describe('GET /community/me/access', () => {
  it('can_post / can_comment false with reason WRITES_PAUSED and the mode', async () => {
    db.value = 'paused_all';
    const app = await makeApp(db);
    expect((await user(app, 'GET', '/community/me/access')).json()).toEqual({
      mode: 'open',
      can_post: false,
      can_comment: false,
      reason: 'WRITES_PAUSED',
      write_mode: 'paused_all',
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

  it('paused_comments only stops comments', async () => {
    db.value = 'paused_comments';
    const app = await makeApp(db);
    expect((await user(app, 'GET', '/community/me/access')).json()).toMatchObject({
      can_post: true,
      can_comment: false,
      reason: 'WRITES_PAUSED',
    });
  });

  it('an account problem is reported when writes are open', async () => {
    m.getAuthorByUserId.mockResolvedValue(authorRow({ status: 'suspended' }));
    const app = await makeApp(db);
    expect((await user(app, 'GET', '/community/me/access')).json()).toMatchObject({
      can_post: false,
      reason: 'ACCOUNT_RESTRICTED',
    });
  });
});

describe('K-4 admin operations work while paused', () => {
  it('hide / dismiss / resume succeed in paused_all', async () => {
    db.value = 'paused_all';
    const app = await makeApp(db);
    const hide = await admin(app, 'POST', '/community/actions', {
      action: 'hide',
      target_type: 'post',
      target_id: POST_ID,
      reason_code: 'other',
    });
    expect(hide.statusCode).toBe(200);
    const dismiss = await admin(app, 'POST', '/community/actions', {
      action: 'dismiss_report',
      report_id: '99999999-0000-4000-8000-000000000001',
    });
    expect(dismiss.statusCode).toBe(200);
    expect((await admin(app, 'POST', '/community/kill-switch', { write_mode: 'open' })).statusCode).toBe(200);
  });
});

describe('K-5 the state is in the DB: a new app instance still sees it', () => {
  it('stop on one instance, read on a fresh one', async () => {
    const first = await makeApp(db);
    expect((await admin(first, 'POST', '/community/kill-switch', { write_mode: 'paused_all' })).statusCode).toBe(200);
    expect((await WRITES['post.create'](first)).statusCode).toBe(503);
    await first.close();
    apps.length = 0;
    const second = await makeApp(db); // restart / redeploy
    expect((await WRITES['post.create'](second)).statusCode).toBe(503);
    expect((await admin(second, 'GET', '/community/kill-switch')).json()).toMatchObject({
      state: 'ok',
      write_mode: 'paused_all',
      source: 'db',
    });
  });
});

describe('K-6 fail closed: only the three operations stop', () => {
  const broken: [string, (d: FakeDb) => void][] = [
    ['read error', (d) => (d.failRead = true)],
    ['row missing', (d) => (d.value = null)],
    ['invalid value', (d) => (d.value = 'banana')],
  ];
  it.each(broken)('%s -> 503 WRITE_MODE_UNAVAILABLE for the three, everything else works', async (_name, breakIt) => {
    breakIt(db);
    const app = await makeApp(db);
    for (const [operation, send] of Object.entries(WRITES)) {
      const response = await send(app);
      expect(response.statusCode, operation).toBe(503);
      expect(response.json().error.reason).toBe('WRITE_MODE_UNAVAILABLE');
    }
    for (const [name, send] of NEVER_STOPPED) {
      const response = await send(app);
      expect(response.statusCode, `${name} -> ${response.statusCode}`).toBeLessThan(400);
    }
    // admin still works, so the operator can repair the row
    expect(
      (
        await admin(app, 'POST', '/community/actions', {
          action: 'hide',
          target_type: 'post',
          target_id: POST_ID,
          reason_code: 'other',
        })
      ).statusCode,
    ).toBe(200);
    expect((await admin(app, 'GET', '/community/kill-switch')).json().state).toBe('unavailable');
  });

  it('the operator can repair a missing row through the kill-switch route, and writes resume at once', async () => {
    db.value = null;
    const app = await makeApp(db);
    expect((await WRITES['post.create'](app)).statusCode).toBe(503);
    expect((await admin(app, 'POST', '/community/kill-switch', { write_mode: 'open' })).statusCode).toBe(200);
    expect((await WRITES['post.create'](app)).statusCode).toBe(201);
  });
});

describe('K-7 COMMUNITY_WRITE_ENABLED=false', () => {
  it('stops the three even when the DB says open; the DB is not needed', async () => {
    db.failRead = true;
    const app = await makeApp(db, { COMMUNITY_WRITE_ENABLED: 'false' });
    for (const send of Object.values(WRITES)) {
      const response = await send(app);
      expect(response.statusCode).toBe(503);
      expect(response.json().error.reason).toBe('WRITES_PAUSED');
    }
    expect((await user(app, 'PUT', `/community/posts/${POST_ID}/like`)).statusCode).toBe(200);
  });
});

describe('K-8 resume takes effect within the cache window', () => {
  it('open again right after the operator resumes', async () => {
    db.value = 'paused_all';
    const app = await makeApp(db);
    expect((await WRITES['comment.create'](app)).statusCode).toBe(503);
    const resumed = await admin(app, 'POST', '/community/kill-switch', { write_mode: 'open' });
    expect(resumed.json()).toEqual({ write_mode: 'open', previous_write_mode: 'paused_all' });
    expect((await WRITES['comment.create'](app)).statusCode).toBe(201);
  });
});

describe('K-9 changes are recorded (who / what), and a failed change is a 500 that points to the env switch', () => {
  it('the SQL function is called with the owner as actor and the mode', async () => {
    const app = await makeApp(db);
    await admin(app, 'POST', '/community/kill-switch', { write_mode: 'paused_posts' });
    expect(db.actions).toEqual([{ action: 'kill_switch', actor: 'owner', reason: 'write_mode: open -> paused_posts' }]);
  });

  it('rejects an invalid mode with 422 and changes nothing', async () => {
    const app = await makeApp(db);
    const response = await admin(app, 'POST', '/community/kill-switch', { write_mode: 'banana' });
    expect(response.statusCode).toBe(422);
    expect(db.actions).toEqual([]);
    expect(db.value).toBe('open');
  });

  it('a failed write is 500 and mentions COMMUNITY_WRITE_ENABLED', async () => {
    db.failWrite = true;
    const app = await makeApp(db);
    const response = await admin(app, 'POST', '/community/kill-switch', { write_mode: 'paused_all' });
    expect(response.statusCode).toBe(500);
    expect(response.json().error.reason).toBe('WRITE_MODE_CHANGE_FAILED');
    expect(response.json().error.message).toContain('COMMUNITY_WRITE_ENABLED');
  });
});

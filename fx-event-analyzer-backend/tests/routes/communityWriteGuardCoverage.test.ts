import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { communityWriteHookCount } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { COMMUNITY_ROUTE_CLASSES, routeKey } from '../../src/domain/communityRouteClasses.js';
import * as moderationRepo from '../../src/repositories/communityModerationRepository.js';
import * as followRepo from '../../src/repositories/communityFollowsRepository.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, commentRow, OTHER_AUTHOR_ID, POST_ID, postRow } from '../helpers/communityFixtures.js';

/**
 * Deny-by-default coverage of the community write paths (first_batch_task_cards.txt "write-path guard coverage"):
 *  2. every non-GET/HEAD/OPTIONS route under /api/v1/community/* and /admin/community/* is in the registry;
 *  3. every registry entry is a real route;
 *  4. every STOPPED route calls the guard hooks (a denying hook yields 503 WRITES_PAUSED, before any side effect);
 *  5. no NOT_STOPPED / ADMIN route is stopped by a denying hook;
 *  6. (integration, B5) admin routes create no posts/comments: tests/integration/community-moderation.test.ts.
 * Tests 4 and 5 use the REAL kill switch (B5): the app registers it into B2's hook; only the stored write_mode
 * (community_settings) is faked here.
 */
const TOKEN = 'eyJ.community-coverage.sig';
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
vi.mock('../../src/repositories/communityFollowsRepository.js');
vi.mock('../../src/repositories/communityAllowlistRepository.js', () => ({
  isBetaMember: () => Promise.resolve(true),
  listBetaMembers: () => Promise.resolve([]),
  addBetaMember: () => Promise.resolve(true),
  removeBetaMember: () => Promise.resolve(true),
}));
vi.mock('../../src/repositories/communityAdminTokensRepository.js', () => ({
  createAdminToken: () =>
    Promise.resolve({ id: '99999999-0000-4000-8000-0000000000aa', expires_at: '2027-01-01T00:00:00Z' }),
  revokeAdminToken: () => Promise.resolve(undefined),
  listAdminTokens: () => Promise.resolve([]),
  listAuditLog: () => Promise.resolve([]),
  recordAdminAccess: () => Promise.resolve(undefined),
  findAdminTokenByHash: () => Promise.resolve(null),
  touchAdminToken: () => Promise.resolve(undefined),
}));
vi.mock('../../src/repositories/communityNoticesRepository.js', () => ({
  markModerationNoticeRead: () =>
    Promise.resolve({ id: '00000000-0000-4000-8000-000000000001', read_at: '2026-12-02T00:00:00Z' }),
  listModerationNotices: () => Promise.resolve({ rows: [], hasMore: false }),
  countUnreadModerationNotices: () => Promise.resolve(0),
  createModerationNotice: () => Promise.resolve('n1'),
}));
// The stored write_mode: a string, null (no row) or an Error (read failure).
const settings: { value: string | null | Error } = vi.hoisted(() => ({ value: 'open' }));
vi.mock('../../src/repositories/communitySettingsRepository.js', () => ({
  WRITE_MODE_KEY: 'write_mode',
  readWriteModeSetting: () =>
    settings.value instanceof Error ? Promise.reject(settings.value) : Promise.resolve(settings.value),
  changeWriteMode: () => Promise.resolve('open'),
}));
const ADMIN_KEY = 'k'.repeat(40);

const READ_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);
const COMMUNITY_PATH = /^\/(api\/v1\/community|admin\/community)(\/|$)/;

interface CollectedRoute {
  method: string;
  /** Without the /api/v1 prefix, e.g. "/community/posts/:id". */
  path: string;
}

/** Collects every registered route with an onRoute hook installed BEFORE the routes are registered. */
async function collectRoutes(): Promise<{ app: FastifyInstance; routes: CollectedRoute[] }> {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: loadEnv({
      SUPABASE_URL: 'http://127.0.0.1:54321',
      SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
      ADMIN_API_KEY_OWNER: ADMIN_KEY,
      ADMIN_TOKEN_PEPPER: 'p'.repeat(40),
    }),
    supabase: {} as unknown as SupabaseClient,
    logger: false,
  });
  const routes: CollectedRoute[] = [];
  app.addHook('onRoute', (route) => {
    const methods = Array.isArray(route.method) ? route.method : [route.method];
    for (const method of methods) {
      if (READ_METHODS.has(method)) continue;
      if (!COMMUNITY_PATH.test(route.url)) continue;
      routes.push({ method, path: route.url.replace(/^\/api\/v1/, '') });
    }
  });
  await app.ready();
  return { app, routes };
}

// The first import of the app loads the whole route graph, which can exceed the default 5 s test timeout.
beforeAll(async () => {
  await import('../../src/app.js');
}, 60_000);

const apps: FastifyInstance[] = [];
const cleanups: (() => void)[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
  for (const cleanup of cleanups.splice(0)) cleanup();
});

const m = vi.mocked(repo);
const mm = vi.mocked(moderationRepo);
beforeEach(() => {
  vi.resetAllMocks();
  settings.value = 'open';
  mm.loadFilterVocabulary.mockResolvedValue({ ngWords: [], urlAllow: [] });
  mm.listRecentAuthorTexts.mockResolvedValue([]);
  mm.countRecentReports.mockResolvedValue(0);
  mm.getContentAuthor.mockResolvedValue({ author_id: OTHER_AUTHOR_ID, status: 'published' });
  mm.insertReport.mockResolvedValue('99999999-0000-4000-8000-000000000001');
  mm.autoRestrictIfThreshold.mockResolvedValue(false);
  mm.addBlock.mockResolvedValue(undefined);
  mm.removeBlock.mockResolvedValue(undefined);
  mm.dismissReport.mockResolvedValue(undefined);
  vi.mocked(followRepo.followUser).mockResolvedValue(true);
  vi.mocked(followRepo.unfollowUser).mockResolvedValue(true);
  vi.mocked(followRepo.getFollowerCount).mockResolvedValue(0);
  m.hasBlocked.mockResolvedValue(false);
  m.getAuthorById.mockResolvedValue(
    authorRow({ id: OTHER_AUTHOR_ID, user_id: '99999999-aaaa-4aaa-8aaa-000000000009' }),
  );
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
  m.listBlockedAuthorIds.mockResolvedValue([]);
  m.getViewerPostFlags.mockResolvedValue({ likedPostIds: new Set(), savedPostIds: new Set() });
  m.getPostById.mockResolvedValue(postRow());
  m.getCommentById.mockResolvedValue(commentRow());
  m.setCommentLike.mockResolvedValue(true);
  m.getCommentLikeStats.mockResolvedValue(new Map());
  m.ensureAuthor.mockResolvedValue(authorRow());
  m.setAuthorDisplayName.mockResolvedValue(authorRow());
  m.setAuthorTerms.mockResolvedValue(authorRow());
  m.fxPairExists.mockResolvedValue(true);
  m.eventExists.mockResolvedValue(true);
});

/** A minimal valid request body per route, so a denial can only come from the guard, never from validation. */
function payloadFor(key: string): object | undefined {
  switch (key) {
    case 'POST /community/posts':
      return { title: 't', body: 'b' };
    case 'PATCH /community/posts/:id':
      return { body: 'b' };
    case 'POST /community/posts/:id/comments':
      return { body: 'c' };
    case 'PUT /community/me':
      return { display_name: 'name' };
    case 'POST /community/terms/accept':
      return { version: 1 };
    case 'POST /community/reports':
      return { target_type: 'post', target_id: ID, reason: 'SPAM' };
    case 'POST /admin/community/actions':
      return { action: 'dismiss_report', report_id: ID };
    case 'POST /admin/community/kill-switch':
      return { write_mode: 'open' };
    case 'POST /admin/community/allowlist':
      return { user_id: ID };
    case 'POST /admin/community/tokens':
      return { label: 'helper' };
    default:
      return undefined;
  }
}

function urlFor(path: string): string {
  const filled = path.replace(/:[A-Za-z_]+/g, ID);
  return path.startsWith('/admin/') ? filled : `/api/v1${filled}`;
}

async function send(app: FastifyInstance, route: CollectedRoute) {
  const payload = payloadFor(routeKey(route.method, route.path));
  return app.inject({
    method: route.method as 'POST',
    url: urlFor(route.path),
    // Operator routes take the owner secret; everything else a user JWT.
    headers: route.path.startsWith('/admin/') ? { 'x-admin-api-key': ADMIN_KEY } : { authorization: `Bearer ${TOKEN}` },
    ...(payload === undefined ? {} : { payload }),
  });
}

function isWritesPaused(response: { statusCode: number; json: () => { error?: { reason?: string } } }): boolean {
  if (response.statusCode !== 503) return false;
  return response.json().error?.reason === 'WRITES_PAUSED';
}

describe('write guard coverage (deny by default)', () => {
  it('ships with no write hooks; building the app registers exactly the kill switch and closing removes it', async () => {
    expect(communityWriteHookCount()).toBe(0);
    const { app } = await collectRoutes();
    expect(communityWriteHookCount()).toBe(1);
    await app.close();
    expect(communityWriteHookCount()).toBe(0);
  });

  it('2. every non-read community route is classified in the registry (message names the route)', async () => {
    const { app, routes } = await collectRoutes();
    apps.push(app);
    expect(routes.length).toBeGreaterThan(0);
    const unclassified = routes
      .map((route) => routeKey(route.method, route.path))
      .filter((key) => COMMUNITY_ROUTE_CLASSES[key] === undefined);
    expect(
      unclassified,
      `Unclassified community write routes (add them to communityRouteClasses.ts): ${unclassified.join(', ')}`,
    ).toEqual([]);
  });

  it('3. every registry entry is an existing route (no stale entries)', async () => {
    const { app, routes } = await collectRoutes();
    apps.push(app);
    const existing = new Set(routes.map((route) => routeKey(route.method, route.path)));
    const stale = Object.keys(COMMUNITY_ROUTE_CLASSES).filter((key) => !existing.has(key));
    expect(stale, `Registry entries without a route: ${stale.join(', ')}`).toEqual([]);
  });

  it('registry sanity: only post.create / post.edit / comment.create are STOPPED; each has a reason', () => {
    const stopped = Object.entries(COMMUNITY_ROUTE_CLASSES)
      .filter(([, entry]) => entry.class === 'STOPPED')
      .map(([key, entry]) => `${key}=${entry.operation}`)
      .sort();
    expect(stopped.every((s) => /=(post\.create|post\.edit|comment\.create)$/.test(s))).toBe(true);
    for (const entry of Object.values(COMMUNITY_ROUTE_CLASSES)) {
      expect(entry.reason.length).toBeGreaterThan(0);
      if (entry.class !== 'STOPPED') expect(entry.operation).toBeUndefined();
    }
  });

  it('4. each STOPPED route runs the REAL kill switch: paused_all -> 503 WRITES_PAUSED before any side effect', async () => {
    settings.value = 'paused_all';
    const { app, routes } = await collectRoutes();
    apps.push(app);
    const stopped = routes.filter(
      (route) => COMMUNITY_ROUTE_CLASSES[routeKey(route.method, route.path)]?.class === 'STOPPED',
    );
    expect(stopped.length).toBeGreaterThan(0);
    for (const route of stopped) {
      const response = await send(app, route);
      const key = routeKey(route.method, route.path);
      expect(isWritesPaused(response), `${key} should be 503 WRITES_PAUSED, got ${response.statusCode}`).toBe(true);
      expect(response.json<{ error: { write_mode?: string } }>().error.write_mode, key).toBe('paused_all');
    }
    // No side effect happened for any denied write.
    expect(m.insertPost).not.toHaveBeenCalled();
    expect(m.editPost).not.toHaveBeenCalled();
    expect(m.insertComment).not.toHaveBeenCalled();
  });

  it('4b. paused_posts stops post.create / post.edit only; paused_comments stops comment.create only', async () => {
    const expectations: [string, Record<string, boolean>][] = [
      ['paused_posts', { 'post.create': true, 'post.edit': true, 'comment.create': false }],
      ['paused_comments', { 'post.create': false, 'post.edit': false, 'comment.create': true }],
      ['open', { 'post.create': false, 'post.edit': false, 'comment.create': false }],
    ];
    for (const [mode, expected] of expectations) {
      settings.value = mode;
      const { app, routes } = await collectRoutes();
      apps.push(app);
      for (const route of routes) {
        const entry = COMMUNITY_ROUTE_CLASSES[routeKey(route.method, route.path)];
        if (entry?.class !== 'STOPPED' || entry.operation === undefined) continue;
        const response = await send(app, route);
        expect(isWritesPaused(response), `${mode} ${entry.operation}`).toBe(expected[entry.operation]);
      }
    }
  });

  it('4c. an unreadable / missing / invalid setting stops ONLY the STOPPED routes (503 WRITE_MODE_UNAVAILABLE)', async () => {
    for (const value of [new Error('db down'), null, 'banana']) {
      settings.value = value;
      const { app, routes } = await collectRoutes();
      apps.push(app);
      for (const route of routes) {
        const key = routeKey(route.method, route.path);
        const response = await send(app, route);
        const unavailable =
          response.statusCode === 503 &&
          response.json<{ error: { reason?: string } }>().error.reason === 'WRITE_MODE_UNAVAILABLE';
        expect(unavailable, `${String(value)} ${key} -> ${response.statusCode}`).toBe(
          COMMUNITY_ROUTE_CLASSES[key]?.class === 'STOPPED',
        );
      }
    }
  });

  it('5. no NOT_STOPPED / ADMIN route is stopped by the real kill switch (paused_all)', async () => {
    settings.value = 'paused_all';
    const { app, routes } = await collectRoutes();
    apps.push(app);
    const others = routes.filter(
      (route) => COMMUNITY_ROUTE_CLASSES[routeKey(route.method, route.path)]?.class !== 'STOPPED',
    );
    expect(others.length).toBeGreaterThan(0);
    for (const route of others) {
      const response = await send(app, route);
      const key = routeKey(route.method, route.path);
      expect(isWritesPaused(response), `${key} must not be stopped`).toBe(false);
      expect(response.statusCode, `${key} -> ${response.statusCode}`).toBeLessThan(500);
    }
  });

  it('5b. COMMUNITY_WRITE_ENABLED=false stops the STOPPED routes even when the stored mode is open', async () => {
    settings.value = 'open';
    const { buildApp } = await import('../../src/app.js');
    const app = buildApp({
      env: loadEnv({
        SUPABASE_URL: 'http://127.0.0.1:54321',
        SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
        COMMUNITY_WRITE_ENABLED: 'false',
      }),
      supabase: {} as unknown as SupabaseClient,
      logger: false,
    });
    apps.push(app);
    await app.ready();
    const response = await send(app, { method: 'POST', path: '/community/posts' });
    expect(isWritesPaused(response)).toBe(true);
  });
});

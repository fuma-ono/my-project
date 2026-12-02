import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { communityWriteHookCount, registerCommunityWriteHook } from '../../src/authorization/community.js';
import { loadEnv } from '../../src/config/env.js';
import { COMMUNITY_ROUTE_CLASSES, routeKey } from '../../src/domain/communityRouteClasses.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, POST_ID, postRow } from '../helpers/communityFixtures.js';

/**
 * Deny-by-default coverage of the community write paths (first_batch_task_cards.txt "write-path guard coverage"):
 *  2. every non-GET/HEAD/OPTIONS route under /api/v1/community/* and /admin/community/* is in the registry;
 *  3. every registry entry is a real route;
 *  4. every STOPPED route calls the guard hooks (a denying hook yields 503 WRITES_PAUSED, before any side effect);
 *  5. no NOT_STOPPED / ADMIN route is stopped by a denying hook;
 *  6. (integration, B5) admin routes create no posts/comments - there are no /admin/community routes in B2.
 * Tests 4 and 5 use a stand-in for the kill switch: the real one is B5's, registered through the same hook API.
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
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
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
    default:
      return undefined;
  }
}

function urlFor(path: string): string {
  return `/api/v1${path.replace(/:[A-Za-z_]+/g, ID)}`;
}

async function send(app: FastifyInstance, route: CollectedRoute) {
  const payload = payloadFor(routeKey(route.method, route.path));
  return app.inject({
    method: route.method as 'POST',
    url: urlFor(route.path),
    headers: { authorization: `Bearer ${TOKEN}` },
    ...(payload === undefined ? {} : { payload }),
  });
}

function isWritesPaused(response: { statusCode: number; json: () => { error?: { reason?: string } } }): boolean {
  if (response.statusCode !== 503) return false;
  return response.json().error?.reason === 'WRITES_PAUSED';
}

describe('write guard coverage (deny by default)', () => {
  it('ships with no write hooks registered (B5 / B10b register theirs later)', () => {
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

  it('4. each STOPPED route runs the hooks with its own operation and is denied before any side effect', async () => {
    const { app, routes } = await collectRoutes();
    apps.push(app);
    const seen: string[] = [];
    cleanups.push(
      registerCommunityWriteHook((context) => {
        seen.push(context.operation);
        throw new ApiError('SERVICE_UNAVAILABLE', 'Writes are paused.', {
          reason: 'WRITES_PAUSED',
          write_mode: 'paused_all',
        });
      }),
    );
    const stopped = routes.filter(
      (route) => COMMUNITY_ROUTE_CLASSES[routeKey(route.method, route.path)]?.class === 'STOPPED',
    );
    expect(stopped.length).toBeGreaterThan(0);
    for (const route of stopped) {
      seen.length = 0;
      const response = await send(app, route);
      const key = routeKey(route.method, route.path);
      expect(isWritesPaused(response), `${key} should be 503 WRITES_PAUSED, got ${response.statusCode}`).toBe(true);
      expect(seen, key).toEqual([COMMUNITY_ROUTE_CLASSES[key]!.operation]);
    }
    // No side effect happened for any denied write.
    expect(m.insertPost).not.toHaveBeenCalled();
    expect(m.editPost).not.toHaveBeenCalled();
  });

  it('5. no NOT_STOPPED / ADMIN route is stopped by a denying hook', async () => {
    const { app, routes } = await collectRoutes();
    apps.push(app);
    const calls: string[] = [];
    cleanups.push(
      registerCommunityWriteHook((context) => {
        calls.push(context.operation);
        throw new ApiError('SERVICE_UNAVAILABLE', 'Writes are paused.', {
          reason: 'WRITES_PAUSED',
          write_mode: 'paused_all',
        });
      }),
    );
    const others = routes.filter(
      (route) => COMMUNITY_ROUTE_CLASSES[routeKey(route.method, route.path)]?.class !== 'STOPPED',
    );
    expect(others.length).toBeGreaterThan(0);
    for (const route of others) {
      const response = await send(app, route);
      expect(isWritesPaused(response), `${routeKey(route.method, route.path)} must not be stopped`).toBe(false);
    }
    expect(calls).toEqual([]);
  });
});

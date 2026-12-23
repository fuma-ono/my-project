import type { SupabaseClient } from '@supabase/supabase-js';
import Fastify, { type FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { parseApiRateLimitPerMinute } from '../../src/config/apiRateLimit.js';
import { loadEnv } from '../../src/config/env.js';
import { registerErrorHandler } from '../../src/plugins/errorHandler.js';
import { registerApiRateLimit } from '../../src/plugins/apiRateLimit.js';

const TOKENS: Record<string, string> = { 'tok-a': 'user-a', 'tok-b': 'user-b' };
vi.mock('../../src/auth/jwt.js', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../../src/auth/jwt.js')>();
  return {
    ...actual,
    verifySupabaseJwt: vi.fn((token: string | undefined) =>
      Promise.resolve(
        token !== undefined && TOKENS[token] !== undefined
          ? { ok: true, payload: { sub: TOKENS[token], exp: 9_999_999_999 } }
          : { ok: false, reason: token ? 'invalid' : 'missing' },
      ),
    ),
  };
});

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

describe('parseApiRateLimitPerMinute', () => {
  it('defaults to 120; 0 disables; junk falls back to the default', () => {
    expect(parseApiRateLimitPerMinute(undefined)).toBe(120);
    expect(parseApiRateLimitPerMinute('')).toBe(120);
    expect(parseApiRateLimitPerMinute('30')).toBe(30);
    expect(parseApiRateLimitPerMinute('0')).toBe(0);
    expect(parseApiRateLimitPerMinute('-1')).toBe(120);
    expect(parseApiRateLimitPerMinute('abc')).toBe(120);
  });
});

function standalone(limit: number, now: () => number): FastifyInstance {
  const app = Fastify({ logger: false });
  registerErrorHandler(app);
  app.addHook('onRequest', (request, _reply, done) => {
    const id = request.headers['x-user'];
    if (typeof id === 'string') request.user = { id };
    done();
  });
  registerApiRateLimit(app, { limit, now });
  app.get('/ping', () => ({ ok: true }));
  app.get('/health', () => ({ status: 'ok' }));
  app.get('/status', () => ({ status: 'ok' }));
  apps.push(app);
  return app;
}

describe('registerApiRateLimit', () => {
  it('429 in the standard error shape with Retry-After; per user; recovers after the window', async () => {
    let t = 1_000_000;
    const app = standalone(3, () => t);
    const get = (user?: string) => app.inject({ method: 'GET', url: '/ping', headers: user ? { 'x-user': user } : {} });
    for (let i = 0; i < 3; i++) expect((await get('a')).statusCode).toBe(200);
    t += 10_000;
    const limited = await get('a');
    expect(limited.statusCode).toBe(429);
    expect(limited.headers['retry-after']).toBe('50');
    expect(limited.json()).toEqual({
      error: { code: 'RATE_LIMITED', message: 'Too many requests. Please try again later.', reason: 'API_RATE_LIMIT' },
    });
    // Another user is unaffected.
    expect((await get('b')).statusCode).toBe(200);
    // Rejected requests are not counted: after the window the user is let in again.
    t += 50_001;
    expect((await get('a')).statusCode).toBe(200);
  });

  it('falls back to the IP when there is no user', async () => {
    const app = standalone(2, () => 5);
    const statuses: number[] = [];
    for (let i = 0; i < 3; i++) statuses.push((await app.inject({ method: 'GET', url: '/ping' })).statusCode);
    expect(statuses).toEqual([200, 200, 429]);
  });

  it('never limits /health or /status', async () => {
    const app = standalone(1, () => 5);
    for (let i = 0; i < 5; i++) {
      expect((await app.inject({ method: 'GET', url: '/health' })).statusCode).toBe(200);
      expect((await app.inject({ method: 'GET', url: '/status?x=1' })).statusCode).toBe(200);
    }
  });

  it('limit 0 disables it', async () => {
    const app = standalone(0, () => 5);
    for (let i = 0; i < 20; i++) expect((await app.inject({ method: 'GET', url: '/ping' })).statusCode).toBe(200);
  });
});

describe('buildApp wiring (/api/v1)', () => {
  async function app(limit: string | undefined): Promise<FastifyInstance> {
    const { buildApp } = await import('../../src/app.js');
    const built = buildApp({
      env: loadEnv({
        SUPABASE_URL: 'http://127.0.0.1:54321',
        SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
        ...(limit === undefined ? {} : { API_RATE_LIMIT_PER_MINUTE: limit }),
      }),
      supabase: {} as unknown as SupabaseClient,
      logger: false,
    });
    apps.push(built);
    await built.ready();
    return built;
  }

  it('limits an authenticated /api/v1 route per user, not /health, and 401 stays 401', async () => {
    const built = await app('3');
    const hit = (token: string) =>
      built.inject({ method: 'GET', url: '/api/v1/entitlements', headers: { authorization: `Bearer ${token}` } });
    for (let i = 0; i < 3; i++) expect((await hit('tok-a')).statusCode).not.toBe(429);
    const limited = await hit('tok-a');
    expect(limited.statusCode).toBe(429);
    expect(limited.headers['retry-after']).toBeDefined();
    expect((await hit('tok-b')).statusCode).not.toBe(429);
    for (let i = 0; i < 10; i++) expect((await built.inject({ method: 'GET', url: '/health' })).statusCode).toBe(200);
    for (let i = 0; i < 5; i++) {
      expect((await built.inject({ method: 'GET', url: '/api/v1/entitlements' })).statusCode).toBe(401);
    }
  });

  it('default limit (120) lets 100 rapid requests through', async () => {
    const built = await app(undefined);
    for (let i = 0; i < 100; i++) {
      const r = await built.inject({
        method: 'GET',
        url: '/api/v1/entitlements',
        headers: { authorization: 'Bearer tok-a' },
      });
      expect(r.statusCode).not.toBe(429);
    }
  });
});

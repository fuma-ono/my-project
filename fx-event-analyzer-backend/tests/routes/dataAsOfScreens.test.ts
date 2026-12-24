/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment -- response bodies are read as untyped JSON on purpose */
import type { FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { fakeSupabaseClient } from '../helpers/fakeSupabaseClient.js';

/** v1.51: /search・/indicators(+詳細・events)・/speeches が data_as_of(予定の取り込みの鮮度)を載せる。合成データのみ。 */
const TOKEN = 'eyJ.asof.sig';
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

const JOBS = [
  'ingest:retail-sales-schedule',
  'ingest:fomc-schedule',
  'ingest:boj-ecb-schedule',
  'ingest:jp-cpi-schedule',
  'ingest:gb-au-ca-schedules',
  'ingest:initial-claims-schedule',
  'ingest:us-more-schedules',
  'ingest:more-global-schedules',
];

async function open(logs: unknown[]) {
  const { buildApp } = await import('../../src/app.js');
  const tables: Record<string, unknown[]> = {
    entitlements: [{ user_id: USER_ID, feature_code: 'VIEW_BASIC_EVENT', enabled: true, expires_at: null }],
    economic_indicators: [],
    economic_events: [],
    speeches: [],
    fx_pairs: [],
    ingestion_logs: logs,
  };
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
    supabase: fakeSupabaseClient(tables),
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return (url: string) =>
    app.inject({ method: 'GET', url: `/api/v1${url}`, headers: { authorization: `Bearer ${TOKEN}` } });
}

describe('data_as_of on search / indicators / speeches', () => {
  it('is null + stale when no ingest job has a SUCCESS (the body still returns 200)', async () => {
    const get = await open([]);
    for (const url of ['/search?q=jpy&type=currency', '/indicators', '/speeches']) {
      const response = await get(url);
      expect(response.statusCode, url).toBe(200);
      const asOf = response.json().data_as_of;
      expect(asOf.as_of, url).toBeNull();
      expect(asOf.is_stale, url).toBe(true);
    }
  });

  it('carries the oldest latest-SUCCESS across the schedule jobs and is fresh when recent', async () => {
    const recent = new Date(Date.now() - 3_600_000).toISOString();
    const get = await open(JOBS.map((job) => ({ job, status: 'SUCCESS', completed_at: recent, started_at: recent })));
    for (const url of ['/search?q=jpy&type=currency', '/indicators', '/speeches']) {
      const body = (await get(url)).json();
      expect(body.data_as_of.as_of, url).toBe(recent);
      expect(body.data_as_of.is_stale, url).toBe(false);
    }
  });

  it('keeps the existing keys of /search (additive only)', async () => {
    const get = await open([]);
    const body: Record<string, unknown> = (await get('/search?q=jpy&type=currency')).json();
    expect(Object.keys(body).sort()).toEqual(['currencies', 'data_as_of', 'q', 'type']);
    expect(body.currencies).toEqual([{ code: 'JPY', name: 'Japanese Yen' }]);
  });

  it('keeps the existing keys of /indicators and /speeches (data + meta + data_as_of)', async () => {
    const get = await open([]);
    expect(Object.keys((await get('/indicators')).json()).sort()).toEqual(['data', 'data_as_of', 'meta']);
    expect(Object.keys((await get('/speeches')).json()).sort()).toEqual(['data', 'data_as_of', 'meta']);
  });
});

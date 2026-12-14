/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-argument -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { emptyRights, type RightsLedgerEntry } from '../../src/domain/technical/index.js';
import { TWELVEDATA_FREE_INTERNAL_SOURCE_ID } from '../../src/domain/technical/rightsRegistry.js';
import { fakeSupabaseClient } from '../helpers/fakeSupabaseClient.js';

/**
 * GET /price-bands: flag gate (404, no DB read), rights gate (403, no DB read), payload on fixtures
 * (candles from fx_prices, +-2h event windows from economic_events, estimated bands, provenance, missing reasons).
 * JWT verification is mocked (no network); the DB is a fake that records the tables it was asked to read.
 */
const TOKEN = 'eyJ.priceband.sig';
const USER_ID = '11111111-2222-3333-4444-555555555555';
const PAIR_ID = '33333333-3333-3333-3333-333333333333';
const NOW = '2026-11-20T11:00:00.000Z';
const STEP = 900_000;
const END = Date.parse(NOW);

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

const CONFIRMED: RightsLedgerEntry = {
  sourceId: TWELVEDATA_FREE_INTERNAL_SOURCE_ID,
  rights: Object.fromEntries(
    Object.keys(emptyRights()).map((k) => [k, { status: 'confirmed', evidenceUrl: `https://evidence.example/${k}` }]),
  ) as RightsLedgerEntry['rights'],
};

/** 200 bars of a 16-bar zig-zag (no weekend gap: fixture ends Friday 11:00Z, 15m bars every 15 minutes). */
function bars(n: number) {
  const out = [];
  for (let i = 0; i < n; i++) {
    const phase = i % 16;
    const mid = 150 + (phase < 8 ? phase / 8 : (16 - phase) / 8) * 1.8 - 0.9;
    out.push({ t: END - (n - i) * STEP, o: mid, c: mid, h: mid + 0.1, l: mid - 0.1 });
  }
  return out;
}

const priceRow = (b: ReturnType<typeof bars>[number], extra: Record<string, unknown> = {}) => ({
  fx_pair_id: PAIR_ID,
  timeframe: '15m',
  timestamp: new Date(b.t).toISOString(),
  open: String(b.o),
  high: String(b.h),
  low: String(b.l),
  close: String(b.c),
  ...extra,
});

const RELEASE = new Date(END - 100 * STEP).toISOString();
const eventRow = (over: Record<string, unknown> = {}, ind: Record<string, unknown> = {}) => ({
  id: 'e1',
  release_datetime: RELEASE,
  release_datetime_precision: 'EXACT',
  is_provisional: false,
  importance: 'HIGH',
  economic_indicators: { name: 'Nonfarm Payrolls', display_name: '米雇用統計', currency_code: 'USD', ...ind },
  ...over,
});

function tables(over: { bars?: ReturnType<typeof bars>; events?: unknown[] } = {}): Record<string, unknown[]> {
  return {
    fx_pairs: [{ id: PAIR_ID, symbol: 'USDJPY', base_currency: 'USD', quote_currency: 'JPY' }],
    fx_prices: [
      ...(over.bars ?? bars(200)).map((b) => priceRow(b)),
      // decoys that must never be read: another timeframe and an UNVERIFIED row
      priceRow({ t: END - STEP, o: 1, h: 1, l: 1, c: 1 }, { timeframe: '60m' }),
      priceRow({ t: END, o: 999, h: 999, l: 999, c: 999 }, { verification_status: 'UNVERIFIED' }),
    ],
    economic_events: over.events ?? [
      eventRow(),
      eventRow({ id: 'eur', release_datetime: RELEASE }, { currency_code: 'EUR' }), // other currency
      eventRow({ id: 'low', importance: 'LOW' }),
      eventRow({ id: 'date', release_datetime_precision: 'DATE_ONLY' }),
      eventRow({ id: 'prov', is_provisional: true }),
    ],
  };
}

function recordingClient(data: Record<string, unknown[]>): { client: SupabaseClient; reads: string[] } {
  const inner = fakeSupabaseClient(data);
  const reads: string[] = [];
  const client = {
    from: (table: string) => {
      reads.push(table);
      return inner.from(table);
    },
  } as unknown as SupabaseClient;
  return { client, reads };
}

const apps: FastifyInstance[] = [];
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(new Date(NOW));
});
afterEach(async () => {
  vi.useRealTimers();
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function appWith(
  flags: { band: boolean; price: boolean },
  options: { ledger?: readonly RightsLedgerEntry[]; data?: Record<string, unknown[]> } = {},
) {
  const { buildApp } = await import('../../src/app.js');
  const { client, reads } = recordingClient(options.data ?? tables());
  const app = buildApp({
    env: {
      ...loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
      PRICE_FEATURES_ENABLED: flags.price,
      PRICE_BAND_REAL_ENABLED: flags.band,
    },
    supabase: client,
    logger: false,
    ...(options.ledger ? { technicalRightsLedger: options.ledger } : {}),
  });
  apps.push(app);
  await app.ready();
  const get = (url: string) =>
    app.inject({ method: 'GET', url: `/api/v1${url}`, headers: { authorization: `Bearer ${TOKEN}` } });
  return { get, reads };
}

const open = (options: Parameters<typeof appWith>[1] = {}) =>
  appWith({ band: true, price: true }, { ledger: [CONFIRMED], ...options });
const Q = '/price-bands?pair=USDJPY&timeframe=15m';

describe('flag gate', () => {
  it.each([[{ band: false, price: true }], [{ band: true, price: false }], [{ band: false, price: false }]])(
    '%j: 404 NOT_FOUND and no DB read, even with a confirmed ledger',
    async (flags) => {
      const { get, reads } = await appWith(flags, { ledger: [CONFIRMED] });
      const response = await get(Q);
      expect(response.statusCode).toBe(404);
      expect(response.json()).toMatchObject({ error: { code: 'NOT_FOUND' } });
      expect(reads).toEqual([]);
    },
  );

  it('comes before validation', async () => {
    const { get, reads } = await appWith({ band: false, price: true });
    expect((await get('/price-bands?timeframe=bad')).statusCode).toBe(404);
    expect(reads).toEqual([]);
  });
});

describe('rights gate', () => {
  it('real registry keeps it closed: 403 DATA_RIGHTS_UNCONFIRMED and no DB read', async () => {
    const { get, reads } = await appWith({ band: true, price: true });
    const response = await get(Q);
    expect(response.statusCode).toBe(403);
    expect(response.json()).toMatchObject({ error: { code: 'DATA_RIGHTS_UNCONFIRMED' } });
    expect(reads).toEqual([]);
  });

  it('refused when keyZones derivedData is unconfirmed', async () => {
    const ledger: RightsLedgerEntry = {
      ...CONFIRMED,
      rights: { ...CONFIRMED.rights, derivedData: { status: 'unconfirmed' } },
    };
    const { get, reads } = await appWith({ band: true, price: true }, { ledger: [ledger] });
    expect((await get(Q)).statusCode).toBe(403);
    expect(reads).toEqual([]);
  });
});

describe('validation', () => {
  it.each([
    ['missing pair', '/price-bands?timeframe=15m'],
    ['lowercase pair', '/price-bands?pair=usdjpy&timeframe=15m'],
    ['unsupported timeframe', '/price-bands?pair=USDJPY&timeframe=1d'],
    ['lookback too large', `${Q}&lookback_days=31`],
    ['limit zero', `${Q}&limit=0`],
    ['bad importance', `${Q}&min_importance=X`],
  ])('%s: 422', async (_n, url) => {
    const { get } = await open();
    expect((await get(url)).statusCode).toBe(422);
  });

  it('unknown pair: 404 FX_PAIR_NOT_FOUND', async () => {
    const { get } = await open();
    const response = await get('/price-bands?pair=AUDNZD&timeframe=15m');
    expect(response.statusCode).toBe(404);
    expect(response.json()).toMatchObject({ error: { code: 'FX_PAIR_NOT_FOUND' } });
  });
});

describe('payload (flags on, ledger confirmed)', () => {
  it('returns candles, filtered events with +-2h windows, estimated bands and provenance', async () => {
    const { get, reads } = await open();
    const response = await get(`${Q}&limit=50`);
    expect(response.statusCode).toBe(200);
    expect(reads).toContain('fx_prices');
    expect(reads).toContain('economic_events');
    const { data } = response.json();
    expect(data.symbol).toBe('USDJPY');
    expect(data.as_of).toBe(NOW);
    expect(data.candles).toHaveLength(50);
    expect(data.candles[49].t).toBe(new Date(END - STEP).toISOString()); // newest stored 15m bar; decoys excluded
    expect(data.events).toHaveLength(1); // other currency / LOW / DATE_ONLY / provisional are excluded
    expect(data.events[0]).toMatchObject({ event_id: 'e1', importance: 'HIGH', name: '米雇用統計', currency: 'USD' });
    expect(Date.parse(data.events[0].window_to) - Date.parse(data.events[0].window_from)).toBe(4 * 3_600_000);
    expect(data.bands.length).toBeGreaterThan(0);
    for (const b of data.bands) {
      expect(b.origin).toBe('estimated');
      expect(['support', 'resistance', 'at_price']).toContain(b.kind);
      expect(b.lower).toBeLessThanOrEqual(b.upper);
      expect(b.score).toBe(b.touches + 2 * b.event_touches);
    }
    const meta = data.meta;
    expect(meta.provenance).toMatchObject({ method: 'swing_cluster_event_weighted_v1', llm_used: false });
    expect(meta.provenance.data_source).toBe('twelvedata_free_internal');
    expect(meta.bar_count).toBe(200);
    expect(meta.event_count).toBe(1);
    expect(meta.event_windows[0].bar_count).toBe(16);
    expect(meta.missing_reasons).toEqual([]);
    expect(meta.rights_ledger).toMatchObject({ entry_id: 'twelvedata_free_internal', status: 'confirmed' });
    expect(meta.rights_ledger.evidence_urls.length).toBeGreaterThan(0);
  });

  it('min_importance=HIGH keeps HIGH only; LOW brings the LOW release back', async () => {
    const { get } = await open();
    expect((await get(`${Q}&min_importance=HIGH`)).json().data.events).toHaveLength(1);
    expect((await get(`${Q}&min_importance=LOW`)).json().data.events).toHaveLength(2);
  });

  it('no events: bands still estimated, reason NO_EVENTS_IN_RANGE reported', async () => {
    const { get } = await open({ data: tables({ events: [] }) });
    const { data } = (await get(Q)).json();
    expect(data.events).toEqual([]);
    expect(data.meta.missing_reasons).toContain('NO_EVENTS_IN_RANGE');
    expect(data.bands.length).toBeGreaterThan(0);
  });

  it('no bars: empty candles/bands with NO_BARS (never fabricated)', async () => {
    const { get } = await open({ data: tables({ bars: [] }) });
    const response = await get(Q);
    expect(response.statusCode).toBe(200);
    const { data } = response.json();
    expect(data.candles).toEqual([]);
    expect(data.bands).toEqual([]);
    expect(data.meta.missing_reasons).toContain('NO_BARS');
    expect(data.meta.last_bar_t).toBeNull();
  });

  it('too few bars: TOO_FEW_BARS', async () => {
    const { get } = await open({ data: tables({ bars: bars(30) }) });
    const { data } = (await get(Q)).json();
    expect(data.bands).toEqual([]);
    expect(data.meta.missing_reasons).toContain('TOO_FEW_BARS');
  });

  it('stale data and gaps are reported', async () => {
    const old = bars(200).map((b) => ({ ...b, t: b.t - 5 * 86_400_000 }));
    const gappy = bars(200).filter((_b, i) => i < 100 || i > 109);
    const stale = (await (await open({ data: tables({ bars: old }) })).get(Q)).json().data.meta.missing_reasons;
    expect(stale).toContain('STALE_DATA');
    const gaps = (await (await open({ data: tables({ bars: gappy }) })).get(Q)).json().data.meta;
    expect(gaps.missing_reasons).toContain('HAS_GAPS');
    expect(gaps.missing_bar_count).toBe(10);
  });
});

describe('GET /entitlements price_band_real_enabled', () => {
  it.each([
    [{ band: false, price: true }, [CONFIRMED], false],
    [{ band: true, price: false }, [CONFIRMED], false],
    [{ band: true, price: true }, undefined, false], // real registry: unconfirmed
    [{ band: true, price: true }, [CONFIRMED], true],
  ])('%j with ledger %j gives %s', async (flags, ledger, expected) => {
    const { get } = await appWith(flags, ledger ? { ledger } : {});
    const body = (await get('/entitlements')).json<Record<string, unknown>>();
    expect(body.price_band_real_enabled).toBe(expected);
  });
});

/* eslint-disable @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-call -- response bodies are read as untyped JSON on purpose (the payload shape is what is under test) */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { fakeSupabaseClient } from '../helpers/fakeSupabaseClient.js';

/**
 * GET /api/v1/market-analysis/pairs/{symbol}: SYNTHETIC rows only (the policy-rate values mirror the real series shape but
 * the DB is a fake). JWT verification is mocked (no network).
 */
const TOKEN = 'eyJ.market.sig';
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

const IND = (code: string, n: number, extra: Record<string, unknown> = {}) => ({
  id: `00000000-0000-4000-8000-0000000001${String(n).padStart(2, '0')}`,
  code,
  unit: '%',
  source: `src-${code}`,
  source_url: `https://example.invalid/${code}`,
  ...extra,
});
const INDICATORS = [
  IND('US_FOMC', 1),
  IND('BOJ_RATE', 2),
  IND('EU_ECB_RATE', 3),
  IND('US_CPI', 4),
  IND('JP_CPI', 5),
  IND('EU_HICP', 6),
  IND('EU_UNEMPLOYMENT_RATE', 7),
  IND('US_GDP', 8),
  IND('GB_CPI', 9),
  IND('GB_UNEMPLOYMENT_RATE', 10),
  IND('CA_CPI', 11),
];
const id = (code: string) => INDICATORS.find((i) => i.code === code)!.id;

function released(code: string, n: number, actual: number | null, previous: number | null) {
  return {
    id: `00000000-0000-4000-8000-0000000002${n}`,
    indicator_id: id(code),
    status: 'RELEASED',
    release_datetime: '2026-11-13T13:30:00.000Z',
    event_snapshots: [
      {
        snapshot_type: 'RELEASE',
        actual,
        previous,
        forecast: 9.99,
        source: 'official',
        source_url: 'https://example.invalid/official',
        captured_at: '2026-11-13T13:31:00.000Z',
        verification_source: 'SERIES@2026-10',
      },
    ],
  };
}

const FUTURE = '2999-01-01T00:00:00.000Z';
function baseTables(over: Record<string, unknown[]> = {}): Record<string, unknown[]> {
  const fomc = (n: number, date: string) => ({
    id: `00000000-0000-4000-8000-0000000003${n}`,
    indicator_id: id('US_FOMC'),
    status: 'RELEASED',
    release_datetime: `${date}T18:00:00.000Z`,
    event_snapshots: [],
  });
  return {
    entitlements: [{ user_id: USER_ID, feature_code: 'VIEW_BASIC_EVENT', enabled: true, expires_at: null }],
    economic_indicators: INDICATORS,
    economic_events: [
      released('US_CPI', 1, 3.1, 3.0),
      released('JP_CPI', 2, null, null),
      released('EU_HICP', 3, 2.2, null),
      released('GB_CPI', 9, 3.4, 3.6),
      {
        id: '00000000-0000-4000-8000-000000000501',
        indicator_id: id('US_GDP'),
        status: 'SCHEDULED',
        release_datetime: FUTURE,
        release_datetime_precision: 'EXACT',
        is_provisional: false,
      },
      {
        id: '00000000-0000-4000-8000-000000000401',
        indicator_id: id('EU_ECB_RATE'),
        provider: 'ecb_meeting_schedule',
        status: 'SCHEDULED',
        release_datetime: FUTURE,
        release_datetime_precision: 'DATE_ONLY',
        is_provisional: false,
        updated_at: '2026-12-01T00:00:00.000Z',
      },
      fomc(1, '2026-10-29'),
      fomc(2, '2026-09-17'),
      fomc(3, '2026-07-30'),
      fomc(4, '2026-06-18'),
    ],
    economic_event_meetings: [
      {
        event_id: '00000000-0000-4000-8000-000000000401',
        meeting_start_date: '2998-12-31',
        meeting_end_date: '2999-01-01',
        source_url: 'https://www.ecb.europa.eu/press/calendars/mgcgc/html/index.en.html',
      },
    ],
    fomc_policy_decisions: [
      ['01', 3.75, 4.0, '2026-10-30'],
      ['02', 3.75, 4.0, '2026-09-18'],
      ['03', 3.5, 3.75, '2026-07-31'],
      ['04', 3.5, 3.75, '2026-06-19'],
    ].map(([n, lo, up, eff], i) => ({
      event_id: `00000000-0000-4000-8000-0000000003${i + 1}`,
      target_range_lower: lo,
      target_range_upper: up,
      effective_date: eff,
      source: 'NY Fed',
      source_url: 'https://markets.newyorkfed.org',
      fetched_at: new Date().toISOString(),
      n,
    })),
    policy_rates: [
      ['2026-09-16', 2.5],
      ['2026-06-17', 2.25],
      ['2025-06-11', 2],
    ].map(([d, v]) => ({
      country_code: 'EU',
      rate_type: 'DFR',
      effective_on: d,
      rate_percent: v,
      source: '欧州中央銀行（ECB）',
      source_url: 'https://data-api.ecb.europa.eu/service/data/FM/x',
      source_series: 'FM.x',
      fetched_at: new Date().toISOString(),
    })),
    ...over,
  };
}

const apps: FastifyInstance[] = [];
afterEach(async () => {
  while (apps.length) await apps.pop()!.close();
});

async function open(tables: Record<string, unknown[]>, supabase?: SupabaseClient, enforce = false) {
  const { buildApp } = await import('../../src/app.js');
  const app = buildApp({
    env: {
      ...loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
      FREE_LIMITS_ENFORCED: enforce,
    },
    supabase: supabase ?? fakeSupabaseClient(tables),
    logger: false,
  });
  apps.push(app);
  await app.ready();
  return (url: string, token: string | null = TOKEN) =>
    app.inject({ method: 'GET', url: `/api/v1${url}`, headers: token ? { authorization: `Bearer ${token}` } : {} });
}

describe('GET /api/v1/market-analysis/pairs/:symbol', () => {
  it('requires authentication', async () => {
    const get = await open(baseTables());
    expect((await get('/market-analysis/pairs/EURUSD', null)).statusCode).toBe(401);
  });

  it('404s a pair outside the supported list (with the supported symbols)', async () => {
    const get = await open(baseTables());
    const response = await get('/market-analysis/pairs/GBPJPY');
    expect(response.statusCode).toBe(404);
    expect(response.json().error.code).toBe('FX_PAIR_NOT_FOUND');
    expect(response.json().error.supported_symbols).toEqual([
      'USDJPY',
      'EURUSD',
      'EURJPY',
      'GBPUSD',
      'AUDUSD',
      'USDCAD',
    ]);
  });

  it('returns both countries in one response: policy rate, next meeting, macro, with provenance and per-field reasons', async () => {
    const get = await open(baseTables());
    const response = await get('/market-analysis/pairs/eurusd');
    expect(response.statusCode).toBe(200);
    expect(response.headers['cache-control']).toBe('private, max-age=300');
    const body = response.json().data;
    expect(body.pair).toEqual({ symbol: 'EURUSD', base_currency: 'EUR', quote_currency: 'USD' });
    expect(body.meta).toMatchObject({
      contains_estimates: false,
      contains_probabilities: false,
      contains_ai_generated_text: false,
      contains_price_derived_values: false,
    });
    const [eu, us] = body.countries;
    expect(eu.region).toBe('EU');
    expect(us.region).toBe('US');

    // EU: ECB deposit facility rate from policy_rates.
    expect(eu.policy_rate.history_kind).toBe('CHANGES');
    expect(eu.policy_rate.current.data).toMatchObject({
      effective_on: '2026-09-16',
      value: { kind: 'POINT', percent: 2.5 },
      provenance: {
        is_estimate: false,
        source_name: '欧州中央銀行（ECB）',
        attribution: { source: '欧州中央銀行（ECB）' },
      },
    });
    expect(eu.policy_rate.last_change.data).toMatchObject({ direction: 'HIKE', is_derived: true });
    expect(eu.policy_rate.history.data.points).toHaveLength(3);
    expect(eu.policy_rate.next_meeting.data).toMatchObject({
      release_precision: 'DATE_ONLY',
      meeting: { start_date: '2998-12-31', end_date: '2999-01-01' },
      provenance: { is_estimate: false },
    });
    expect(eu.macro.find((m: { key: string }) => m.key === 'CPI').reading.data).toMatchObject({
      value: 2.2,
      previous: { status: 'MISSING', reason: { code: 'INSUFFICIENT_HISTORY' } },
      reference_period: '2026-10',
    });
    expect(eu.macro.find((m: { key: string }) => m.key === 'GDP').reading.reason.code).toBe('INDICATOR_NOT_REGISTERED');

    // US: FOMC range from fomc_policy_decisions (newest first, lower/upper kept apart); no meeting scheduled in the data.
    expect(us.policy_rate.history_kind).toBe('DECISIONS');
    expect(us.policy_rate.current.data.value).toEqual({ kind: 'RANGE', lower_percent: 3.75, upper_percent: 4 });
    expect(us.policy_rate.last_change.data).toMatchObject({ effective_on: '2026-09-18', direction: 'HIKE' });
    expect(us.policy_rate.history.data.points.map((p: { effective_on: string }) => p.effective_on)).toEqual([
      '2026-10-30',
      '2026-09-18',
      '2026-07-31',
      '2026-06-19',
    ]);
    expect(us.policy_rate.next_meeting.reason.code).toBe('NO_SCHEDULED_MEETING');
    expect(us.macro.find((m: { key: string }) => m.key === 'CPI').reading.data.change.data).toMatchObject({
      absolute: 0.1,
      direction: 'UP',
    });
  });

  it('never exposes forecasts or estimates anywhere in the body', async () => {
    const get = await open(baseTables());
    const text = (await get('/market-analysis/pairs/USDJPY')).body;
    expect(text).not.toMatch(/forecast|9\.99|"is_estimate":true/);
    expect([...text.matchAll(/"is_estimate":(\w+)/g)].every((m) => m[1] === 'false')).toBe(true);
  });

  it('JP: no policy_rates rows yet is a missing reason, and the note names the series honestly', async () => {
    const get = await open(baseTables());
    const jp = (await get('/market-analysis/pairs/USDJPY')).json().data.countries[1];
    expect(jp.region).toBe('JP');
    expect(jp.policy_rate.rate_type).toBe('BASIC_LOAN_RATE');
    expect(jp.policy_rate.note).toContain('政策金利');
    expect(jp.policy_rate.current).toMatchObject({ status: 'MISSING', reason: { code: 'NOT_INGESTED' } });
    expect(jp.macro.find((m: { key: string }) => m.key === 'CPI').reading.reason.code).toBe('VALUE_NOT_PUBLISHED');
    expect(jp.macro.find((m: { key: string }) => m.key === 'UNEMPLOYMENT').reading.reason.code).toBe(
      'INDICATOR_NOT_REGISTERED',
    );
  });

  it('a section that fails to read becomes TEMPORARILY_UNAVAILABLE (the rest is still returned) and is not cached', async () => {
    const tables = baseTables();
    let broken = true;
    const fake = fakeSupabaseClient(tables);
    const supabase = {
      from: (table: string) => {
        if (table === 'policy_rates' && broken) throw new Error('db down');
        return fake.from(table);
      },
    } as unknown as SupabaseClient;
    const get = await open(tables, supabase);
    const first = (await get('/market-analysis/pairs/EURUSD')).json().data.countries[0];
    expect(first.policy_rate.current.reason.code).toBe('TEMPORARILY_UNAVAILABLE');
    expect(first.macro.find((m: { key: string }) => m.key === 'CPI').reading.status).toBe('AVAILABLE');
    broken = false;
    const second = (await get('/market-analysis/pairs/EURUSD')).json().data.countries[0];
    expect(second.policy_rate.current.status).toBe('AVAILABLE');
  });

  it('carries data_as_of from the latest SUCCESS of the relevant ingest jobs (null + stale when none)', async () => {
    const none = (await (await open(baseTables()))('/market-analysis/pairs/EURUSD')).json().data.meta.data_as_of;
    expect(none.as_of).toBeNull();
    expect(none.is_stale).toBe(true);
    expect(none.stale_after_hours).toBe(13);

    const recent = new Date(Date.now() - 3_600_000).toISOString();
    const tables = baseTables();
    tables.ingestion_logs = [
      'ingest:policy-rates',
      'ingest:boj-ecb-schedule',
      'ingest:fomc-schedule',
      'ingest:us-more-schedules',
      'ingest:initial-claims-schedule',
    ].map((job) => ({ job, status: 'SUCCESS', completed_at: recent, started_at: recent }));
    const withLogs = (await (await open(tables))('/market-analysis/pairs/EURUSD')).json().data.meta.data_as_of;
    expect(withLogs.as_of).toBe(recent);
    expect(withLogs.is_stale).toBe(false);
  });

  it('caches a complete response briefly (same pair + plan)', async () => {
    const tables = baseTables();
    const fake = fakeSupabaseClient(tables);
    let reads = 0;
    const supabase = {
      from: (table: string) => {
        if (table === 'policy_rates') reads += 1;
        return fake.from(table);
      },
    } as unknown as SupabaseClient;
    const get = await open(tables, supabase);
    await get('/market-analysis/pairs/EURUSD');
    const afterFirst = reads;
    await get('/market-analysis/pairs/EURUSD');
    expect(reads).toBe(afterFirst);
  });

  it('FREE (limits enforced) sees only the recent decisions and is told how many older ones are locked', async () => {
    const get = await open(baseTables(), undefined, true);
    const us = (await get('/market-analysis/pairs/EURUSD')).json().data.countries[1];
    expect(us.policy_rate.history.data.points).toHaveLength(3);
    expect(us.policy_rate.history.data.locked_older_count).toBe(1);
  });

  it('shows the next scheduled release per macro row, even when no value has been ingested yet', async () => {
    const get = await open(baseTables());
    const us = (await get('/market-analysis/pairs/USDJPY')).json().data.countries[0];
    const gdp = us.macro.find((m: { key: string }) => m.key === 'GDP');
    expect(gdp.indicator_code).toBe('US_GDP');
    expect(gdp.reading).toMatchObject({ status: 'MISSING', reason: { code: 'NO_RELEASE_YET' } });
    expect(gdp.next_release).toMatchObject({
      status: 'AVAILABLE',
      data: { release_at: FUTURE, release_precision: 'EXACT', is_provisional: false },
    });
    const cpi = us.macro.find((m: { key: string }) => m.key === 'CPI');
    expect(cpi.next_release.status).toBe('MISSING');
  });

  it('GBPUSD: GB macro from registered indicators; with no Bank Rate rows loaded it is NOT_INGESTED with a reason', async () => {
    const get = await open(baseTables());
    const response = await get('/market-analysis/pairs/gbpusd');
    expect(response.statusCode).toBe(200);
    const [gb, us] = response.json().data.countries;
    expect(gb.region).toBe('GB');
    expect(gb.currency).toBe('GBP');
    expect(us.region).toBe('US');
    expect(gb.policy_rate.current).toMatchObject({ status: 'MISSING', reason: { code: 'NOT_INGESTED' } });
    expect(gb.policy_rate.last_change.status).toBe('MISSING');
    expect(gb.policy_rate.history.status).toBe('MISSING');
    expect(gb.policy_rate.next_meeting).toMatchObject({
      status: 'MISSING',
      reason: { code: 'INDICATOR_NOT_REGISTERED' },
    });
    const cpi = gb.macro.find((m: { key: string }) => m.key === 'CPI');
    expect(cpi.reading.data).toMatchObject({
      value: 3.4,
      previous: { data: 3.6 },
      change: { data: { direction: 'DOWN' } },
    });
    expect(gb.macro.find((m: { key: string }) => m.key === 'UNEMPLOYMENT').reading.reason.code).toBe('NO_RELEASE_YET');
    expect(gb.macro.find((m: { key: string }) => m.key === 'CORE_CPI').reading.reason.code).toBe(
      'INDICATOR_NOT_REGISTERED',
    );
  });

  it('GBPUSD / USDCAD: Bank Rate and the BoC overnight target come from policy_rates with provenance and attribution', async () => {
    const tables = baseTables();
    const mk = (country_code: string, rate_type: string, rows: [string, number][], source: string) =>
      rows.map(([d, v]) => ({
        country_code,
        rate_type,
        effective_on: d,
        rate_percent: v,
        source,
        source_url: 'https://example.invalid/series',
        source_series: 'S',
        fetched_at: '2026-12-22T00:00:00.000Z',
      }));
    tables.policy_rates = [
      ...(tables.policy_rates ?? []),
      ...mk(
        'GB',
        'BANK_RATE',
        [
          ['2026-11-05', 4],
          ['2025-12-18', 3.75],
        ],
        'イングランド銀行（Bank of England）',
      ),
      ...mk(
        'CA',
        'OVERNIGHT_RATE_TARGET',
        [
          ['2026-12-10', 2.75],
          ['2026-10-29', 2.5],
        ],
        'カナダ銀行（Bank of Canada）',
      ),
    ];
    const get = await open(tables);
    const gb = (await get('/market-analysis/pairs/GBPUSD')).json().data.countries[0];
    expect(gb.policy_rate.rate_type).toBe('BANK_RATE');
    expect(gb.policy_rate.current).toMatchObject({ status: 'AVAILABLE', data: { value: { percent: 4 } } });
    expect(gb.policy_rate.current.data.provenance).toMatchObject({ is_estimate: false });
    expect(JSON.stringify(gb.policy_rate.current)).toContain('Open Government Licence');
    const ca = (await get('/market-analysis/pairs/USDCAD')).json().data.countries[1];
    expect(ca.policy_rate.rate_type).toBe('OVERNIGHT_RATE_TARGET');
    expect(ca.policy_rate.current).toMatchObject({ status: 'AVAILABLE', data: { value: { percent: 2.75 } } });
    expect(JSON.stringify(ca.policy_rate.current)).toContain('Bank of Canada');
  });

  it('AUDUSD and USDCAD resolve with the AU / CA sections', async () => {
    const get = await open(baseTables());
    const au = (await get('/market-analysis/pairs/AUDUSD')).json().data;
    expect(au.countries.map((c: { region: string }) => c.region)).toEqual(['AU', 'US']);
    expect(au.countries[0].policy_rate.current.reason.code).toBe('NOT_INGESTED');
    const ca = (await get('/market-analysis/pairs/USDCAD')).json().data;
    expect(ca.countries.map((c: { region: string }) => c.region)).toEqual(['US', 'CA']);
    expect(ca.countries[1].macro.map((m: { key: string }) => m.key)).toEqual([
      'CPI',
      'CPI_TRIM',
      'CPI_MEDIAN',
      'UNEMPLOYMENT',
    ]);
  });
});

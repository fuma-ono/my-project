/**
 * 日銀・ECB の政策金利の取り込み(R4a)。取得元の応答は fixtures/ingestion/policy-rates の実際の応答の抜粋
 * (2026-12-14 に ECB Data Portal・日銀の時系列 API から取得)。ネットワークは使わない。
 */
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  boeBankRateSpec,
  bocOvernightTargetSpec,
  bojBasicLoanRateSpec,
  ecbSeriesSpec,
  ECB_POLICY_RATE_TIMEOUT_MS,
  policyRateWindowStart,
  fetchPolicyRateSeries,
  parseBocPolicyRateCsv,
  parseBoePolicyRateCsv,
  parseBojPolicyRateCsv,
  parseEcbPolicyRateCsv,
  KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
  POLICY_RATE_SERIES,
  splitCsvLine,
} from '../../src/ingestion/adapters/policyRateSources.js';
import {
  ingestPolicyRates,
  type NewPolicyRate,
  type PolicyRateStore,
  type StoredPolicyRate,
} from '../../src/ingestion/pipelines/policyRates.js';
import { checkJobFreshness, type JobLogEntry } from '../../src/ingestion/dataQuality.js';
import { JobCounters, resolveJobStatus } from '../../src/ingestion/runner.js';

const fixture = (name: string) =>
  readFileSync(fileURLToPath(new URL(`../fixtures/ingestion/policy-rates/${name}`, import.meta.url)), 'utf8');
const ECB_CSV = fixture('ecb_dfr_2024_dataonly.csv');
const BOJ_CSV = fixture('boj_basic_loan_rate_excerpt.csv');
const BOE_CSV = fixture('boe_bank_rate_excerpt.csv');
const BOC_CSV = fixture('boc_overnight_target_excerpt.csv');

class MemoryPolicyRateStore implements PolicyRateStore {
  rows: NewPolicyRate[] = [];
  inserts = 0;
  failInsert = false;
  listPolicyRates(countryCode: string, rateType: string): Promise<StoredPolicyRate[]> {
    return Promise.resolve(
      this.rows
        .filter((row) => row.country_code === countryCode && row.rate_type === rateType)
        .map((row) => ({ effective_on: row.effective_on, rate_percent: row.rate_percent })),
    );
  }
  insertPolicyRates(rows: NewPolicyRate[]): Promise<void> {
    if (this.failInsert) return Promise.reject(new Error('insert refused'));
    this.inserts += 1;
    this.rows.push(...rows);
    return Promise.resolve();
  }
}

describe('parseEcbPolicyRateCsv', () => {
  it('reads each change date of the real DFR series as is, ascending', () => {
    const { points, skipped } = parseEcbPolicyRateCsv(ECB_CSV);
    expect(skipped).toEqual([]);
    expect(points[0]).toEqual({ effectiveOn: '2024-06-12', ratePercent: 3.75 });
    expect(points.at(-1)).toEqual({ effectiveOn: '2026-09-16', ratePercent: 2.5 });
    expect(points).toHaveLength(10);
    expect(points.map((p) => p.effectiveOn)).toEqual([...points.map((p) => p.effectiveOn)].sort());
  });

  it('also reads the full csvdata layout (quoted titles with commas)', () => {
    const csv = [
      'KEY,FREQ,TIME_PERIOD,OBS_VALUE,TITLE',
      'FM.X,B,2025-06-11,2,"Deposit facility - date of changes, Level"',
    ].join('\n');
    expect(parseEcbPolicyRateCsv(csv).points).toEqual([{ effectiveOn: '2025-06-11', ratePercent: 2 }]);
    expect(splitCsvLine('a,"b,c","d""e"')).toEqual(['a', 'b,c', 'd"e']);
  });

  it('skips unreadable rows and conflicting duplicates instead of filling values in', () => {
    const csv = [
      'KEY,TIME_PERIOD,OBS_VALUE',
      'k,2025-02-30,2.5',
      'k,2025-03-12,',
      'k,2025-03-13,abc',
      'k,2025-03-14,99',
      'k,2025-04-23,2.25',
      'k,2025-06-11,2',
      'k,2025-06-11,2.1',
    ].join('\n');
    const { points, skipped } = parseEcbPolicyRateCsv(csv);
    expect(points).toEqual([{ effectiveOn: '2025-04-23', ratePercent: 2.25 }]);
    expect(skipped.map((s) => s.reason).sort()).toEqual([
      'DATE_INVALID',
      'DUPLICATE_DATE',
      'VALUE_INVALID',
      'VALUE_INVALID',
      'VALUE_INVALID',
    ]);
  });

  it('reports a response without the expected columns', () => {
    expect(parseEcbPolicyRateCsv('<html>error</html>').skipped).toEqual([{ effectiveOn: null, reason: 'NO_HEADER' }]);
  });
});

describe('parseBojPolicyRateCsv', () => {
  it('turns the daily series into change points (the first observation of the window is not a change)', () => {
    const { points, skipped } = parseBojPolicyRateCsv(BOJ_CSV);
    expect(skipped).toEqual([]);
    expect(points).toEqual([
      { effectiveOn: '2024-08-01', ratePercent: 0.5 },
      { effectiveOn: '2025-01-27', ratePercent: 0.75 },
      { effectiveOn: '2025-12-22', ratePercent: 1 },
      { effectiveOn: '2026-06-17', ratePercent: 1.25 },
      { effectiveOn: '2026-09-24', ratePercent: 1.5 },
    ]);
  });

  it('ignores null days without carrying a value over them, and rejects bad rows', () => {
    const head = 'SERIES_CODE,NAME_OF_TIME_SERIES,UNIT,FREQUENCY,CATEGORY,LAST_UPDATE,SURVEY_DATES,VALUES';
    const row = (d: string, v: string) => `S,n,u,DAILY,c,20261214,${d},${v}`;
    const csv = [
      'STATUS,200',
      head,
      row('20250101', '0.5'),
      row('20250102', 'null'),
      row('20250103', '0.5'),
      row('20250104', 'x'),
      row('2025-01-05', '0.5'),
      row('20250106', '0.75'),
      row('20250107', '0.75'),
    ].join('\r\n');
    const { points, skipped } = parseBojPolicyRateCsv(csv);
    expect(points).toEqual([{ effectiveOn: '2025-01-06', ratePercent: 0.75 }]);
    expect(skipped.map((s) => s.reason).sort()).toEqual(['DATE_INVALID', 'VALUE_INVALID']);
  });

  it('reports an error response (no header)', () => {
    expect(parseBojPolicyRateCsv('STATUS,400\nMESSAGE,bad').skipped).toEqual([
      { effectiveOn: null, reason: 'NO_HEADER' },
    ]);
  });
});

describe('parseBoePolicyRateCsv', () => {
  it('turns the daily Bank Rate series into change points (the first observation is not a change)', () => {
    const { points, skipped } = parseBoePolicyRateCsv(BOE_CSV);
    expect(skipped).toEqual([]);
    expect(points).toEqual([
      { effectiveOn: '2024-11-07', ratePercent: 4.75 },
      { effectiveOn: '2025-02-06', ratePercent: 4.5 },
      { effectiveOn: '2025-05-08', ratePercent: 4.25 },
      { effectiveOn: '2025-08-07', ratePercent: 4 },
      { effectiveOn: '2025-12-18', ratePercent: 3.75 },
      { effectiveOn: '2026-11-05', ratePercent: 4 },
    ]);
  });

  it('skips unreadable rows and reports an error response (no header)', () => {
    const { points, skipped } = parseBoePolicyRateCsv(
      'DATE,IUDBEDR\r\n01 Jan 2026,4\r\n31 Feb 2026,5\r\n02 Jan 2026,x\r\n05 Jan 2026,4.25\r\n06 Jan 2026,4.25',
    );
    expect(points).toEqual([{ effectiveOn: '2026-01-05', ratePercent: 4.25 }]);
    expect(skipped.map((s) => s.reason)).toEqual(['DATE_INVALID', 'VALUE_INVALID']);
    expect(parseBoePolicyRateCsv('<html>Access denied</html>').skipped[0]?.reason).toBe('NO_HEADER');
  });
});

describe('parseBocPolicyRateCsv', () => {
  it('reads only the OBSERVATIONS table (the REVISIONS marker "R" is not a value)', () => {
    const { points, skipped } = parseBocPolicyRateCsv(BOC_CSV);
    expect(skipped).toEqual([]);
    expect(points.map((p) => `${p.effectiveOn}:${p.ratePercent}`)).toEqual([
      '2024-06-06:4.75',
      '2024-07-25:4.5',
      '2024-09-05:4.25',
      '2024-10-24:3.75',
      '2024-12-12:3.25',
      '2025-01-30:3',
      '2025-03-13:2.75',
      '2025-09-18:2.5',
      '2025-10-30:2.25',
      '2026-10-29:2.5',
      '2026-12-10:2.75',
    ]);
  });

  it('reports a response without the OBSERVATIONS table', () => {
    expect(parseBocPolicyRateCsv('{"error":"x"}').skipped[0]?.reason).toBe('NO_HEADER');
  });
});

describe('one-day glitches are not change points', () => {
  const boe = (rows: string[]) => ['DATE,IUDBEDR', ...rows].join('\r\n');

  it('BoE X,Y,X yields nothing; a persisting change is recorded on its first day', () => {
    const glitch = parseBoePolicyRateCsv(boe(['01 Jan 2026,4', '02 Jan 2026,9', '05 Jan 2026,4', '06 Jan 2026,4']));
    expect(glitch.points).toEqual([]);
    const real = parseBoePolicyRateCsv(
      boe(['01 Jan 2026,4', '02 Jan 2026,3.75', '05 Jan 2026,3.75', '06 Jan 2026,3.75']),
    );
    expect(real.points).toEqual([{ effectiveOn: '2026-01-02', ratePercent: 3.75 }]);
  });

  it('a change seen only on the last observation waits for the next run (first day kept)', () => {
    expect(parseBoePolicyRateCsv(boe(['01 Jan 2026,4', '02 Jan 2026,3.75'])).points).toEqual([]);
    expect(parseBoePolicyRateCsv(boe(['01 Jan 2026,4', '02 Jan 2026,3.75', '05 Jan 2026,3.75'])).points).toEqual([
      { effectiveOn: '2026-01-02', ratePercent: 3.75 },
    ]);
  });

  it('BoC: a glitch is dropped, REVISIONS without a blank line and trailing blank rows are tolerated', () => {
    const csv = [
      '"TERMS AND CONDITIONS","https://www.bankofcanada.ca/terms/"',
      '"OBSERVATIONS"',
      '"date","V39079"',
      '"2026-01-01","2.25"',
      '"2026-01-02","9"',
      '"2026-01-03","2.25"',
      '"2026-01-04","2.5"',
      '"2026-01-05","2.5"',
      '"REVISIONS"',
      '"date","V39079"',
      '"2026-01-01","R"',
      '',
      '',
    ].join('\n');
    const { points, skipped } = parseBocPolicyRateCsv(csv);
    expect(points).toEqual([{ effectiveOn: '2026-01-04', ratePercent: 2.5 }]);
    expect(skipped).toEqual([]);
    const trailing = parseBocPolicyRateCsv(
      [
        '"OBSERVATIONS"',
        '"date","V39079"',
        '"2026-01-01","2.25"',
        '"2026-01-02","2.5"',
        '"2026-01-03","2.5"',
        '',
        '',
        '',
      ].join('\n'),
    );
    expect(trailing.points).toEqual([{ effectiveOn: '2026-01-02', ratePercent: 2.5 }]);
  });

  it('BoJ: the same rule applies', () => {
    const head = 'SERIES_CODE,NAME_OF_TIME_SERIES,UNIT,FREQUENCY,CATEGORY,LAST_UPDATE,SURVEY_DATES,VALUES';
    const row = (d: string, v: string) => `S,n,u,DAILY,c,20261214,${d},${v}`;
    const csv = [
      head,
      row('20250101', '0.5'),
      row('20250102', '0.75'),
      row('20250103', '0.5'),
      row('20250104', '0.5'),
    ].join('\n');
    expect(parseBojPolicyRateCsv(csv).points).toEqual([]);
  });
});

describe('series specs', () => {
  it('use official series only, with a distinct identifier each', () => {
    expect(POLICY_RATE_SERIES.map((s) => `${s.countryCode}/${s.rateType}`)).toEqual([
      'JP/BASIC_LOAN_RATE',
      'EU/DFR',
      'EU/MRO',
      'EU/MLF',
      'GB/BANK_RATE',
      'CA/OVERNIGHT_RATE_TARGET',
    ]);
    expect(new Set(POLICY_RATE_SERIES.map((s) => s.sourceSeries)).size).toBe(6);
    expect(boeBankRateSpec().fetchUrl(2000)).toContain('SeriesCodes=IUDBEDR&CSVF=TN');
    expect(bocOvernightTargetSpec().fetchUrl(2000)).toBe(
      'https://www.bankofcanada.ca/valet/observations/V39079/csv?start_date=2000-01-01',
    );
    expect(ecbSeriesSpec('DFR').fetchUrl(2000)).toContain('/FM/B.U2.EUR.4F.KR.DFR.LEV?format=csvdata');
    expect(bojBasicLoanRateSpec().fetchUrl(2000)).toContain('db=IR01&code=MADR1Z@D&startDate=200001');
    for (const spec of POLICY_RATE_SERIES) expect(spec.sourceUrl).toMatch(/^https:\/\//);
  });

  it('fetchPolicyRateSeries requests the URL and parses the body', async () => {
    const urls: string[] = [];
    const result = await fetchPolicyRateSeries(ecbSeriesSpec('DFR'), {
      fetch: (input) => {
        urls.push(typeof input === 'string' ? input : input instanceof URL ? input.href : input.url);
        return Promise.resolve(new Response(ECB_CSV, { status: 200 }));
      },
      sleep: () => Promise.resolve(),
    });
    expect(urls).toHaveLength(1);
    expect(urls[0]).toContain('startPeriod=2008-10-15');
    expect(result.points).toHaveLength(10);
  });
});

describe('ingestPolicyRates', () => {
  const now = new Date('2026-12-14T03:00:00.000Z');
  const fetchFixture = (spec: { countryCode: string }) =>
    Promise.resolve(spec.countryCode === 'JP' ? parseBojPolicyRateCsv(BOJ_CSV) : parseEcbPolicyRateCsv(ECB_CSV));

  it('writes change points with provenance, and a second run writes nothing (idempotent)', async () => {
    const store = new MemoryPolicyRateStore();
    const counters = new JobCounters();
    const deps = {
      store,
      series: [bojBasicLoanRateSpec(), ecbSeriesSpec('DFR')],
      fetchSeries: fetchFixture,
      now: () => now,
    };
    await ingestPolicyRates(deps, counters);
    expect(counters.success).toBe(15);
    expect(counters.errors).toBe(0);
    const boj = store.rows.find((r) => r.country_code === 'JP' && r.effective_on === '2026-09-24')!;
    expect(boj).toMatchObject({
      rate_type: 'BASIC_LOAN_RATE',
      rate_percent: 1.5,
      source_series: 'IR01:MADR1Z@D',
      fetched_at: now.toISOString(),
    });
    expect(boj.source).toContain('日本銀行');
    const ecb = store.rows.find((r) => r.country_code === 'EU' && r.effective_on === '2025-06-11')!;
    expect(ecb).toMatchObject({ rate_type: 'DFR', rate_percent: 2, source_series: 'FM.B.U2.EUR.4F.KR.DFR.LEV' });
    expect(Object.keys(ecb)).not.toContain('is_estimate');

    const again = new JobCounters();
    await ingestPolicyRates(deps, again);
    expect(again.success).toBe(0);
    expect(store.rows).toHaveLength(15);
    expect(store.inserts).toBe(2);
  });

  it('stores BoE and BoC change points with their own provenance', async () => {
    const store = new MemoryPolicyRateStore();
    const counters = new JobCounters();
    await ingestPolicyRates(
      {
        store,
        series: [boeBankRateSpec(), bocOvernightTargetSpec()],
        fetchSeries: (spec) =>
          Promise.resolve(spec.countryCode === 'GB' ? parseBoePolicyRateCsv(BOE_CSV) : parseBocPolicyRateCsv(BOC_CSV)),
        now: () => now,
      },
      counters,
    );
    expect(counters.errors).toBe(0);
    expect(counters.success).toBe(17);
    expect(store.rows.find((r) => r.country_code === 'GB' && r.effective_on === '2026-11-05')).toMatchObject({
      rate_type: 'BANK_RATE',
      rate_percent: 4,
      source_series: 'BOE-IADB:IUDBEDR',
    });
    expect(store.rows.find((r) => r.country_code === 'GB')!.source).toContain('Bank of England');
    expect(store.rows.find((r) => r.country_code === 'CA' && r.effective_on === '2026-12-10')).toMatchObject({
      rate_type: 'OVERNIGHT_RATE_TARGET',
      rate_percent: 2.75,
      source_series: 'VALET:V39079',
    });
  });

  it('never changes a recorded value: a differing source value is only logged as a conflict', async () => {
    const store = new MemoryPolicyRateStore();
    const spec = ecbSeriesSpec('DFR');
    store.rows.push({
      country_code: 'EU',
      rate_type: 'DFR',
      effective_on: '2025-06-11',
      rate_percent: 2.1,
      source: 's',
      source_url: 'https://x',
      source_series: 'x',
      fetched_at: now.toISOString(),
    });
    const counters = new JobCounters();
    await ingestPolicyRates({ store, series: [spec], fetchSeries: fetchFixture, now: () => now }, counters);
    expect(store.rows.find((r) => r.effective_on === '2025-06-11')!.rate_percent).toBe(2.1);
    expect(counters.details.conflicts).toEqual([
      { series: 'EU/DFR', effective_on: '2025-06-11', db_value: 2.1, source_value: 2 },
    ]);
  });

  it('records a failed or empty series as an error, writes nothing for it, and continues with the others', async () => {
    const store = new MemoryPolicyRateStore();
    const counters = new JobCounters();
    await ingestPolicyRates(
      {
        store,
        series: [bojBasicLoanRateSpec(), ecbSeriesSpec('DFR'), ecbSeriesSpec('MRO')],
        fetchSeries: (spec) =>
          spec.rateType === 'BASIC_LOAN_RATE'
            ? Promise.reject(new Error('503'))
            : spec.rateType === 'MRO'
              ? Promise.resolve({ points: [], skipped: [] })
              : fetchFixture(spec),
        now: () => now,
      },
      counters,
    );
    expect(counters.errors).toBe(2);
    expect(counters.success).toBe(10);
    expect(store.rows.every((r) => r.rate_type === 'DFR')).toBe(true);
  });

  it('counts an insert failure as an error, and dry-run writes nothing', async () => {
    const failing = new MemoryPolicyRateStore();
    failing.failInsert = true;
    const c1 = new JobCounters();
    await ingestPolicyRates({ store: failing, series: [ecbSeriesSpec('DFR')], fetchSeries: fetchFixture }, c1);
    expect(c1.errors).toBe(1);
    expect(c1.success).toBe(0);

    const dry = new MemoryPolicyRateStore();
    const c2 = new JobCounters();
    await ingestPolicyRates(
      { store: dry, series: [ecbSeriesSpec('DFR')], fetchSeries: fetchFixture, dryRun: true },
      c2,
    );
    expect(dry.rows).toHaveLength(0);
    expect(c2.details.dry_run_would_insert).toBeDefined();
  });
});

describe('sources declared known-unavailable (RBA)', () => {
  const now = new Date('2026-12-22T00:00:00Z');
  const fetchFixture = (spec: { rateType: string }) => {
    const text = spec.rateType === 'DFR' ? ECB_CSV : BOJ_CSV;
    return Promise.resolve(spec.rateType === 'DFR' ? parseEcbPolicyRateCsv(text) : parseBojPolicyRateCsv(text));
  };
  const attemptable = [bojBasicLoanRateSpec(), ecbSeriesSpec('DFR')];

  it('declares RBA as NOT_INGESTED_SOURCE_BLOCKED and keeps it out of the fetched series', () => {
    expect(KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES).toEqual([
      expect.objectContaining({
        countryCode: 'AU',
        rateType: 'CASH_RATE_TARGET',
        reasonCode: 'NOT_INGESTED_SOURCE_BLOCKED',
      }),
    ]);
    expect(POLICY_RATE_SERIES.some((s) => (s.countryCode as string) === 'AU')).toBe(false);
  });

  it('records an explicit skip with the reason code, not an error; the job is SUCCESS when all attemptable series succeed', async () => {
    const store = new MemoryPolicyRateStore();
    const counters = new JobCounters();
    let fetched = 0;
    await ingestPolicyRates(
      {
        store,
        series: attemptable,
        unavailable: KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
        fetchSeries: (spec) => {
          fetched += 1;
          return fetchFixture(spec);
        },
        now: () => now,
      },
      counters,
    );
    expect(fetched).toBe(2); // the blocked source is never requested
    expect(counters.errors).toBe(0);
    expect(counters.skipReasons['AU/CASH_RATE_TARGET:NOT_INGESTED_SOURCE_BLOCKED']).toBe(1);
    expect(counters.details.known_unavailable).toEqual([
      expect.objectContaining({ series: 'AU/CASH_RATE_TARGET', reason_code: 'NOT_INGESTED_SOURCE_BLOCKED' }),
    ]);
    expect(resolveJobStatus(counters, false)).toBe('SUCCESS');

    // a second run (everything already recorded) is still SUCCESS
    const again = new JobCounters();
    await ingestPolicyRates(
      { store, series: attemptable, unavailable: KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES, fetchSeries: fetchFixture },
      again,
    );
    expect(resolveJobStatus(again, false)).toBe('SUCCESS');
  });

  it('a real failure of an attemptable series still yields PARTIAL / FAILURE', async () => {
    const partial = new JobCounters();
    await ingestPolicyRates(
      {
        store: new MemoryPolicyRateStore(),
        series: attemptable,
        unavailable: KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
        fetchSeries: (spec) => (spec.rateType === 'DFR' ? Promise.reject(new Error('503')) : fetchFixture(spec)),
      },
      partial,
    );
    expect(resolveJobStatus(partial, false)).toBe('PARTIAL');

    const failure = new JobCounters();
    await ingestPolicyRates(
      {
        store: new MemoryPolicyRateStore(),
        series: attemptable,
        unavailable: KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
        fetchSeries: () => Promise.reject(new Error('503')),
      },
      failure,
    );
    expect(resolveJobStatus(failure, false)).toBe('FAILURE');
  });

  it('data quality: the SUCCESS log of an all-ok run no longer trips JOB_FRESHNESS (a failing run would)', () => {
    const log = (status: JobLogEntry['status']): JobLogEntry => ({
      job: 'ingest:policy-rates',
      status,
      started_at: '2026-12-21T23:00:00Z',
      completed_at: '2026-12-21T23:01:00Z',
    });
    const snap = (logs: JobLogEntry[]) => ({ now, jobLogs: logs }) as never;
    expect(checkJobFreshness(snap([log('SUCCESS')])).items.filter((i) => i.startsWith('ingest:policy-rates'))).toEqual(
      [],
    );
    expect(checkJobFreshness(snap([log('PARTIAL')])).items.some((i) => i.startsWith('ingest:policy-rates'))).toBe(true);
  });
});

describe('ECB windowed requests (recent startPeriod, longer timeout)', () => {
  const now = new Date('2026-12-22T00:00:00Z');
  const row = (effective_on: string, rate_percent: number): NewPolicyRate => ({
    country_code: 'EU',
    rate_type: 'DFR',
    effective_on,
    rate_percent,
    source: 's',
    source_url: 'u',
    source_series: 'x',
    fetched_at: 'f',
  });
  const csv = (...pairs: [string, number][]) =>
    ['KEY,FREQ,TIME_PERIOD,OBS_VALUE', ...pairs.map(([d, v]) => `FM.B.U2.EUR.4F.KR.DFR.LEV,B,${d},${v}`)].join('\n');

  it('policyRateWindowStart: latest recorded date minus 60 days; none -> full history', () => {
    expect(policyRateWindowStart('2026-09-16')).toBe('2026-07-18');
    expect(policyRateWindowStart(null)).toBeUndefined();
    expect(policyRateWindowStart('garbage')).toBeUndefined();
  });

  it('fetchPolicyRateSeries: windowed URL when sinceDate is given, 2008-10-15 otherwise; other sources ignore it', async () => {
    const urls: string[] = [];
    const signals: unknown[] = [];
    const deps = {
      fetch: (input: string | URL | Request, init?: RequestInit) => {
        urls.push(typeof input === 'string' ? input : input instanceof URL ? input.href : input.url);
        signals.push(init?.signal);
        return Promise.resolve(new Response(ECB_CSV, { status: 200 }));
      },
      sleep: () => Promise.resolve(),
    };
    await fetchPolicyRateSeries(ecbSeriesSpec('DFR'), deps, '2026-07-18');
    await fetchPolicyRateSeries(ecbSeriesSpec('DFR'), deps);
    expect(urls[0]).toContain('startPeriod=2026-07-18');
    expect(urls[1]).toContain('startPeriod=2008-10-15');
    expect(signals.every((x) => x instanceof AbortSignal)).toBe(true);
    expect(ECB_POLICY_RATE_TIMEOUT_MS).toBe(60_000);
    await fetchPolicyRateSeries(
      boeBankRateSpec(),
      {
        ...deps,
        fetch: (input: string | URL | Request) => {
          urls.push(typeof input === 'string' ? input : input instanceof URL ? input.href : input.url);
          return Promise.resolve(new Response(BOE_CSV, { status: 200 }));
        },
      },
      '2026-07-18',
    );
    expect(urls[2]).not.toContain('2026-07-18');
  });

  it('a 404 for a window with no change is an empty result, but a 404 for the full history still throws', async () => {
    const deps = {
      fetch: () => Promise.resolve(new Response('No results', { status: 404 })),
      sleep: () => Promise.resolve(),
    };
    await expect(fetchPolicyRateSeries(ecbSeriesSpec('DFR'), deps, '2026-07-18')).resolves.toEqual({
      points: [],
      skipped: [],
    });
    await expect(fetchPolicyRateSeries(ecbSeriesSpec('DFR'), deps)).rejects.toThrow();
  });

  it('requests from the latest recorded date minus 60 days; the first row of the window is a real change (unchanged -> nothing, changed -> recorded)', async () => {
    const store = new MemoryPolicyRateStore();
    store.rows.push(row('2026-06-11', 2.0), row('2026-09-16', 2.5));
    const seen: (string | undefined)[] = [];
    const c1 = new JobCounters();
    await ingestPolicyRates(
      {
        store,
        series: [ecbSeriesSpec('DFR')],
        fetchSeries: (_s, since) => {
          seen.push(since);
          return Promise.resolve(parseEcbPolicyRateCsv(csv(['2026-09-16', 2.5])));
        },
        now: () => now,
      },
      c1,
    );
    expect(seen).toEqual(['2026-07-18']);
    expect(store.rows).toHaveLength(2);
    expect(c1.errors).toBe(0);

    const c2 = new JobCounters();
    await ingestPolicyRates(
      {
        store,
        series: [ecbSeriesSpec('DFR')],
        fetchSeries: () => Promise.resolve(parseEcbPolicyRateCsv(csv(['2026-09-16', 2.5], ['2026-12-23', 2.75]))),
        now: () => now,
      },
      c2,
    );
    expect(store.rows.map((r) => r.effective_on)).toEqual(['2026-06-11', '2026-09-16', '2026-12-23']);
    expect(c2.errors).toBe(0);
  });

  it('a window with no change is normal (no error) when rows are recorded; with no rows it asks for the full history and empty is an error', async () => {
    const store = new MemoryPolicyRateStore();
    store.rows.push(row('2026-09-16', 2.5));
    const c1 = new JobCounters();
    await ingestPolicyRates(
      { store, series: [ecbSeriesSpec('DFR')], fetchSeries: () => Promise.resolve({ points: [], skipped: [] }) },
      c1,
    );
    expect(c1.errors).toBe(0);
    expect(resolveJobStatus(c1, false)).toBe('SUCCESS');

    const empty = new MemoryPolicyRateStore();
    const seen: (string | undefined)[] = [];
    const c2 = new JobCounters();
    await ingestPolicyRates(
      {
        store: empty,
        series: [ecbSeriesSpec('DFR')],
        fetchSeries: (_s, since) => {
          seen.push(since);
          return Promise.resolve({ points: [], skipped: [] });
        },
      },
      c2,
    );
    expect(seen).toEqual([undefined]);
    expect(c2.errors).toBe(1);
  });

  it('a malformed window response (no header) is still an error', async () => {
    const store = new MemoryPolicyRateStore();
    store.rows.push(row('2026-09-16', 2.5));
    const c = new JobCounters();
    await ingestPolicyRates(
      { store, series: [ecbSeriesSpec('DFR')], fetchSeries: () => Promise.resolve(parseEcbPolicyRateCsv('<html>')) },
      c,
    );
    expect(c.errors).toBe(1);
  });
});

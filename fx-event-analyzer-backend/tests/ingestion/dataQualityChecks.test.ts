import { describe, expect, it } from 'vitest';
import {
  checkCountDrops,
  checkDuplicateEvents,
  checkEventHours,
  checkJobFailures,
  checkJobFreshness,
  checkPolicyRateJumps,
  checkPolicyRatesFresh,
  checkScheduleCoverage,
  checkWeekendEvents,
  expectedHorizon,
  JOB_EXPECTATIONS,
  runAllChecks,
  runDataQualityCheck,
  summarizeChecks,
  type DataQualityReader,
  type DataQualitySnapshot,
  type IndicatorInfo,
  type JobLogEntry,
} from '../../src/ingestion/dataQuality.js';
import { JobCounters } from '../../src/ingestion/runner.js';

const NOW = new Date('2026-12-22T00:00:00Z'); // a Tuesday
const hoursAgo = (h: number) => new Date(NOW.getTime() - h * 3_600_000).toISOString();
const daysAhead = (d: number) => new Date(NOW.getTime() + d * 86_400_000).toISOString();

const IND = {
  claims: { code: 'US_INITIAL_CLAIMS', country_code: 'US', frequency: 'MONTHLY', is_active: true },
  cpi: { code: 'US_CPI', country_code: 'US', frequency: 'MONTHLY', is_active: true },
  gdp: { code: 'US_GDP', country_code: 'US', frequency: 'QUARTERLY', is_active: true },
  boe: { code: 'GB_BOE_RATE', country_code: 'GB', frequency: 'IRREGULAR', is_active: true },
  odd: { code: 'XX_ODD', country_code: 'US', frequency: 'IRREGULAR', is_active: true },
  oddQuarterly: { code: 'XX_Q', country_code: 'US', frequency: 'QUARTERLY', is_active: true },
} satisfies Record<string, IndicatorInfo>;

function okLogs(): JobLogEntry[] {
  return JOB_EXPECTATIONS.filter((j) => !j.optional).map((j) => ({
    job: j.job,
    status: 'SUCCESS' as const,
    started_at: hoursAgo(3),
    completed_at: hoursAgo(3),
  }));
}

function snapshot(over: Partial<DataQualitySnapshot> = {}): DataQualitySnapshot {
  return {
    now: NOW,
    indicators: [IND.claims, IND.cpi, IND.gdp, IND.boe, IND.odd],
    upcomingEvents: [
      { indicator_code: 'US_INITIAL_CLAIMS', release_datetime: daysAhead(3) },
      { indicator_code: 'US_CPI', release_datetime: '2027-01-13T13:30:00Z' }, // Wed 08:30 ET
      { indicator_code: 'US_GDP', release_datetime: '2027-01-28T13:30:00Z' },
      { indicator_code: 'GB_BOE_RATE', release_datetime: '2027-02-04T12:00:00Z' },
    ],
    policyRates: [
      { country_code: 'JP', rate_type: 'BASIC_LOAN_RATE', effective_on: '2025-01-24', rate_percent: 0.5 },
      { country_code: 'JP', rate_type: 'BASIC_LOAN_RATE', effective_on: '2026-12-19', rate_percent: 0.75 },
    ],
    jobLogs: okLogs(),
    totals: { events: 100, policy_rates: 50 },
    previousTotals: { events: 100, policy_rates: 50 },
    tableValidities: [],
    ...over,
  };
}

describe('expectedHorizon', () => {
  it('uses the per-indicator table, then frequency; skips IRREGULAR', () => {
    expect(expectedHorizon(IND.claims)?.days).toBe(14);
    expect(expectedHorizon(IND.cpi)?.days).toBe(45);
    expect(expectedHorizon(IND.gdp)?.days).toBe(120);
    expect(expectedHorizon(IND.boe)?.days).toBe(120);
    expect(expectedHorizon(IND.oddQuarterly)).toEqual({ days: 120, explicit: false });
    expect(expectedHorizon(IND.odd)).toBeNull();
  });
});

describe('checkScheduleCoverage', () => {
  it('is OK when every checked indicator has an event inside its horizon (IRREGULAR skipped)', () => {
    const r = checkScheduleCoverage(snapshot());
    expect(r.severity).toBe('OK');
    expect(r.counts).toEqual({ checked: 4, missing: 0 });
  });
  it('is ERROR when a listed indicator has no event within its horizon', () => {
    // claims only has an event 20 days out (horizon 14); CPI has none
    const r = checkScheduleCoverage(
      snapshot({
        upcomingEvents: [{ indicator_code: 'US_INITIAL_CLAIMS', release_datetime: daysAhead(20) }],
      }),
    );
    expect(r.severity).toBe('ERROR');
    expect(r.items).toContain('US_INITIAL_CLAIMS (14d)');
    expect(r.items).toContain('US_CPI (45d)');
    // /status shows only the message, so it names the missing indicators (codes only, no horizon suffix)
    expect(r.message).toBe(
      '4 indicator(s) have no SCHEDULED event in the expected horizon: US_INITIAL_CLAIMS, US_CPI, US_GDP, GB_BOE_RATE',
    );
  });
  it('lists at most 10 codes in the message and says how many more', () => {
    const many = Array.from({ length: 12 }, (_, i) => ({
      code: `XX_C${String(i).padStart(2, '0')}`,
      country_code: 'US',
      frequency: 'MONTHLY',
      is_active: true,
    })) satisfies IndicatorInfo[];
    const r = checkScheduleCoverage(snapshot({ indicators: many, upcomingEvents: [] }));
    expect(r.severity).toBe('ERROR');
    expect(r.message).toContain('12 indicator(s)');
    expect(r.message).toContain('XX_C09');
    expect(r.message).not.toContain('XX_C10');
    expect(r.message).toMatch(/\(\+2 more\)$/);
  });
  it('ignores past events and inactive indicators; WARN for frequency-derived misses', () => {
    const r = checkScheduleCoverage(
      snapshot({
        indicators: [IND.oddQuarterly, { ...IND.cpi, is_active: false }],
        upcomingEvents: [{ indicator_code: 'US_CPI', release_datetime: daysAhead(-1) }],
      }),
    );
    expect(r.severity).toBe('WARN');
    expect(r.items).toEqual(['XX_Q (120d)']);
    expect(r.message).toBe('1 indicator(s) have no SCHEDULED event in the expected horizon: XX_Q');
  });
});

describe('event shape checks', () => {
  it('duplicates: OK path and ERROR path', () => {
    expect(checkDuplicateEvents(snapshot()).severity).toBe('OK');
    const dup = [
      { indicator_code: 'US_CPI', release_datetime: '2027-01-13T13:30:00Z' },
      { indicator_code: 'US_CPI', release_datetime: '2027-01-13T13:30:00.000Z' },
      { indicator_code: 'US_GDP', release_datetime: '2027-01-13T13:30:00Z' },
    ];
    const r = checkDuplicateEvents(snapshot({ upcomingEvents: dup }));
    expect(r.severity).toBe('ERROR');
    expect(r.items).toEqual(['US_CPI']);
  });
  it('weekend in the local zone: OK path and ERROR path', () => {
    expect(checkWeekendEvents(snapshot()).severity).toBe('OK');
    const r = checkWeekendEvents(
      snapshot({ upcomingEvents: [{ indicator_code: 'US_CPI', release_datetime: '2027-01-16T13:30:00Z' }] }), // Saturday
    );
    expect(r.severity).toBe('ERROR');
    expect(r.counts.events).toBe(1);
  });
  it('weekend uses the local date: Sunday 23:00 UTC is Monday in Tokyo', () => {
    const jp = { code: 'JP_CPI', country_code: 'JP', frequency: 'MONTHLY', is_active: true };
    const r = checkWeekendEvents(
      snapshot({
        indicators: [jp],
        upcomingEvents: [{ indicator_code: 'JP_CPI', release_datetime: '2027-01-10T23:30:00Z' }], // Mon 08:30 JST
      }),
    );
    expect(r.severity).toBe('OK');
  });
  it('hours before 05:00 local: OK path and ERROR path', () => {
    expect(checkEventHours(snapshot()).severity).toBe('OK');
    const r = checkEventHours(
      snapshot({ upcomingEvents: [{ indicator_code: 'US_CPI', release_datetime: '2027-01-13T08:00:00Z' }] }), // 03:00 ET
    );
    expect(r.severity).toBe('ERROR');
  });
  it('skips events of an unknown country', () => {
    const r = checkWeekendEvents(
      snapshot({
        indicators: [{ code: 'ZZ_X', country_code: 'ZZ', frequency: 'MONTHLY', is_active: true }],
        upcomingEvents: [{ indicator_code: 'ZZ_X', release_datetime: '2027-01-16T13:30:00Z' }],
      }),
    );
    expect(r.severity).toBe('OK');
  });
});

describe('job checks', () => {
  it('freshness: OK when all succeeded recently (optional speeches without logs is skipped)', () => {
    const r = checkJobFreshness(snapshot());
    expect(r.severity).toBe('OK');
    expect(r.counts.checked).toBe(9);
  });
  it('freshness: WARN beyond cadence, ERROR beyond 3x or when there is no success', () => {
    const logs = okLogs().map((l) => (l.job === 'ingest:fomc-schedule' ? { ...l, completed_at: hoursAgo(20) } : l));
    expect(checkJobFreshness(snapshot({ jobLogs: logs })).severity).toBe('WARN');
    const old = okLogs().map((l) => (l.job === 'ingest:fomc-schedule' ? { ...l, completed_at: hoursAgo(50) } : l));
    expect(checkJobFreshness(snapshot({ jobLogs: old })).severity).toBe('ERROR');
    const none = okLogs().filter((l) => l.job !== 'ingest:fomc-schedule');
    const r = checkJobFreshness(snapshot({ jobLogs: none }));
    expect(r.severity).toBe('ERROR');
    expect(r.items[0]).toContain('ingest:fomc-schedule');
  });
  it('freshness: the speeches job is checked (8h) once it has any log', () => {
    const logs = [
      ...okLogs(),
      { job: 'ingest:speeches', status: 'SUCCESS' as const, started_at: hoursAgo(10), completed_at: hoursAgo(10) },
    ];
    expect(checkJobFreshness(snapshot({ jobLogs: logs })).severity).toBe('WARN');
  });
  it('failures: ERROR on 3 consecutive FAILUREs only', () => {
    expect(checkJobFailures(snapshot()).severity).toBe('OK');
    const fail = (h: number, status: JobLogEntry['status']): JobLogEntry => ({
      job: 'ingest:policy-rates',
      status,
      started_at: hoursAgo(h),
      completed_at: hoursAgo(h),
    });
    const three = snapshot({ jobLogs: [fail(1, 'FAILURE'), fail(7, 'FAILURE'), fail(13, 'FAILURE')] });
    const r = checkJobFailures(three);
    expect(r.severity).toBe('ERROR');
    expect(r.items).toEqual(['ingest:policy-rates']);
    const mixed = snapshot({ jobLogs: [fail(1, 'FAILURE'), fail(7, 'SUCCESS'), fail(13, 'FAILURE')] });
    expect(checkJobFailures(mixed).severity).toBe('OK');
    const two = snapshot({ jobLogs: [fail(1, 'FAILURE'), fail(7, 'FAILURE')] });
    expect(checkJobFailures(two).severity).toBe('OK');
  });
});

describe('policy rate checks', () => {
  const stale = [{ country_code: 'JP', rate_type: 'BASIC_LOAN_RATE', effective_on: '2026-01-01', rate_percent: 0.5 }];
  it('fresh: OK with recent rows', () => {
    expect(checkPolicyRatesFresh(snapshot()).severity).toBe('OK');
  });
  it('fresh: an old latest row is fine while the loader succeeded within 24h', () => {
    expect(checkPolicyRatesFresh(snapshot({ policyRates: stale })).severity).toBe('OK');
  });
  it('fresh: WARN when old and the loader has not succeeded in 24h', () => {
    const logs = okLogs().map((l) => (l.job === 'ingest:policy-rates' ? { ...l, completed_at: hoursAgo(30) } : l));
    const r = checkPolicyRatesFresh(snapshot({ policyRates: stale, jobLogs: logs }));
    expect(r.severity).toBe('WARN');
    expect(r.items).toEqual(['JP/BASIC_LOAN_RATE']);
  });
  it('fresh: ERROR when the table is empty', () => {
    expect(checkPolicyRatesFresh(snapshot({ policyRates: [] })).severity).toBe('ERROR');
  });
  it('jump: OK for normal steps, WARN for a recent step above 2.0 pts, ignores old history', () => {
    expect(checkPolicyRateJumps(snapshot()).severity).toBe('OK');
    const recent = [
      { country_code: 'GB', rate_type: 'BANK_RATE', effective_on: '2026-10-01', rate_percent: 3.0 },
      { country_code: 'GB', rate_type: 'BANK_RATE', effective_on: '2026-12-01', rate_percent: 5.5 },
    ];
    const r = checkPolicyRateJumps(snapshot({ policyRates: recent }));
    expect(r.severity).toBe('WARN');
    expect(r.items).toEqual(['GB/BANK_RATE 2026-12-01']);
    const old = [
      { country_code: 'GB', rate_type: 'BANK_RATE', effective_on: '2000-01-01', rate_percent: 3.0 },
      { country_code: 'GB', rate_type: 'BANK_RATE', effective_on: '2001-01-01', rate_percent: 6.0 },
    ];
    expect(checkPolicyRateJumps(snapshot({ policyRates: old })).severity).toBe('OK');
    const exactly = [
      { country_code: 'GB', rate_type: 'BANK_RATE', effective_on: '2026-10-01', rate_percent: 3.0 },
      { country_code: 'GB', rate_type: 'BANK_RATE', effective_on: '2026-12-01', rate_percent: 5.0 },
    ];
    expect(checkPolicyRateJumps(snapshot({ policyRates: exactly })).severity).toBe('OK');
  });
});

describe('checkCountDrops', () => {
  it('OK when stable, growing, first run, or a drop of exactly 20%', () => {
    expect(checkCountDrops(snapshot()).map((c) => c.severity)).toEqual(['OK', 'OK']);
    expect(
      checkCountDrops(snapshot({ totals: { events: 500, policy_rates: 60 } })).every((c) => c.severity === 'OK'),
    ).toBe(true);
    expect(checkCountDrops(snapshot({ previousTotals: null })).every((c) => c.severity === 'OK')).toBe(true);
    expect(
      checkCountDrops(snapshot({ totals: { events: 80, policy_rates: 40 } })).every((c) => c.severity === 'OK'),
    ).toBe(true);
  });
  it('ERROR on a drop above 20%', () => {
    const [events, rates] = checkCountDrops(snapshot({ totals: { events: 79, policy_rates: 10 } }));
    expect(events!.severity).toBe('ERROR');
    expect(events!.code).toBe('COUNT_DROP_EVENTS');
    expect(rates!.severity).toBe('ERROR');
    expect(rates!.counts).toEqual({ current: 10, previous: 50 });
  });
});

describe('runAllChecks / runDataQualityCheck', () => {
  it('a healthy snapshot is all OK, and messages hold no ids', () => {
    const checks = runAllChecks(snapshot());
    expect(summarizeChecks(checks)).toEqual({ OK: 12, WARN: 0, ERROR: 0 });
    expect(JSON.stringify(checks)).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-/);
  });

  function reader(over: Partial<DataQualityReader> = {}, s = snapshot()): DataQualityReader {
    return {
      listIndicators: () => Promise.resolve([...s.indicators]),
      listScheduledEvents: () => Promise.resolve([...s.upcomingEvents]),
      countEvents: () => Promise.resolve(s.totals.events),
      listPolicyRates: () => Promise.resolve([...s.policyRates]),
      listJobLogs: () => Promise.resolve([...s.jobLogs]),
      previousRunDetails: () => Promise.resolve({ totals: { events: 100, policy_rates: s.policyRates.length } }),
      ...over,
    };
  }

  it('records counters, checks, summary and totals (policy_rates total = row count)', async () => {
    const counters = new JobCounters();
    await runDataQualityCheck(reader(), counters, () => NOW);
    expect(counters.errors).toBe(0);
    expect(counters.fetched).toBe(12);
    expect(counters.success).toBe(12);
    // The real table registry has tables expiring within 30 days of NOW (TABLE_VALIDITY WARN).
    expect(counters.details.summary).toEqual({ OK: 11, WARN: 1, ERROR: 0 });
    expect(counters.details.totals).toEqual({ events: 100, policy_rates: 2 });
    expect(counters.details.checked_at).toBe(NOW.toISOString());
  });
  it('an ERROR check becomes a job error; WARN does not', async () => {
    const counters = new JobCounters();
    await runDataQualityCheck(reader({ countEvents: () => Promise.resolve(10) }), counters, () => NOW);
    expect(counters.errors).toBe(1);
    expect(counters.errorMessages[0]).toContain('COUNT_DROP_EVENTS');
  });
  it('an unreadable previous run is treated as a first run', async () => {
    const counters = new JobCounters();
    await runDataQualityCheck(
      reader({ previousRunDetails: () => Promise.reject(new Error('x')), countEvents: () => Promise.resolve(1) }),
      counters,
      () => NOW,
    );
    expect(counters.errors).toBe(0);
  });
  it('a read failure rejects (runIngestionJob records it as a failed run)', async () => {
    await expect(
      runDataQualityCheck(
        reader({ listIndicators: () => Promise.reject(new Error('db')) }),
        new JobCounters(),
        () => NOW,
      ),
    ).rejects.toThrow('db');
  });
});

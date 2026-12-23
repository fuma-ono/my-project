import { describe, expect, it } from 'vitest';
import {
  buildDataAsOf,
  buildMacroRow,
  freshnessJobsFor,
  buildNextMeeting,
  buildPolicyHistory,
  compareDirection,
  type MacroInput,
  MARKET_REGIONS,
  type PolicyInputRow,
  resolveMarketPair,
  STALE_AFTER_HOURS,
} from '../../src/domain/marketAnalysis.js';

const NOW = new Date('2026-12-14T00:00:00.000Z');
const FETCHED = '2026-12-13T00:00:00.000Z';
const EMPTY = { code: 'NOT_INGESTED' as const, message: 'x' };

const point = (effectiveOn: string, percent: number): PolicyInputRow => ({
  effectiveOn,
  value: { kind: 'POINT', percent },
  sourceName: 'src',
  sourceUrl: 'https://example.invalid/s',
  fetchedAt: FETCHED,
});
const range = (effectiveOn: string, lower: number, upper: number): PolicyInputRow => ({
  effectiveOn,
  value: { kind: 'RANGE', lower_percent: lower, upper_percent: upper },
  sourceName: 'src',
  sourceUrl: null,
  fetchedAt: FETCHED,
});

describe('resolveMarketPair', () => {
  it('maps the three supported pairs to two regions each (case-insensitive)', () => {
    expect(resolveMarketPair('usdjpy')).toMatchObject({
      symbol: 'USDJPY',
      base: { code: 'US' },
      quote: { code: 'JP' },
    });
    expect(resolveMarketPair('EURUSD')).toMatchObject({ base: { code: 'EU' }, quote: { code: 'US' } });
    expect(resolveMarketPair('EURJPY')).toMatchObject({ base: { code: 'EU' }, quote: { code: 'JP' } });
  });
  it('maps GBPUSD / AUDUSD / USDCAD to GB / AU / CA with the US', () => {
    expect(resolveMarketPair('GBPUSD')).toMatchObject({ base: { code: 'GB' }, quote: { code: 'US' } });
    expect(resolveMarketPair('audusd')).toMatchObject({ base: { code: 'AU' }, quote: { code: 'US' } });
    expect(resolveMarketPair('USDCAD')).toMatchObject({ base: { code: 'US' }, quote: { code: 'CA' } });
  });
  it('does not invent a mapping for anything else', () => {
    for (const symbol of ['GBPJPY', 'USDUSD', 'USD', '', 'XXXYYY', 'USDJPY ; drop']) {
      expect(resolveMarketPair(symbol), symbol).toBeNull();
    }
  });
});

describe('compareDirection', () => {
  it('handles points and ranges, and refuses mixed moves', () => {
    expect(compareDirection({ kind: 'POINT', percent: 2 }, { kind: 'POINT', percent: 2.25 })).toBe('HIKE');
    expect(compareDirection({ kind: 'POINT', percent: 2.5 }, { kind: 'POINT', percent: 2.25 })).toBe('CUT');
    expect(compareDirection({ kind: 'POINT', percent: 2 }, { kind: 'POINT', percent: 2 })).toBe('NONE');
    const r = (lower_percent: number, upper_percent: number) => ({
      kind: 'RANGE' as const,
      lower_percent,
      upper_percent,
    });
    expect(compareDirection(r(3.5, 3.75), r(3.75, 4))).toBe('HIKE');
    expect(compareDirection(r(3.75, 4), r(3.5, 3.75))).toBe('CUT');
    expect(compareDirection(r(3.5, 4), r(3.75, 3.75))).toBeNull();
  });
});

describe('buildPolicyHistory', () => {
  const opts = { now: NOW, attribution: null, visibleMax: null, emptyReason: EMPTY };

  it('current / last change / history from real change points (newest first), every value carries provenance', () => {
    const rows = [point('2026-09-16', 2.5), point('2026-06-17', 2.25), point('2025-06-11', 2)];
    const built = buildPolicyHistory(rows, opts);
    expect(built.current).toMatchObject({ status: 'AVAILABLE', data: { effective_on: '2026-09-16' } });
    expect(built.last_change).toMatchObject({
      status: 'AVAILABLE',
      data: {
        effective_on: '2026-09-16',
        direction: 'HIKE',
        from: { kind: 'POINT', percent: 2.25 },
        to: { kind: 'POINT', percent: 2.5 },
        is_derived: true,
      },
    });
    if (built.history.status !== 'AVAILABLE') throw new Error('history');
    expect(built.history.data.points).toHaveLength(3);
    for (const p of built.history.data.points) {
      expect(p.provenance).toMatchObject({ is_estimate: false, as_of: p.effective_on, fetched_at: FETCHED });
    }
  });

  it('FOMC-style decisions: a hold has no change; the last change is the latest differing step', () => {
    const rows = [range('2026-10-29', 3.75, 4), range('2026-09-17', 3.75, 4), range('2026-07-30', 3.5, 3.75)];
    const built = buildPolicyHistory(rows, opts);
    expect(built.last_change).toMatchObject({
      status: 'AVAILABLE',
      data: { effective_on: '2026-09-17', direction: 'HIKE' },
    });
  });

  it('missing, with a reason, when there is nothing or nothing to compare to', () => {
    const none = buildPolicyHistory([], opts);
    expect(none.current).toEqual({ status: 'MISSING', reason: EMPTY });
    expect(none.history.status).toBe('MISSING');
    const one = buildPolicyHistory([point('2026-09-16', 2.5)], opts);
    expect(one.current.status).toBe('AVAILABLE');
    expect(one.last_change).toMatchObject({ status: 'MISSING', reason: { code: 'INSUFFICIENT_HISTORY' } });
    const mixed = buildPolicyHistory([range('2026-09-17', 3.75, 3.75), range('2026-07-30', 3.5, 4)], opts);
    expect(mixed.last_change).toMatchObject({ status: 'MISSING', reason: { code: 'AMBIGUOUS_DIRECTION' } });
  });

  it('applies the FREE visible window and reports how many older ones are locked', () => {
    const rows = [1, 2, 3, 4, 5, 6, 7].map((i) => point(`2026-0${i}-01`, 1 + i / 4)).reverse();
    const built = buildPolicyHistory(rows, { ...opts, visibleMax: 3 });
    if (built.history.status !== 'AVAILABLE') throw new Error('history');
    expect(built.history.data.points).toHaveLength(3);
    expect(built.history.data.locked_older_count).toBe(3);
    const locked = buildPolicyHistory(rows, { ...opts, visibleMax: 0 });
    expect(locked.current).toMatchObject({ status: 'MISSING', reason: { code: 'PLAN_LOCKED' } });
  });

  it('flags stale data by fetched_at, never by guessing', () => {
    const old = new Date(Date.parse(FETCHED) + (STALE_AFTER_HOURS + 1) * 3_600_000);
    const built = buildPolicyHistory([point('2026-09-16', 2.5)], { ...opts, now: old });
    if (built.current.status !== 'AVAILABLE') throw new Error('current');
    expect(built.current.data.provenance.is_stale).toBe(true);
    const fresh = buildPolicyHistory([point('2026-09-16', 2.5)], opts);
    if (fresh.current.status !== 'AVAILABLE') throw new Error('current');
    expect(fresh.current.data.provenance.is_stale).toBe(false);
  });
});

describe('policy-rate staleness from the ingestion job', () => {
  const staleOf = (built: ReturnType<typeof buildPolicyHistory>) => {
    if (built.current.status !== 'AVAILABLE') throw new Error('current');
    return built.current.data.provenance.is_stale;
  };
  // an unchanged rate fetched weeks ago (append-only table)
  const oldRow = { ...point('2026-09-16', 2.5), fetchedAt: '2026-11-20T00:00:00.000Z' };
  const opts = { now: NOW, attribution: null, visibleMax: null, emptyReason: EMPTY };

  it('is fresh when the job succeeded recently, even though the row was fetched weeks ago', () => {
    expect(staleOf(buildPolicyHistory([oldRow], opts))).toBe(true); // old rule (no job info)
    expect(staleOf(buildPolicyHistory([oldRow], { ...opts, ingestLastSuccessAt: '2026-12-13T12:00:00.000Z' }))).toBe(
      false,
    );
  });

  it('is stale when the last success is older than 24 hours', () => {
    const at = (h: number) => new Date(NOW.getTime() - h * 3_600_000).toISOString();
    expect(staleOf(buildPolicyHistory([oldRow], { ...opts, ingestLastSuccessAt: at(23) }))).toBe(false);
    expect(staleOf(buildPolicyHistory([oldRow], { ...opts, ingestLastSuccessAt: at(25) }))).toBe(true);
  });

  it('falls back to the fetched_at rule when the job log is unavailable (null) or unreadable', () => {
    expect(staleOf(buildPolicyHistory([oldRow], { ...opts, ingestLastSuccessAt: null }))).toBe(true);
    expect(staleOf(buildPolicyHistory([point('2026-09-16', 2.5)], { ...opts, ingestLastSuccessAt: null }))).toBe(false);
    expect(staleOf(buildPolicyHistory([oldRow], { ...opts, ingestLastSuccessAt: 'not-a-date' }))).toBe(true);
  });
});

describe('buildNextMeeting', () => {
  it('has a reason when no meeting is scheduled; otherwise days until and provenance', () => {
    expect(buildNextMeeting(null, NOW)).toMatchObject({ status: 'MISSING', reason: { code: 'NO_SCHEDULED_MEETING' } });
    const field = buildNextMeeting(
      {
        releaseDatetime: '2026-12-17T13:15:00.000Z',
        precision: 'DATE_ONLY',
        isProvisional: false,
        updatedAt: FETCHED,
        meeting: { start_date: '2026-12-16', end_date: '2026-12-17' },
        sourceName: 'ECB',
        sourceUrl: 'https://www.ecb.europa.eu',
      },
      NOW,
    );
    expect(field).toMatchObject({
      status: 'AVAILABLE',
      data: { days_until: 4, release_precision: 'DATE_ONLY', provenance: { is_estimate: false, source_name: 'ECB' } },
    });
  });
});

describe('buildMacroRow', () => {
  const slot = MARKET_REGIONS.US.macro[0]!;
  const options = { now: NOW, latestVisible: true, previousVisible: true };
  const input = (over: Partial<NonNullable<MacroInput['latest']>> | null): MacroInput => ({
    indicatorCode: 'US_CPI',
    unit: '%',
    sourceName: 'BLS',
    sourceUrl: 'https://www.bls.gov',
    latest:
      over === null
        ? null
        : {
            releaseDatetime: '2026-11-13T13:30:00.000Z',
            actual: 3.1,
            previous: 3.0,
            snapshotSource: 'BLS',
            snapshotSourceUrl: null,
            capturedAt: FETCHED,
            referencePeriod: '2026-10',
            ...over,
          },
  });

  it('returns only real values (actual, previous) with provenance and a derived, labelled change', () => {
    const row = buildMacroRow(slot, input({}), options);
    if (row.reading.status !== 'AVAILABLE') throw new Error('reading');
    expect(row.reading.data).toMatchObject({
      value: 3.1,
      reference_period: '2026-10',
      previous: { status: 'AVAILABLE', data: 3 },
      change: { status: 'AVAILABLE', data: { absolute: 0.1, direction: 'UP', is_derived: true } },
      provenance: { is_estimate: false, source_name: 'BLS', as_of: '2026-11-13T13:30:00.000Z' },
    });
    expect(JSON.stringify(row)).not.toMatch(/forecast/i);
  });

  it('gives every missing field its own reason', () => {
    const reason = (value: unknown) => (value as { reason?: { code: string } }).reason?.code;
    expect(reason(buildMacroRow(MARKET_REGIONS.JP.macro[2]!, null, options).reading)).toBe('INDICATOR_NOT_REGISTERED');
    expect(reason(buildMacroRow(slot, 'NOT_FOUND', options).reading)).toBe('INDICATOR_NOT_REGISTERED');
    expect(reason(buildMacroRow(slot, input(null), options).reading)).toBe('NO_RELEASE_YET');
    expect(reason(buildMacroRow(slot, input({ actual: null }), options).reading)).toBe('VALUE_NOT_PUBLISHED');
    expect(reason(buildMacroRow(slot, input({}), { ...options, latestVisible: false }).reading)).toBe('PLAN_LOCKED');
    const noPrev = buildMacroRow(slot, input({ previous: null }), options);
    if (noPrev.reading.status !== 'AVAILABLE') throw new Error('reading');
    expect(reason(noPrev.reading.data.previous)).toBe('INSUFFICIENT_HISTORY');
    expect(reason(noPrev.reading.data.change)).toBe('INSUFFICIENT_HISTORY');
  });
});

describe('buildDataAsOf', () => {
  const at = (hoursAgo: number) => new Date(NOW.getTime() - hoursAgo * 3_600_000).toISOString();

  it('uses the oldest latest-SUCCESS among the jobs and is not stale within 13 hours', () => {
    const r = buildDataAsOf(
      [
        { job: 'a', lastSuccessAt: at(1) },
        { job: 'b', lastSuccessAt: at(12) },
      ],
      NOW,
    );
    expect(r.as_of).toBe(at(12));
    expect(r.is_stale).toBe(false);
    expect(r.stale_after_hours).toBe(13);
  });

  it('is stale beyond 13 hours', () => {
    expect(buildDataAsOf([{ job: 'a', lastSuccessAt: at(13.5) }], NOW).is_stale).toBe(true);
  });

  it('a job with no SUCCESS yields as_of null and stale (the screen must not claim freshness)', () => {
    const r = buildDataAsOf(
      [
        { job: 'a', lastSuccessAt: at(1) },
        { job: 'b', lastSuccessAt: null },
      ],
      NOW,
    );
    expect(r.as_of).toBeNull();
    expect(r.is_stale).toBe(true);
    expect(r.jobs).toHaveLength(2);
  });

  it('maps regions to de-duplicated jobs', () => {
    const jobs = freshnessJobsFor(['EU', 'JP']);
    expect(jobs).toContain('ingest:policy-rates');
    expect(new Set(jobs).size).toBe(jobs.length);
  });
});

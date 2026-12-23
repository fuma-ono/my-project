import { beforeEach, describe, expect, it } from 'vitest';
import {
  checkIngestGuard,
  JOB_EXPECTATIONS,
  runAllChecks,
  type DataQualitySnapshot,
} from '../../src/ingestion/dataQuality.js';
import { evaluateIngestGuard, INGEST_GUARD_MARKER } from '../../src/ingestion/ingestGuard.js';
import type { OfficialScheduleEntry, OfficialScheduleTable } from '../../src/ingestion/mappings/gbAuCaSchedule.js';
import { ingestOfficialScheduleTables } from '../../src/ingestion/pipelines/officialScheduleTable.js';
import { JobCounters } from '../../src/ingestion/runner.js';
import { buildStatus } from '../../src/ingestion/systemStatus.js';
import { MemoryIngestionStore } from '../helpers/memoryIngestionStore.js';

describe('evaluateIngestGuard', () => {
  it('allows the first load and changes up to 20%', () => {
    expect(evaluateIngestGuard({ existing: 0, inserts: 50, removals: 0 }).blocked).toBe(false);
    expect(evaluateIngestGuard({ existing: 10, inserts: 2, removals: 0 }).blocked).toBe(false);
    expect(evaluateIngestGuard({ existing: 10, inserts: 0, removals: 2 }).blocked).toBe(false);
  });
  it('blocks more than 20% added or removed, with a reason carrying the marker', () => {
    const add = evaluateIngestGuard({ existing: 10, inserts: 3, removals: 0 });
    expect(add.blocked).toBe(true);
    expect(add.reason).toContain(INGEST_GUARD_MARKER);
    expect(add.reason).toContain('3 added of 10');
    const del = evaluateIngestGuard({ existing: 10, inserts: 0, removals: 5 });
    expect(del.blocked).toBe(true);
    expect(del.reason).toContain('5 removed of 10');
  });
});

const NOW = new Date('2026-11-25T06:00:00Z');
const entry = (key: string, releaseDate: string): OfficialScheduleEntry => ({
  indicatorCode: 'GB_CPI',
  key,
  releaseDate,
  time: '07:00',
  timeZone: 'Europe/London',
  sources: ['https://example.test'],
  checkedAt: '2026-11-25',
});
const dates = (n: number, from = 0) =>
  Array.from({ length: n }, (_, i) => {
    const d = new Date(Date.UTC(2027, 0, 5 + (i + from) * 7));
    return d.toISOString().slice(0, 10);
  });
const table = (n: number): OfficialScheduleTable => ({
  provider: 'guard_test',
  entries: dates(n).map((d) => entry(d, d)),
});

let store: MemoryIngestionStore;
beforeEach(() => {
  store = new MemoryIngestionStore();
  store.indicators = [{ id: 'ind-gb', code: 'GB_CPI', importance: 'HIGH', favorable_direction: 'NEUTRAL' }];
});
const run = (t: OfficialScheduleTable, guardOverride?: boolean) => {
  const counters = new JobCounters();
  const p = ingestOfficialScheduleTables({ store, tables: [t], now: () => NOW, guardOverride }, counters);
  return p.then((result) => ({ result, counters }));
};

describe('ingestOfficialScheduleTables guard', () => {
  it('loads an empty provider, then stops a >20% increase without writing', async () => {
    await run(table(10));
    expect(store.events).toHaveLength(10);
    const { counters } = await run(table(13));
    expect(store.events).toHaveLength(10);
    expect(counters.errors).toBe(1);
    expect(counters.errorMessages[0]).toContain(INGEST_GUARD_MARKER);
    expect(counters.details.guard_blocked).toBeDefined();
  });
  it('allows a small change (2 of 10)', async () => {
    await run(table(10));
    const { counters } = await run(table(12));
    expect(counters.errors).toBe(0);
    expect(store.events).toHaveLength(12);
  });
  it('stops a table that lost more than 20% of its rows', async () => {
    await run(table(10));
    const { counters } = await run(table(7));
    expect(counters.errorMessages[0]).toContain('3 removed of 10');
    expect(store.events).toHaveLength(10);
  });
  it('applies the large change when overridden', async () => {
    await run(table(10));
    const { counters } = await run(table(20), true);
    expect(counters.errors).toBe(0);
    expect(store.events).toHaveLength(20);
  });
});

describe('INGEST_GUARD check and /status', () => {
  const now = '2026-12-22T06:00:00Z';
  const snap = (over: Partial<DataQualitySnapshot>): DataQualitySnapshot => ({
    now: new Date(now),
    indicators: [],
    upcomingEvents: [],
    policyRates: [],
    jobLogs: JOB_EXPECTATIONS.filter((j) => !j.optional).map((j) => ({
      job: j.job,
      status: 'SUCCESS' as const,
      started_at: '2026-12-22T01:00:00Z',
      completed_at: '2026-12-22T01:00:00Z',
    })),
    totals: { events: 0, policy_rates: 0 },
    previousTotals: null,
    ...over,
  });
  it('is OK without blocks or when a later success cleared it', () => {
    expect(checkIngestGuard(snap({})).severity).toBe('OK');
    const cleared = snap({ guardBlocks: [{ job: 'ingest:fomc-schedule', started_at: '2026-12-21T01:00:00Z' }] });
    expect(checkIngestGuard(cleared).severity).toBe('OK');
  });
  it('warns for a block newer than the last success, and /status lists it as an issue', () => {
    const s = snap({ guardBlocks: [{ job: 'ingest:fomc-schedule', started_at: '2026-12-22T02:00:00Z' }] });
    const c = checkIngestGuard(s);
    expect(c.severity).toBe('WARN');
    expect(c.items).toEqual(['ingest:fomc-schedule']);
    const checks = runAllChecks(s);
    const body = buildStatus({
      now: new Date(now),
      run: { completed_at: now, details: { checks } },
      successes: {},
      commit: undefined,
    });
    expect(body.data_quality.issues.map((i) => i.code)).toContain('INGEST_GUARD');
    expect(body.data_quality.issues.map((i) => i.code)).toContain('TABLE_VALIDITY');
  });
});

import { beforeEach, describe, expect, it } from 'vitest';
import {
  BOC_DECISIONS,
  BOE_MPC_DECISIONS,
  EU_GDP_RELEASES,
  JP_GDP_RELEASES,
  JP_UNEMPLOYMENT_RELEASES,
  MORE_GLOBAL_SCHEDULES,
  RBA_MEETINGS,
} from '../../src/ingestion/mappings/moreGlobalSchedules.js';
import {
  ingestOfficialScheduleTables,
  officialScheduleUtc,
} from '../../src/ingestion/pipelines/officialScheduleTable.js';
import { JobCounters } from '../../src/ingestion/runner.js';
import { runPolicyRatesJob } from '../../src/ingestion/scheduleJobs.js';
import { MemoryIngestionStore } from '../helpers/memoryIngestionStore.js';

const NOW = new Date('2026-12-22T10:00:00Z');
const table = (provider: string) => MORE_GLOBAL_SCHEDULES.find((t) => t.provider === provider)!;
const utc = (e: Parameters<typeof officialScheduleUtc>[0]) => officialScheduleUtc(e)?.toISOString();
const weekday = (date: string) => new Date(`${date}T00:00:00Z`).getUTCDay(); // 0 = Sunday

describe('more global schedule tables', () => {
  it('has sorted, unique, future-dated entries on weekdays, each with a source URL and the check date', () => {
    for (const t of MORE_GLOBAL_SCHEDULES) {
      const dates = t.entries.map((e) => e.releaseDate);
      expect([...dates].sort()).toEqual(dates);
      expect(new Set(t.entries.map((e) => e.key)).size).toBe(t.entries.length);
      for (const e of t.entries) {
        expect(e.releaseDate > '2026-12-22').toBe(true);
        expect([0, 6]).not.toContain(weekday(e.releaseDate));
        expect(e.sources[0]).toMatch(/^https:\/\//);
        expect(e.checkedAt).toBe('2026-12-22');
        expect(officialScheduleUtc(e)).not.toBeNull();
      }
    }
    expect(MORE_GLOBAL_SCHEDULES.map((t) => t.entries.length)).toEqual([4, 3, 5, 1, 8, 8, 8]);
  });

  it('JP unemployment: 08:30 JST (= 23:30 UTC the day before), keyed by reference month', () => {
    const e = table('estat_jp_unemployment_schedule').entries;
    expect(e).toHaveLength(JP_UNEMPLOYMENT_RELEASES.length);
    expect(e[0]).toMatchObject({ key: '2026-11', releaseDate: '2026-12-25', provisional: true });
    expect(utc(e[0]!)).toBe('2026-12-24T23:30:00.000Z');
  });

  it('JP GDP: 08:50 JST; no 2027Q1 first estimate (the official page gives only a rule for it)', () => {
    const e = table('esri_jp_gdp_schedule').entries;
    expect(e.map((x) => x.key)).toEqual(['2026Q4-1st', '2026Q4-2nd', '2027Q1-2nd']);
    expect(JP_GDP_RELEASES[0]).toEqual(['2026Q4-1st', '2027-02-15']);
    expect(utc(e[0]!)).toBe('2027-02-14T23:50:00.000Z');
  });

  it('EU GDP: provisional date-only entries (CET/CEST handled), as in the Eurostat QNA calendar', () => {
    const e = table('eurostat_gdp_flash_schedule').entries;
    expect(EU_GDP_RELEASES[0]).toEqual(['2026Q4', '2027-01-19']);
    expect(e.every((x) => x.precision === 'DATE_ONLY' && x.provisional === true)).toBe(true);
    expect(utc(e[0]!)).toBe('2027-01-19T10:00:00.000Z'); // CET
    expect(utc(e[1]!)).toBe('2027-04-20T09:00:00.000Z'); // CEST
  });

  it('US consumer sentiment: only the one date the official page shows (preliminary, 10:00 New York)', () => {
    const e = table('umich_sentiment_schedule').entries;
    expect(e).toHaveLength(1);
    expect(utc(e[0]!)).toBe('2027-01-08T15:00:00.000Z');
  });

  it('BoE / RBA / BoC meetings are date-only; RBA carries the two-day meeting and decides on day 2', () => {
    expect(BOE_MPC_DECISIONS.every(([, d]) => weekday(d) === 4)).toBe(true); // Thursdays
    expect(BOC_DECISIONS.every(([, d]) => weekday(d) === 3)).toBe(true); // Wednesdays
    expect(RBA_MEETINGS.every(([, s, e]) => weekday(s) === 1 && weekday(e) === 2)).toBe(true); // Mon-Tue
    for (const p of ['boe_mpc_meeting_schedule', 'rba_board_meeting_schedule', 'boc_rate_announcement_schedule']) {
      expect(table(p).entries.every((x) => x.precision === 'DATE_ONLY')).toBe(true);
    }
    const rba = table('rba_board_meeting_schedule').entries[0]!;
    expect(rba).toMatchObject({
      key: '2027-02',
      releaseDate: '2027-02-09',
      meeting: { startDate: '2027-02-08', endDate: '2027-02-09' },
    });
    expect(table('boe_mpc_meeting_schedule').entries[0]).toMatchObject({ indicatorCode: 'GB_BOE_RATE' });
    expect(table('boc_rate_announcement_schedule').entries[0]).toMatchObject({ indicatorCode: 'CA_BOC_RATE' });
  });
});

describe('ingestion of the tables', () => {
  let store: MemoryIngestionStore;
  beforeEach(() => {
    store = new MemoryIngestionStore();
    store.indicators = [
      'JP_UNEMPLOYMENT_RATE',
      'JP_GDP',
      'EU_GDP',
      'US_CONSUMER_SENTIMENT',
      'GB_BOE_RATE',
      'AU_RBA_RATE',
      'CA_BOC_RATE',
    ].map((code) => ({ id: `ind-${code}`, code, importance: 'HIGH', favorable_direction: 'NEUTRAL' }));
  });

  const run = async () => {
    const c = new JobCounters();
    const r = await ingestOfficialScheduleTables({ store, tables: MORE_GLOBAL_SCHEDULES, now: () => NOW }, c);
    return { r, c };
  };

  it('inserts every future row, then is idempotent', async () => {
    const first = await run();
    expect(first.c.errors).toBe(0);
    expect(first.r.inserted).toBe(37);
    const second = await run();
    expect(second.r.inserted).toBe(0);
    expect(second.r.unchanged).toBe(37);
    expect(store.events).toHaveLength(37);
  });

  it('errors only for the table whose indicator row is missing', async () => {
    store.indicators = store.indicators.filter((i) => i.code !== 'EU_GDP');
    const c = new JobCounters();
    await ingestOfficialScheduleTables({ store, tables: MORE_GLOBAL_SCHEDULES, now: () => NOW }, c);
    expect(c.errors).toBe(1);
    expect(store.events.some((e) => e.provider === 'eurostat_gdp_flash_schedule')).toBe(false);
    expect(store.events.some((e) => e.provider === 'boe_mpc_meeting_schedule')).toBe(true);
  });
});

describe('policy-rates scheduled job', () => {
  it('without a policy-rate store it records an error and writes nothing', async () => {
    const result = await runPolicyRatesJob(new MemoryIngestionStore());
    expect(result.counters.errors).toBe(1);
    expect(result.counters.success).toBe(0);
  });
});

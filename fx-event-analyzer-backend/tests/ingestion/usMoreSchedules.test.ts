import { beforeEach, describe, expect, it } from 'vitest';
import {
  BEA_RELEASES,
  BEA_SCHEDULE,
  DURABLE_GOODS_SCHEDULE,
  generateIsmManufacturingEntries,
  generateIsmServicesEntries,
  nthUsBusinessDay,
  usMoreScheduleTables,
} from '../../src/ingestion/mappings/usMoreSchedules.js';
import {
  ingestOfficialScheduleTables,
  officialScheduleUtc,
} from '../../src/ingestion/pipelines/officialScheduleTable.js';
import { JobCounters } from '../../src/ingestion/runner.js';
import { MemoryIngestionStore } from '../helpers/memoryIngestionStore.js';

const NOW = new Date('2026-12-21T10:00:00Z');
const utc = (e: Parameters<typeof officialScheduleUtc>[0]) => officialScheduleUtc(e)?.toISOString();

describe('nthUsBusinessDay', () => {
  it('skips weekends and federal holidays', () => {
    expect(nthUsBusinessDay(2026, 12, 1)).toBe('2026-12-01'); // normal Tuesday
    expect(nthUsBusinessDay(2027, 1, 1)).toBe('2027-01-04'); // Jan 1 holiday (Fri), weekend
    expect(nthUsBusinessDay(2027, 1, 3)).toBe('2027-01-06');
    expect(nthUsBusinessDay(2026, 11, 1)).toBe('2026-11-02'); // Sunday 1st
    expect(nthUsBusinessDay(2026, 9, 1)).toBe('2026-09-01'); // Labor Day is Sep 7
    expect(nthUsBusinessDay(2027, 9, 1)).toBe('2027-09-01');
    expect(nthUsBusinessDay(2026, 5, 1)).toBe('2026-05-01');
    expect(nthUsBusinessDay(2027, 7, 1)).toBe('2027-07-01');
    expect(nthUsBusinessDay(2027, 7, 3)).toBe('2027-07-06'); // Jul 2 Fri, Jul 5 Mon observed holiday (Jul 4 Sunday)
  });
});

describe('ISM rule', () => {
  const mfg = generateIsmManufacturingEntries(NOW);
  const svc = generateIsmServicesEntries(NOW);

  it('covers today-7d .. today+400d deterministically, keyed by reference month', () => {
    expect(mfg[0]!.releaseDate).toBe('2027-01-04');
    expect(mfg[0]!.key).toBe('2026-12');
    expect(svc[0]!.releaseDate).toBe('2027-01-06');
    for (const list of [mfg, svc]) {
      expect(list.length).toBeGreaterThanOrEqual(13);
      expect(list.length).toBeLessThanOrEqual(15);
      expect(new Set(list.map((e) => e.key)).size).toBe(list.length);
      const dates = list.map((e) => e.releaseDate);
      expect([...dates].sort()).toEqual(dates);
      expect(dates.every((d) => d >= '2026-12-14' && d <= '2028-01-25')).toBe(true);
    }
    expect(generateIsmManufacturingEntries(NOW)).toEqual(mfg);
  });

  it('includes a lookback release (1st of December 2026 is a normal business day)', () => {
    const e = generateIsmManufacturingEntries(new Date('2026-12-03T00:00:00Z'));
    expect(e[0]!.releaseDate).toBe('2026-12-01');
    expect(e[0]!.key).toBe('2026-11');
    expect(generateIsmServicesEntries(new Date('2026-12-03T00:00:00Z'))[0]!.releaseDate).toBe('2026-12-03');
  });

  it('is 10:00 New York across the DST boundaries (2026-11-01, 2027-03-14)', () => {
    const e = generateIsmManufacturingEntries(new Date('2026-10-25T00:00:00Z'));
    const oct = e.find((x) => x.releaseDate === '2026-10-01');
    expect(oct).toBeUndefined(); // before the lookback window
    const nov = e.find((x) => x.releaseDate === '2026-11-02')!;
    expect(utc(nov)).toBe('2026-11-02T15:00:00.000Z'); // EST right after DST ended
    const mar = mfg.find((x) => x.releaseDate === '2027-03-01')!;
    expect(utc(mar)).toBe('2027-03-01T15:00:00.000Z'); // EST
    const apr = mfg.find((x) => x.releaseDate === '2027-04-01')!;
    expect(utc(apr)).toBe('2027-04-01T14:00:00.000Z'); // EDT after 2027-03-14
    expect(utc(svc.find((x) => x.releaseDate === '2027-03-03')!)).toBe('2027-03-03T15:00:00.000Z');
    expect(utc(svc.find((x) => x.releaseDate === '2027-04-05')!)).toBe('2027-04-05T14:00:00.000Z');
    const octPrev = generateIsmManufacturingEntries(new Date('2026-09-28T00:00:00Z')).find(
      (x) => x.releaseDate === '2026-10-01',
    )!;
    expect(utc(octPrev)).toBe('2026-10-01T14:00:00.000Z'); // EDT before 2026-11-01
  });
});

describe('BEA table', () => {
  it('has GDP, PCE and core PCE on the same 13 release days at 08:30 New York', () => {
    expect(BEA_RELEASES).toHaveLength(13);
    expect(BEA_SCHEDULE.entries).toHaveLength(39);
    const dates = BEA_RELEASES.map((r) => r[0]);
    expect([...dates].sort()).toEqual(dates);
    expect(new Set(dates).size).toBe(13);
    expect(utc(BEA_SCHEDULE.entries[0]!)).toBe('2026-12-23T13:30:00.000Z'); // EST
    const mar = BEA_SCHEDULE.entries.find((e) => e.releaseDate === '2027-03-31')!;
    expect(utc(mar)).toBe('2027-03-31T12:30:00.000Z'); // EDT, as in BEA's release_dates.json
    const gdp = BEA_SCHEDULE.entries.filter((e) => e.indicatorCode === 'US_GDP').map((e) => e.key);
    expect(gdp.slice(0, 4)).toEqual(['2026Q3-third', '2026Q4-advance', '2026Q4-second', '2026Q4-third']);
    expect(new Set(BEA_SCHEDULE.entries.map((e) => `${e.indicatorCode}:${e.key}`)).size).toBe(39);
  });
});

describe('durable goods table', () => {
  it('has 12 sorted 2027 releases at 08:30 New York', () => {
    const e = DURABLE_GOODS_SCHEDULE.entries;
    expect(e).toHaveLength(12);
    const dates = e.map((x) => x.releaseDate);
    expect([...dates].sort()).toEqual(dates);
    expect(utc(e[0]!)).toBe('2027-01-27T13:30:00.000Z');
    expect(utc(e[3]!)).toBe('2027-04-27T12:30:00.000Z');
    expect(e.every((x) => x.releaseDate > '2026-12-21')).toBe(true);
  });
});

describe('ingestion of all tables', () => {
  let store: MemoryIngestionStore;
  beforeEach(() => {
    store = new MemoryIngestionStore();
    store.indicators = [
      'US_ISM_MANUFACTURING',
      'US_ISM_SERVICES',
      'US_GDP',
      'US_PCE',
      'US_CORE_PCE',
      'US_DURABLE_GOODS',
    ].map((code) => ({ id: `ind-${code}`, code, importance: 'HIGH', favorable_direction: 'HIGHER_IS_POSITIVE' }));
  });

  it('inserts only future rows, then is idempotent', async () => {
    const run = () => {
      const c = new JobCounters();
      return ingestOfficialScheduleTables({ store, tables: usMoreScheduleTables(NOW), now: () => NOW }, c).then(
        (r) => ({
          r,
          c,
        }),
      );
    };
    const first = await run();
    expect(first.c.errors).toBe(0);
    expect(first.r.inserted).toBe(77);
    expect(store.events.every((e) => Date.parse(e.release_datetime) > NOW.getTime())).toBe(true);
    const count = store.events.length;
    const second = await run();
    expect(second.r.inserted).toBe(0);
    expect(second.r.updated).toBe(0);
    expect(second.r.unchanged).toBe(count);
    expect(store.events.length).toBe(count);
  });

  it('errors only for the table whose indicator row is missing', async () => {
    store.indicators = store.indicators.filter((i) => i.code !== 'US_GDP');
    const c = new JobCounters();
    await ingestOfficialScheduleTables({ store, tables: usMoreScheduleTables(NOW), now: () => NOW }, c);
    expect(c.errors).toBe(1);
    expect(store.events.some((e) => e.provider === 'bea_release_schedule')).toBe(false);
    expect(store.events.some((e) => e.provider === 'rule_us_ism_manufacturing_schedule')).toBe(true);
  });
});

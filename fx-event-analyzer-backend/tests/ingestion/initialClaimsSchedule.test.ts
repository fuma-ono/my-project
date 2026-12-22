import { beforeEach, describe, expect, it } from 'vitest';
import {
  INITIAL_CLAIMS_SCHEDULE_PROVIDER,
  generateInitialClaimsEntries,
  initialClaimsReleaseDate,
  isUsFederalHoliday,
  usFederalHolidays,
} from '../../src/ingestion/mappings/initialClaimsSchedule.js';
import { ingestInitialClaimsSchedule } from '../../src/ingestion/pipelines/initialClaimsSchedule.js';
import { officialScheduleUtc } from '../../src/ingestion/pipelines/officialScheduleTable.js';
import { JobCounters } from '../../src/ingestion/runner.js';
import { MemoryIngestionStore } from '../helpers/memoryIngestionStore.js';

describe('US federal holidays', () => {
  it('computes Thanksgiving and the fixed holidays with observed rules', () => {
    expect(isUsFederalHoliday('2026-11-26')).toBe(true); // Thanksgiving 2026
    expect(isUsFederalHoliday('2027-11-25')).toBe(true);
    expect(isUsFederalHoliday('2026-12-24')).toBe(false);
    expect(isUsFederalHoliday('2026-12-31')).toBe(false);
    expect(isUsFederalHoliday('2027-01-07')).toBe(false);
    expect(isUsFederalHoliday('2026-07-03')).toBe(true); // July 4 2026 is Saturday -> observed Friday
    expect(isUsFederalHoliday('2021-12-31')).toBe(true); // Jan 1 2022 Saturday -> observed Dec 31
    expect(isUsFederalHoliday('2027-12-24')).toBe(true); // Dec 25 2027 Saturday -> observed Friday
    expect(isUsFederalHoliday('2027-06-18')).toBe(true); // Juneteenth 2027 is Saturday -> observed Friday
  });

  it('lists Monday holidays', () => {
    const h = usFederalHolidays(2026);
    for (const d of ['2026-01-19', '2026-02-16', '2026-05-25', '2026-09-07', '2026-10-12'])
      expect(h.has(d), d).toBe(true);
  });
});

describe('US federal holidays at year boundaries and on Thursdays', () => {
  it('Jan 1 on a Saturday is observed on Dec 31 of the previous year; Jan 1 on a Sunday on Jan 2', () => {
    // 2022-01-01 is a Saturday
    expect(isUsFederalHoliday('2021-12-31')).toBe(true);
    expect(usFederalHolidays(2021).has('2021-12-31')).toBe(true);
    expect(isUsFederalHoliday('2022-01-01')).toBe(true);
    expect(isUsFederalHoliday('2022-01-03')).toBe(false);
    expect(isUsFederalHoliday('2021-12-30')).toBe(false);
    // 2023-01-01 is a Sunday
    expect(isUsFederalHoliday('2023-01-02')).toBe(true);
    expect(usFederalHolidays(2023).has('2023-01-02')).toBe(true);
    expect(isUsFederalHoliday('2022-12-30')).toBe(false);
    expect(isUsFederalHoliday('2023-01-03')).toBe(false);
  });

  it('a Thursday Juneteenth / Veterans Day / New Year moves the claims release to Wednesday', () => {
    expect(initialClaimsReleaseDate('2025-06-19')).toBe('2025-06-18'); // Juneteenth 2025 is a Thursday
    expect(initialClaimsReleaseDate('2027-11-11')).toBe('2027-11-10'); // Veterans Day 2027 is a Thursday
    expect(initialClaimsReleaseDate('2026-01-01')).toBe('2025-12-31');
    expect(initialClaimsReleaseDate('2025-06-26')).toBe('2025-06-26');
  });
});

describe('initialClaimsReleaseDate', () => {
  it('keeps normal Thursdays and moves a holiday Thursday to Wednesday', () => {
    expect(initialClaimsReleaseDate('2026-11-26')).toBe('2026-11-25');
    expect(initialClaimsReleaseDate('2026-12-24')).toBe('2026-12-24');
    expect(initialClaimsReleaseDate('2026-12-31')).toBe('2026-12-31');
    expect(initialClaimsReleaseDate('2027-01-07')).toBe('2027-01-07');
    expect(initialClaimsReleaseDate('2025-12-25')).toBe('2025-12-24'); // Christmas on a Thursday
    expect(initialClaimsReleaseDate('2026-01-01')).toBe('2025-12-31'); // New Year on a Thursday
  });
});

describe('generateInitialClaimsEntries', () => {
  const now = new Date('2026-12-21T10:00:00Z');
  const entries = generateInitialClaimsEntries(now);

  it('covers today-7d .. today+400d, one entry per Thursday, deterministic', () => {
    expect(entries[0]!.key).toBe('2026-12-12'); // Thursday 2026-12-17 minus 5
    expect(entries[0]!.releaseDate).toBe('2026-12-17');
    expect(entries.length).toBeGreaterThanOrEqual(58);
    expect(entries.length).toBeLessThanOrEqual(59);
    expect(generateInitialClaimsEntries(now)).toEqual(entries);
    const last = entries[entries.length - 1]!;
    expect(Date.parse(last.releaseDate)).toBeLessThanOrEqual(Date.parse('2028-01-25'));
    expect(new Set(entries.map((e) => e.key)).size).toBe(entries.length);
  });

  it('shifts Thanksgiving week to Wednesday, keeping the week-ending key', () => {
    const e = entries.find((x) => x.key === '2026-11-21' || x.releaseDate === '2027-11-24');
    expect(e).toBeDefined();
    const thanks = generateInitialClaimsEntries(new Date('2026-11-20T00:00:00Z')).find((x) => x.key === '2026-11-21');
    expect(thanks?.releaseDate).toBe('2026-11-25');
    expect(entries.find((x) => x.releaseDate === '2026-12-24')).toBeDefined();
    expect(entries.find((x) => x.releaseDate === '2026-12-31')).toBeDefined();
    expect(entries.find((x) => x.releaseDate === '2027-01-07')).toBeDefined();
  });

  it('is 08:30 New York: 13:30Z in winter, 12:30Z in summer', () => {
    const winter = entries.find((x) => x.releaseDate === '2026-12-24')!;
    expect(officialScheduleUtc(winter)?.toISOString()).toBe('2026-12-24T13:30:00.000Z');
    const summer = entries.find((x) => x.releaseDate === '2027-07-08')!;
    expect(officialScheduleUtc(summer)?.toISOString()).toBe('2027-07-08T12:30:00.000Z');
    const thanks = generateInitialClaimsEntries(new Date('2026-11-20T00:00:00Z')).find((x) => x.key === '2026-11-21')!;
    expect(officialScheduleUtc(thanks)?.toISOString()).toBe('2026-11-25T13:30:00.000Z');
  });
});

describe('ingestInitialClaimsSchedule', () => {
  let store: MemoryIngestionStore;
  const now = new Date('2026-12-21T10:00:00Z');
  beforeEach(() => {
    store = new MemoryIngestionStore();
    store.indicators = [
      { id: 'ind-claims', code: 'US_INITIAL_CLAIMS', importance: 'MEDIUM', favorable_direction: 'LOWER_IS_POSITIVE' },
    ];
  });

  it('inserts future weeks only, then is idempotent', async () => {
    const c1 = new JobCounters();
    const r1 = await ingestInitialClaimsSchedule({ store, now: () => now }, c1);
    expect(r1.inserted).toBeGreaterThan(55);
    expect(store.events.every((e) => e.provider === INITIAL_CLAIMS_SCHEDULE_PROVIDER)).toBe(true);
    expect(store.events.every((e) => Date.parse(e.release_datetime) > now.getTime())).toBe(true);
    const count = store.events.length;
    const c2 = new JobCounters();
    const r2 = await ingestInitialClaimsSchedule({ store, now: () => now }, c2);
    expect(r2.inserted).toBe(0);
    expect(r2.updated).toBe(0);
    expect(r2.unchanged).toBe(count);
    expect(store.events.length).toBe(count);
    expect(c2.errors).toBe(0);
  });

  it('errors (writes nothing) when the indicator row is missing', async () => {
    store.indicators = [];
    const c = new JobCounters();
    await ingestInitialClaimsSchedule({ store, now: () => now }, c);
    expect(store.events).toHaveLength(0);
    expect(c.errors).toBe(1);
  });

  it('dry run writes nothing', async () => {
    const c = new JobCounters();
    const r = await ingestInitialClaimsSchedule({ store, now: () => now, dryRun: true }, c);
    expect(r.inserted).toBeGreaterThan(0);
    expect(store.events).toHaveLength(0);
  });
});

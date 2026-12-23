/**
 * 英国・豪州・カナダの公表予定(HQ指示 2026-11-10「6地域の経済指標拡張・実装準備」)。人が公式ページで確認した表と、
 * 表から economic_events を作る共通の処理。時刻の変換(夏時間)・重複しない・過去の回を作らない・過去/RELEASED の行を
 * 守る・指標が無いときに何も書かない、を確かめる。
 */
import { beforeEach, describe, expect, it } from 'vitest';
import {
  ABS_SCHEDULE,
  GB_AU_CA_SCHEDULES,
  ONS_SCHEDULE,
  STATCAN_SCHEDULE,
  type OfficialScheduleEntry,
  type OfficialScheduleTable,
} from '../../src/ingestion/mappings/gbAuCaSchedule.js';
import {
  ingestOfficialScheduleTables,
  officialScheduleProviderEventId,
  officialScheduleUtc,
} from '../../src/ingestion/pipelines/officialScheduleTable.js';
import { JobCounters } from '../../src/ingestion/runner.js';
import { MemoryIngestionStore } from '../helpers/memoryIngestionStore.js';

const NOW = new Date('2026-11-10T06:00:00Z');
const CODES = [
  'GB_CPI',
  'GB_CORE_CPI',
  'GB_UNEMPLOYMENT_RATE',
  'GB_GDP_MOM',
  'GB_RETAIL_SALES_MOM',
  'AU_CPI',
  'AU_UNEMPLOYMENT_RATE',
  'AU_WPI_QOQ',
  'CA_CPI',
  'CA_CPI_TRIM',
  'CA_CPI_MEDIAN',
  'CA_UNEMPLOYMENT_RATE',
];

const at = (entry: Partial<OfficialScheduleEntry>): OfficialScheduleEntry => ({
  indicatorCode: 'GB_CPI',
  key: '2026-10',
  releaseDate: '2026-11-18',
  time: '07:00',
  timeZone: 'Europe/London',
  sources: ['https://www.ons.gov.uk/releasecalendar'],
  checkedAt: '2026-11-10',
  ...entry,
});

describe('the tables read from the official pages on 2026-11-10', () => {
  it('ONS: CPI and core CPI (same release, 2026-11-18 07:00) and the UK labour market (4 releases)', () => {
    expect(ONS_SCHEDULE.entries.map((e) => `${e.indicatorCode} ${e.releaseDate} ${e.time} ${e.timeZone}`)).toEqual([
      'GB_CPI 2026-11-18 07:00 Europe/London',
      'GB_CPI 2027-01-20 07:00 Europe/London',
      'GB_CPI 2027-02-17 07:00 Europe/London',
      'GB_CPI 2027-03-24 07:00 Europe/London',
      'GB_CPI 2027-04-21 07:00 Europe/London',
      'GB_CPI 2027-05-19 07:00 Europe/London',
      'GB_CPI 2027-06-16 07:00 Europe/London',
      'GB_CPI 2027-07-21 07:00 Europe/London',
      'GB_CPI 2027-08-18 07:00 Europe/London',
      'GB_CPI 2027-09-15 07:00 Europe/London',
      'GB_CPI 2027-10-20 07:00 Europe/London',
      'GB_CPI 2027-11-17 07:00 Europe/London',
      'GB_CPI 2027-12-15 07:00 Europe/London',
      'GB_CPI 2028-01-19 07:00 Europe/London',
      'GB_CORE_CPI 2026-11-18 07:00 Europe/London',
      'GB_CORE_CPI 2027-01-20 07:00 Europe/London',
      'GB_CORE_CPI 2027-02-17 07:00 Europe/London',
      'GB_CORE_CPI 2027-03-24 07:00 Europe/London',
      'GB_CORE_CPI 2027-04-21 07:00 Europe/London',
      'GB_CORE_CPI 2027-05-19 07:00 Europe/London',
      'GB_CORE_CPI 2027-06-16 07:00 Europe/London',
      'GB_CORE_CPI 2027-07-21 07:00 Europe/London',
      'GB_CORE_CPI 2027-08-18 07:00 Europe/London',
      'GB_CORE_CPI 2027-09-15 07:00 Europe/London',
      'GB_CORE_CPI 2027-10-20 07:00 Europe/London',
      'GB_CORE_CPI 2027-11-17 07:00 Europe/London',
      'GB_CORE_CPI 2027-12-15 07:00 Europe/London',
      'GB_CORE_CPI 2028-01-19 07:00 Europe/London',
      'GB_UNEMPLOYMENT_RATE 2026-11-17 07:00 Europe/London',
      'GB_UNEMPLOYMENT_RATE 2026-12-15 07:00 Europe/London',
      'GB_UNEMPLOYMENT_RATE 2027-01-19 07:00 Europe/London',
      'GB_UNEMPLOYMENT_RATE 2027-02-16 07:00 Europe/London',
      'GB_GDP_MOM 2026-12-11 07:00 Europe/London',
      'GB_GDP_MOM 2027-01-15 07:00 Europe/London',
      'GB_GDP_MOM 2027-02-12 07:00 Europe/London',
      'GB_GDP_MOM 2027-03-11 07:00 Europe/London',
      'GB_GDP_MOM 2027-04-14 07:00 Europe/London',
      'GB_RETAIL_SALES_MOM 2026-11-20 07:00 Europe/London',
      'GB_RETAIL_SALES_MOM 2026-12-18 07:00 Europe/London',
      'GB_RETAIL_SALES_MOM 2027-01-22 07:00 Europe/London',
      'GB_RETAIL_SALES_MOM 2027-02-19 07:00 Europe/London',
      'GB_RETAIL_SALES_MOM 2027-03-25 07:00 Europe/London',
      'GB_RETAIL_SALES_MOM 2027-04-23 07:00 Europe/London',
    ]);
  });

  it('ONS CPI: 13 future releases verified on 2026-12-22 (all Confirmed), 07:00 London local, never on a weekend', () => {
    const cpi = ONS_SCHEDULE.entries.filter((e) => e.indicatorCode === 'GB_CPI');
    const core = ONS_SCHEDULE.entries.filter((e) => e.indicatorCode === 'GB_CORE_CPI');
    expect(core.map((e) => [e.key, e.releaseDate])).toEqual(cpi.map((e) => [e.key, e.releaseDate]));
    const added = cpi.filter((e) => e.checkedAt === '2026-12-22');
    expect(added).toHaveLength(13);
    expect(added[0]).toMatchObject({ key: '2026-12', releaseDate: '2027-01-20', referencePeriod: '2026-12' });
    expect(added.at(-1)).toMatchObject({ key: '2027-12', releaseDate: '2028-01-19' });
    expect(added.every((e) => !e.provisional && e.sources[0]!.includes('type-upcoming'))).toBe(true);
    for (const e of cpi) {
      const utc = officialScheduleUtc(e)!;
      expect([0, 6]).not.toContain(utc.getUTCDay());
      // 07:00 London: 07:00Z in winter (GMT), 06:00Z in summer (BST)
      const summer =
        utc.getTime() >= Date.parse(`${utc.getUTCFullYear()}-03-28T00:00:00Z`) &&
        utc.getTime() < Date.parse(`${utc.getUTCFullYear()}-10-25T00:00:00Z`);
      expect(utc.getUTCHours()).toBe(summer ? 6 : 7);
    }
  });

  it('ONS CPI upsert is idempotent: first run inserts the future releases, second run changes nothing', async () => {
    const store = new MemoryIngestionStore();
    store.indicators = CODES.map((code, i) => ({ id: `ind-${i}`, code, importance: 'MEDIUM' }) as never);
    const now = () => new Date('2026-12-22T00:00:00Z');
    const first = new JobCounters();
    const r1 = await ingestOfficialScheduleTables({ store, tables: [ONS_SCHEDULE], now }, first);
    expect(first.errors).toBe(0);
    const cpiRows = store.events.filter((e) => e.provider_event_id.startsWith('ons_release_calendar:GB_CPI:'));
    expect(cpiRows).toHaveLength(13); // 2026-10 (2026-11-18) is past
    expect(store.events.filter((e) => e.provider_event_id.includes(':GB_CORE_CPI:'))).toHaveLength(13);
    const second = new JobCounters();
    const r2 = await ingestOfficialScheduleTables({ store, tables: [ONS_SCHEDULE], now }, second);
    expect(r2.inserted).toBe(0);
    expect(r2.updated).toBe(0);
    expect(r2.unchanged).toBe(r1.inserted);
  });

  it('ABS: CPI and Labour Force (6 releases each, 11:30 Australia/Sydney), keyed by the release date (no guessed data month)', () => {
    const byCode = (code: string) =>
      ABS_SCHEDULE.entries.filter((e) => e.indicatorCode === code).map((e) => e.releaseDate);
    expect(byCode('AU_CPI')).toEqual([
      '2026-11-25',
      '2027-01-06',
      '2027-01-27',
      '2027-02-24',
      '2027-03-24',
      '2027-04-28',
    ]);
    expect(byCode('AU_UNEMPLOYMENT_RATE')).toEqual([
      '2026-11-19',
      '2026-12-17',
      '2027-01-21',
      '2027-02-18',
      '2027-03-25',
      '2027-04-15',
    ]);
    for (const e of ABS_SCHEDULE.entries) expect(e.key).toBe(e.releaseDate);
  });

  it('StatCan: CPI, CPI-trim and CPI-median (5 each, the same release) and Labour Force Survey (4), 08:30 Eastern, keyed by the data month the official JSON gives', () => {
    expect(STATCAN_SCHEDULE.entries.map((e) => `${e.indicatorCode} ${e.key} ${e.releaseDate}`)).toEqual([
      'CA_CPI 2026-10 2026-11-16',
      'CA_CPI 2026-11 2026-12-14',
      'CA_CPI 2026-12 2027-01-18',
      'CA_CPI 2027-01 2027-02-16',
      'CA_CPI 2027-02 2027-03-15',
      'CA_CPI_TRIM 2026-10 2026-11-16',
      'CA_CPI_TRIM 2026-11 2026-12-14',
      'CA_CPI_TRIM 2026-12 2027-01-18',
      'CA_CPI_TRIM 2027-01 2027-02-16',
      'CA_CPI_TRIM 2027-02 2027-03-15',
      'CA_CPI_MEDIAN 2026-10 2026-11-16',
      'CA_CPI_MEDIAN 2026-11 2026-12-14',
      'CA_CPI_MEDIAN 2026-12 2027-01-18',
      'CA_CPI_MEDIAN 2027-01 2027-02-16',
      'CA_CPI_MEDIAN 2027-02 2027-03-15',
      'CA_UNEMPLOYMENT_RATE 2026-11 2026-12-04',
      'CA_UNEMPLOYMENT_RATE 2026-12 2027-01-08',
      'CA_UNEMPLOYMENT_RATE 2027-01 2027-02-05',
      'CA_UNEMPLOYMENT_RATE 2027-02 2027-03-12',
    ]);
  });

  it('every entry is in the future at the check date, has a source and unique provider_event_id', () => {
    for (const table of GB_AU_CA_SCHEDULES) {
      const ids = table.entries.map((e) => officialScheduleProviderEventId(table.provider, e));
      expect(new Set(ids).size).toBe(ids.length);
      for (const e of table.entries) {
        expect(officialScheduleUtc(e)!.getTime()).toBeGreaterThan(NOW.getTime());
        expect(e.sources.length).toBeGreaterThanOrEqual(1); // ABS の対象月のある回は latest-release ページも
        const cpiVerifiedLater = ['GB_CPI', 'GB_CORE_CPI'].includes(e.indicatorCode) && e.key !== '2026-10';
        expect(e.checkedAt).toBe(
          cpiVerifiedLater
            ? '2026-12-22'
            : ['GB_GDP_MOM', 'GB_RETAIL_SALES_MOM', 'AU_WPI_QOQ'].includes(e.indicatorCode)
              ? '2026-11-18'
              : '2026-11-10',
        );
      }
    }
  });
});

describe('StatCan core CPI (CA_CPI_TRIM / CA_CPI_MEDIAN) schedule: same release as CA_CPI (design §3, §16.15.3 step 4)', () => {
  const core = STATCAN_SCHEDULE.entries.filter((e) => e.indicatorCode.startsWith('CA_CPI_'));

  it('has 10 rows (2 indicators x 5 releases) with the same date, time, zone and reference period as CA_CPI', () => {
    expect(core).toHaveLength(10);
    const head = STATCAN_SCHEDULE.entries.filter((e) => e.indicatorCode === 'CA_CPI');
    for (const code of ['CA_CPI_TRIM', 'CA_CPI_MEDIAN']) {
      const mine = core.filter((e) => e.indicatorCode === code);
      expect(mine.map((e) => [e.key, e.referencePeriod, e.releaseDate, e.time, e.timeZone])).toEqual(
        head.map((e) => [e.key, e.referencePeriod, e.releaseDate, e.time, e.timeZone]),
      );
    }
  });

  it('provider_event_id is statcan_release_schedule:<code>:<month>, unique across the three CPI series', () => {
    const ids = STATCAN_SCHEDULE.entries
      .filter((e) => e.indicatorCode.startsWith('CA_CPI'))
      .map((e) => officialScheduleProviderEventId(STATCAN_SCHEDULE.provider, e));
    expect(new Set(ids).size).toBe(15);
    expect(ids).toContain('statcan_release_schedule:CA_CPI_TRIM:2026-10');
    expect(ids).toContain('statcan_release_schedule:CA_CPI_MEDIAN:2027-02');
  });

  it('UTC instants: 13:30Z in winter (2026-12-14), 12:30Z after daylight saving starts (2027-03-15)', () => {
    for (const e of core) {
      const iso = officialScheduleUtc(e)!.toISOString();
      expect(iso).toBe(e.releaseDate === '2027-03-15' ? '2027-03-15T12:30:00.000Z' : `${e.releaseDate}T13:30:00.000Z`);
    }
    expect(core.find((e) => e.indicatorCode === 'CA_CPI_TRIM' && e.releaseDate === '2026-12-14')).toBeDefined();
  });

  const dry = async (now: Date) => {
    const store = new MemoryIngestionStore();
    store.indicators = ['CA_CPI_TRIM', 'CA_CPI_MEDIAN'].map((code, i) => ({
      id: `core-${i}`,
      code,
      importance: 'MEDIUM',
      favorable_direction: 'HIGHER_IS_POSITIVE',
    }));
    const counters = new JobCounters();
    const planned = await ingestOfficialScheduleTables(
      { store, tables: [{ ...STATCAN_SCHEDULE, entries: core }], now: () => now, dryRun: true },
      counters,
    );
    expect(counters.errors).toBe(0);
    expect(store.events).toEqual([]); // dry-run は何も書かない
    return planned;
  };

  it('dry run before the first release: 10 INSERTs (2 indicators x 5), at the UTC instants of the table', async () => {
    const planned = await dry(NOW);
    expect(planned).toMatchObject({ inserted: 10, updated: 0, unchanged: 0, past: 0 });
    expect(planned.plan.every((p) => p.action === 'INSERT')).toBe(true);
    expect(planned.plan.map((p) => p.release_datetime).sort()).toEqual(
      core.map((e) => officialScheduleUtc(e)!.toISOString()).sort(),
    );
  });

  it('dry run after the 2026-11-16 release time: that release is past (not created), 8 INSERTs remain', async () => {
    const planned = await dry(new Date('2026-12-08T00:00:00Z'));
    expect(planned).toMatchObject({ inserted: 8, updated: 0, unchanged: 0, past: 2 });
    expect(planned.plan.filter((p) => p.action === 'INSERT')).toHaveLength(8);
    expect(planned.plan.map((p) => p.provider_event_id).some((id) => id.endsWith(':2026-10'))).toBe(false);
  });
});

describe('officialScheduleUtc (daylight saving per time zone)', () => {
  it('London: GMT in November (07:00 → 07:00Z), BST in summer (07:00 → 06:00Z)', () => {
    expect(officialScheduleUtc(at({ releaseDate: '2026-11-18' }))?.toISOString()).toBe('2026-11-18T07:00:00.000Z');
    expect(officialScheduleUtc(at({ releaseDate: '2027-06-16' }))?.toISOString()).toBe('2027-06-16T06:00:00.000Z');
  });

  it('Sydney: AEDT until early April (11:30 → 00:30Z), AEST after (11:30 → 01:30Z)', () => {
    const syd = (releaseDate: string) =>
      officialScheduleUtc(at({ releaseDate, time: '11:30', timeZone: 'Australia/Sydney' }));
    expect(syd('2026-11-25')?.toISOString()).toBe('2026-11-25T00:30:00.000Z');
    expect(syd('2027-04-15')?.toISOString()).toBe('2027-04-15T01:30:00.000Z'); // 公式ページの表記も AEST
  });

  it('Toronto: EST in winter (08:30 → 13:30Z), EDT from March (08:30 → 12:30Z)', () => {
    const tor = (releaseDate: string) =>
      officialScheduleUtc(at({ releaseDate, time: '08:30', timeZone: 'America/Toronto' }));
    expect(tor('2026-11-16')?.toISOString()).toBe('2026-11-16T13:30:00.000Z');
    expect(tor('2027-03-15')?.toISOString()).toBe('2027-03-15T12:30:00.000Z');
  });

  it('rejects malformed or impossible dates and times (no guessed instant)', () => {
    expect(officialScheduleUtc(at({ releaseDate: '2026-02-30' }))).toBeNull();
    expect(officialScheduleUtc(at({ releaseDate: '18/11/2026' }))).toBeNull();
    expect(officialScheduleUtc(at({ time: '7:00' }))).toBeNull();
    expect(officialScheduleUtc(at({ time: '24:00' }))).toBeNull();
  });
});

describe('ingestOfficialScheduleTables', () => {
  let store: MemoryIngestionStore;
  beforeEach(() => {
    store = new MemoryIngestionStore();
    store.indicators = CODES.map((code, i) => ({
      id: `ind-${i}`,
      code,
      importance: code.endsWith('CPI') && !code.includes('CORE') ? 'HIGH' : 'MEDIUM',
      favorable_direction: 'HIGHER_IS_POSITIVE',
    }));
  });
  const run = (tables: readonly OfficialScheduleTable[] = GB_AU_CA_SCHEDULES, now = NOW, guardOverride = false) => {
    const counters = new JobCounters();
    return ingestOfficialScheduleTables({ store, tables, now: () => now, guardOverride }, counters).then((result) => ({
      result,
      counters,
    }));
  };

  it('creates one SCHEDULED, EXACT, value-less row per entry (77 rows) with each indicator', async () => {
    const { result, counters } = await run();
    expect(result).toMatchObject({ inserted: 77, updated: 0, unchanged: 0, past: 0 });
    expect(counters.errors).toBe(0);
    expect(store.events).toHaveLength(77);
    expect(
      store.events.every(
        (e) => e.status === 'SCHEDULED' && e.data_status === 'PENDING' && e.release_datetime_precision === 'EXACT',
      ),
    ).toBe(true);
    expect(store.snapshots).toEqual([]);
    expect(store.events.filter((e) => e.provider === 'ons_release_calendar')).toHaveLength(43);
  });

  // HQ指示(2026-11-13): dry-run は DB に書かない。plan で、各エントリに何をするはずかを返す
  it('dry run: lists 77 INSERTs and writes no event at all; the real run then inserts exactly those', async () => {
    const counters = new JobCounters();
    const planned = await ingestOfficialScheduleTables(
      { store, tables: GB_AU_CA_SCHEDULES, now: () => NOW, dryRun: true },
      counters,
    );
    expect(planned).toMatchObject({ inserted: 77, updated: 0, unchanged: 0 });
    expect(planned.plan).toHaveLength(77);
    expect(planned.plan.every((p) => p.action === 'INSERT')).toBe(true);
    expect(store.events).toEqual([]);
    const { result } = await run();
    expect(result.inserted).toBe(77);
    expect(store.events.map((e) => e.provider_event_id).sort()).toEqual(
      planned.plan.map((p) => p.provider_event_id).sort(),
    );
  });

  it('dry run after a real run: everything UNCHANGED; a changed date is an UPDATE in the plan only', async () => {
    await run();
    const same = await ingestOfficialScheduleTables(
      { store, tables: GB_AU_CA_SCHEDULES, now: () => NOW, dryRun: true },
      new JobCounters(),
    );
    expect(same.plan.every((p) => p.action === 'UNCHANGED')).toBe(true);
    const moved: OfficialScheduleTable[] = [
      {
        ...ONS_SCHEDULE,
        entries: ONS_SCHEDULE.entries.map((e, i) => (i === 0 ? { ...e, releaseDate: '2026-11-19' } : e)),
      },
    ];
    const before = JSON.stringify(store.events);
    const planned = await ingestOfficialScheduleTables(
      { store, tables: moved, now: () => NOW, dryRun: true },
      new JobCounters(),
    );
    expect(planned.plan.find((p) => p.action === 'UPDATE')).toMatchObject({
      indicator: 'GB_CPI',
      release_datetime: '2026-11-19T07:00:00.000Z',
      from: '2026-11-18T07:00:00.000Z',
    });
    expect(JSON.stringify(store.events)).toBe(before);
  });

  it('is idempotent (no duplicate rows on a re-run)', async () => {
    await run();
    const { result } = await run();
    expect(result).toMatchObject({ inserted: 0, unchanged: 77 });
    expect(store.events).toHaveLength(77);
  });

  it('a changed official date updates the same row (no duplicate); a past or RELEASED row is never changed', async () => {
    await run([
      {
        provider: 'p',
        entries: [at({ key: 'a', releaseDate: '2026-11-18' }), at({ key: 'b', releaseDate: '2026-11-19' })],
      },
    ]);
    store.events.find((e) => e.provider_event_id === 'p:GB_CPI:b')!.status = 'RELEASED';
    const { result } = await run([
      {
        provider: 'p',
        entries: [at({ key: 'a', releaseDate: '2026-11-20' }), at({ key: 'b', releaseDate: '2026-11-21' })],
      },
    ]);
    expect(result).toMatchObject({ updated: 1, inserted: 0 });
    expect(store.events.find((e) => e.provider_event_id === 'p:GB_CPI:a')!.release_datetime).toBe(
      '2026-11-20T07:00:00.000Z',
    );
    expect(store.events.find((e) => e.provider_event_id === 'p:GB_CPI:b')!.release_datetime).toBe(
      '2026-11-19T07:00:00.000Z',
    );
    // 公表時刻を過ぎたら、表の日付が変わっても触らない
    const later = new Date('2026-11-21T00:00:00Z');
    const { result: afterward } = await run(
      [{ provider: 'p', entries: [at({ key: 'a', releaseDate: '2026-12-01' })] }],
      later,
    );
    expect(afterward.past).toBe(1);
    expect(store.events.find((e) => e.provider_event_id === 'p:GB_CPI:a')!.release_datetime).toBe(
      '2026-11-20T07:00:00.000Z',
    );
  });

  it('a table whose indicator row is missing writes nothing and reports an error; other tables still apply', async () => {
    store.indicators = store.indicators.filter((i) => !i.code.startsWith('AU_'));
    const { counters } = await run();
    expect(counters.errors).toBe(1);
    expect(store.events.some((e) => e.provider === 'abs_release_calendar')).toBe(false);
    expect(store.events).toHaveLength(77 - 15);
  });

  it('an entry removed from the table is only logged, never deleted', async () => {
    await run([{ provider: 'p', entries: [at({ key: 'a' }), at({ key: 'b', releaseDate: '2026-11-19' })] }]);
    // 1 of 2 rows is 50%: the change guard would stop it, so this test of the removal report overrides it.
    const { result } = await run([{ provider: 'p', entries: [at({ key: 'a' })] }], NOW, true);
    expect(result.removed).toEqual(['p:GB_CPI:b']);
    expect(store.events).toHaveLength(2);
  });

  it('rejects a duplicate entry within one run instead of creating two rows', async () => {
    const { counters } = await run([{ provider: 'p', entries: [at({}), at({})] }]);
    expect(counters.errors).toBe(1);
    expect(store.events).toHaveLength(1);
  });
});

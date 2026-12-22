/**
 * 米国の追加指標の発表日程(オーナー指示 2026-12-22「指標を増やす」。システムが自分で取り込みを完了する)。
 * 2 種類の作り方を使い分ける。どちらも日付を推測で作らない。
 *
 * 1. 規則から決定的に生成(ISM。同じ today なら常に同じ表。範囲は「今日 - 7日 〜 今日 + 400日」のローリング。日付は暫定 = is_provisional):
 *    - US_ISM_MANUFACTURING(ISM製造業景況指数): 毎月の第1営業日 10:00 America/New_York
 *    - US_ISM_SERVICES(ISM非製造業景況指数): 毎月の第3営業日 10:00 America/New_York
 *    営業日 = 月〜金で米連邦の祝日(mappings/initialClaimsSchedule.ts の isUsFederalHoliday)でない日。
 *    ※ ISM の公式カレンダー(ismworld.org)は 2026-12-21 時点で自動取得できず、この規則は ISM が公表している
 *      「第1/第3営業日」の説明に基づく。実際の日付が食い違う回が出たら、例外の表をここに足す。
 *    key は対象月('YYYY-MM'、発表は翌月)。
 * 2. 公式の発表日程を人が書き写した表(BEA・Census。rule では作れない):
 *    - BEA(米経済分析局)の発表日程 https://www.bea.gov/news/schedule と https://www.bea.gov/news/schedule/next-year、
 *      および同局の機械可読ファイル https://apps.bea.gov/API/signup/release_dates.json(2026-12-21 に取得。
 *      3 つの内容が一致することを確認。時刻はすべて 8:30 a.m. Eastern = JSON の 13:30Z(冬)/12:30Z(夏))。
 *      「Gross Domestic Product」と「Personal Income and Outlays」の同日発表(GDP は速報→改定→確報、PCE は前月分)。
 *      2027-12-22 の回までを載せる。
 *    - Census(耐久財受注 Advance Report on Durable Goods)https://www.census.gov/economic-indicators/calendar-listview.html
 *      (2026-12-21 に取得。2027 年の各回が 8:30 AM。2026-12 に発表される 2026-11 分はこのページに載っていないため入れない)。
 *
 * 載せない(日程を公式で確認できていない): 米消費者信頼感(ミシガン大学)、日本の失業率。
 */
import { isUsFederalHoliday } from './initialClaimsSchedule.js';
import type { OfficialScheduleEntry, OfficialScheduleTable } from './gbAuCaSchedule.js';

export const US_MORE_TIME_ZONE = 'America/New_York';
export const ISM_MANUFACTURING_CODE = 'US_ISM_MANUFACTURING';
export const ISM_SERVICES_CODE = 'US_ISM_SERVICES';
export const ISM_RELEASE_TIME = '10:00';
export const ISM_SOURCE_URL = 'https://www.ismworld.org/supply-management-news-and-reports/reports/ism-pmi-reports/';
export const ISM_MANUFACTURING_PROVIDER = 'rule_us_ism_manufacturing_schedule';
export const ISM_SERVICES_PROVIDER = 'rule_us_ism_services_schedule';
export const ISM_LOOKBACK_DAYS = 7;
export const ISM_LOOKAHEAD_DAYS = 400;

export const BEA_SCHEDULE_PROVIDER = 'bea_release_schedule';
export const BEA_SCHEDULE_URL = 'https://www.bea.gov/news/schedule';
export const BEA_RELEASE_DATES_URL = 'https://apps.bea.gov/API/signup/release_dates.json';
export const BEA_CHECKED_AT = '2026-12-21';
export const US_GDP_CODE = 'US_GDP';
export const US_PCE_CODE = 'US_PCE';
export const US_CORE_PCE_CODE = 'US_CORE_PCE';

export const CENSUS_DURABLE_PROVIDER = 'census_durable_goods_schedule';
export const CENSUS_DURABLE_URL = 'https://www.census.gov/economic-indicators/calendar-listview.html';
export const US_DURABLE_GOODS_CODE = 'US_DURABLE_GOODS';

const DAY_MS = 86_400_000;
const pad = (n: number): string => String(n).padStart(2, '0');
const isoOf = (ms: number): string => {
  const d = new Date(ms);
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
};

/** true = Mon-Fri and not a US federal holiday. */
export function isUsBusinessDay(date: string): boolean {
  const dow = new Date(`${date}T00:00:00Z`).getUTCDay();
  return dow !== 0 && dow !== 6 && !isUsFederalHoliday(date);
}

/** The n-th (1-based) business day of month `month` (1-12) of `year`, 'YYYY-MM-DD'. */
export function nthUsBusinessDay(year: number, month: number, n: number): string {
  let count = 0;
  for (let day = 1; day <= 31; day++) {
    const date = `${year}-${pad(month)}-${pad(day)}`;
    if (new Date(`${date}T00:00:00Z`).getUTCMonth() !== month - 1) break;
    if (isUsBusinessDay(date) && ++count === n) return date;
  }
  throw new Error(`no business day #${n} in ${year}-${pad(month)}`);
}

function generateIsmEntries(now: Date, code: string, nth: number): OfficialScheduleEntry[] {
  const today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const from = isoOf(today - ISM_LOOKBACK_DAYS * DAY_MS);
  const to = isoOf(today + ISM_LOOKAHEAD_DAYS * DAY_MS);
  const entries: OfficialScheduleEntry[] = [];
  // the first candidate month is the month of `from` (today - 7 days): the lookback can reach into the previous month
  const start = new Date(today - ISM_LOOKBACK_DAYS * DAY_MS);
  let year = start.getUTCFullYear();
  let month = start.getUTCMonth() + 1; // 1-12
  for (let i = 0; i < 16; i++) {
    const releaseDate = nthUsBusinessDay(year, month, nth);
    if (releaseDate >= from && releaseDate <= to) {
      const refYear = month === 1 ? year - 1 : year;
      const refMonth = month === 1 ? 12 : month - 1;
      entries.push({
        indicatorCode: code,
        key: `${refYear}-${pad(refMonth)}`,
        releaseDate,
        time: ISM_RELEASE_TIME,
        precision: 'EXACT',
        timeZone: US_MORE_TIME_ZONE,
        sources: [ISM_SOURCE_URL],
        checkedAt: isoOf(today),
        // The ISM calendar cannot be fetched automatically and ISM's own business-day convention (which holidays it
        // skips) is unverified: show these dates as tentative.
        provisional: true,
      });
    }
    month += 1;
    if (month > 12) {
      month = 1;
      year += 1;
    }
  }
  return entries;
}

/** First business day of each month, 10:00 ET. key = reference month (the month before the release). */
export function generateIsmManufacturingEntries(now: Date): OfficialScheduleEntry[] {
  return generateIsmEntries(now, ISM_MANUFACTURING_CODE, 1);
}

/** Third business day of each month, 10:00 ET. */
export function generateIsmServicesEntries(now: Date): OfficialScheduleEntry[] {
  return generateIsmEntries(now, ISM_SERVICES_CODE, 3);
}

export function ismManufacturingScheduleTable(now: Date): OfficialScheduleTable {
  return { provider: ISM_MANUFACTURING_PROVIDER, entries: generateIsmManufacturingEntries(now) };
}

export function ismServicesScheduleTable(now: Date): OfficialScheduleTable {
  return { provider: ISM_SERVICES_PROVIDER, entries: generateIsmServicesEntries(now) };
}

/**
 * BEA: GDP + Personal Income and Outlays, every release 8:30 ET. Released together on the same day.
 * [releaseDate, GDP key (quarter + estimate), PCE reference month]
 */
export const BEA_RELEASES: ReadonlyArray<readonly [string, string, string]> = [
  ['2026-12-23', '2026Q3-third', '2026-11'],
  ['2027-01-28', '2026Q4-advance', '2026-12'],
  ['2027-02-25', '2026Q4-second', '2027-01'],
  ['2027-03-31', '2026Q4-third', '2027-02'],
  ['2027-04-29', '2027Q1-advance', '2027-03'],
  ['2027-05-27', '2027Q1-second', '2027-04'],
  ['2027-06-25', '2027Q1-third', '2027-05'],
  ['2027-07-29', '2027Q2-advance', '2027-06'],
  ['2027-08-25', '2027Q2-second', '2027-07'],
  ['2027-09-30', '2027Q2-third', '2027-08'],
  ['2027-10-28', '2027Q3-advance', '2027-09'],
  ['2027-11-24', '2027Q3-second', '2027-10'],
  ['2027-12-22', '2027Q3-third', '2027-11'],
];

function beaEntry(code: string, key: string, releaseDate: string): OfficialScheduleEntry {
  return {
    indicatorCode: code,
    key,
    releaseDate,
    time: '08:30',
    precision: 'EXACT',
    timeZone: US_MORE_TIME_ZONE,
    sources: [BEA_SCHEDULE_URL, BEA_RELEASE_DATES_URL],
    checkedAt: BEA_CHECKED_AT,
  };
}

export const BEA_SCHEDULE: OfficialScheduleTable = {
  provider: BEA_SCHEDULE_PROVIDER,
  entries: BEA_RELEASES.flatMap(([date, gdpKey, pceKey]) => [
    beaEntry(US_GDP_CODE, gdpKey, date),
    beaEntry(US_PCE_CODE, pceKey, date),
    beaEntry(US_CORE_PCE_CODE, pceKey, date),
  ]),
};

/** Census Advance Report on Durable Goods, 8:30 ET. [releaseDate, reference month] */
export const DURABLE_GOODS_RELEASES: ReadonlyArray<readonly [string, string]> = [
  ['2027-01-27', '2026-12'],
  ['2027-02-25', '2027-01'],
  ['2027-03-25', '2027-02'],
  ['2027-04-27', '2027-03'],
  ['2027-05-27', '2027-04'],
  ['2027-06-25', '2027-05'],
  ['2027-07-28', '2027-06'],
  ['2027-08-25', '2027-07'],
  ['2027-09-27', '2027-08'],
  ['2027-10-27', '2027-09'],
  ['2027-11-24', '2027-10'],
  ['2027-12-22', '2027-11'],
];

export const DURABLE_GOODS_SCHEDULE: OfficialScheduleTable = {
  provider: CENSUS_DURABLE_PROVIDER,
  entries: DURABLE_GOODS_RELEASES.map(([releaseDate, key]) => ({
    indicatorCode: US_DURABLE_GOODS_CODE,
    key,
    releaseDate,
    time: '08:30',
    precision: 'EXACT' as const,
    timeZone: US_MORE_TIME_ZONE,
    sources: [CENSUS_DURABLE_URL],
    checkedAt: '2026-12-21',
  })),
};

export function usMoreScheduleTables(now: Date): OfficialScheduleTable[] {
  return [ismManufacturingScheduleTable(now), ismServicesScheduleTable(now), BEA_SCHEDULE, DURABLE_GOODS_SCHEDULE];
}

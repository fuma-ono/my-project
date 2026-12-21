/**
 * 米国新規失業保険申請件数(US_INITIAL_CLAIMS、週次)の発表日程 — オーナー指示 2026-12-21「GitHub workflow_dispatch に
 * 頼らず、システムが自分で取り込みを完了する」。米労働省(DOL/ETA)の Unemployment Insurance Weekly Claims は、
 * 原則として毎週木曜 08:30 America/New_York(夏時間込み)に発表され、その木曜が連邦の祝日のときは水曜に前倒しされる。
 * 他の表(mappings/retailSalesSchedule.ts 等)と違い、日付を公式ページから書き写す表ではなく、この**決まった規則から
 * 決定的に生成**する(同じ today なら常に同じ表)。生成の範囲は「今日 - 7日 〜 今日 + 400日」のローリング。
 *
 * 公式の取得元: https://oui.doleta.gov/unemploy/claims.asp (週次の件数)、
 * https://www.dol.gov/ui/data.pdf (発表日程の注記)。値(件数)はこの処理では入れない(日程だけ)。
 *
 * key(provider_event_id の一部)は対象週の終わり(土曜、'YYYY-MM-DD')。発表が水曜に移っても同じ週なので key は変わらない。
 * 規則が現実と食い違う回(例: 臨時の日程変更)は、将来この関数に例外の表を足す。今は規則だけ。
 */
import type { OfficialScheduleEntry, OfficialScheduleTable } from './gbAuCaSchedule.js';

export const INITIAL_CLAIMS_SCHEDULE_PROVIDER = 'rule_us_initial_claims_schedule';
export const INITIAL_CLAIMS_INDICATOR_CODE = 'US_INITIAL_CLAIMS';
export const INITIAL_CLAIMS_RELEASE_TIME = '08:30';
export const INITIAL_CLAIMS_TIME_ZONE = 'America/New_York';
export const INITIAL_CLAIMS_SOURCE_URL = 'https://oui.doleta.gov/unemploy/claims.asp';
export const INITIAL_CLAIMS_LOOKBACK_DAYS = 7;
export const INITIAL_CLAIMS_LOOKAHEAD_DAYS = 400;

const DAY_MS = 86_400_000;

function pad(n: number): string {
  return String(n).padStart(2, '0');
}

/** 'YYYY-MM-DD' of a UTC-midnight timestamp. */
function iso(ms: number): string {
  const d = new Date(ms);
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
}

/** The n-th (1-based) given weekday (0=Sun) of a month, as 'YYYY-MM-DD'. */
function nthWeekday(year: number, month: number, weekday: number, n: number): string {
  const first = new Date(Date.UTC(year, month - 1, 1)).getUTCDay();
  const day = 1 + ((weekday - first + 7) % 7) + (n - 1) * 7;
  return `${year}-${pad(month)}-${pad(day)}`;
}

/** The last given weekday of a month, as 'YYYY-MM-DD'. */
function lastWeekday(year: number, month: number, weekday: number): string {
  const last = new Date(Date.UTC(year, month, 0));
  const back = (last.getUTCDay() - weekday + 7) % 7;
  return `${year}-${pad(month)}-${pad(last.getUTCDate() - back)}`;
}

/** Fixed-date holiday with the federal observed rule: Saturday -> Friday, Sunday -> Monday. */
function observed(year: number, month: number, day: number): string {
  const ms = Date.UTC(year, month - 1, day);
  const dow = new Date(ms).getUTCDay();
  if (dow === 6) return iso(ms - DAY_MS);
  if (dow === 0) return iso(ms + DAY_MS);
  return iso(ms);
}

/**
 * US federal holidays whose observed date falls in `year` (5 U.S.C. 6103), as a set of 'YYYY-MM-DD'.
 * Includes the *actual* date too for fixed-date holidays: DOL moves the release only when the Thursday itself is
 * a holiday, and a holiday that only falls on a Thursday can be the actual date (the observed rule never lands on
 * a Thursday), so both are listed. New Year's Day of the next year observed on Dec 31 is included in `year`.
 */
export function usFederalHolidays(year: number): Set<string> {
  const out = new Set<string>();
  const fixed: Array<[number, number]> = [
    [1, 1], // New Year's Day
    [6, 19], // Juneteenth
    [7, 4], // Independence Day
    [11, 11], // Veterans Day
    [12, 25], // Christmas Day
  ];
  for (const [m, d] of fixed) {
    out.add(`${year}-${pad(m)}-${pad(d)}`);
    out.add(observed(year, m, d));
  }
  out.add(observed(year + 1, 1, 1)); // may be Dec 31 of `year`
  out.add(nthWeekday(year, 1, 1, 3)); // Martin Luther King Jr. Day
  out.add(nthWeekday(year, 2, 1, 3)); // Washington's Birthday
  out.add(lastWeekday(year, 5, 1)); // Memorial Day
  out.add(nthWeekday(year, 9, 1, 1)); // Labor Day
  out.add(nthWeekday(year, 10, 1, 2)); // Columbus Day
  out.add(nthWeekday(year, 11, 4, 4)); // Thanksgiving Day
  return out;
}

/** true when 'YYYY-MM-DD' is a US federal holiday (actual or observed). */
export function isUsFederalHoliday(date: string): boolean {
  const year = Number(date.slice(0, 4));
  return usFederalHolidays(year).has(date) || usFederalHolidays(year - 1).has(date);
}

/** The release date for the Thursday `thursday` ('YYYY-MM-DD'): that Thursday, or the Wednesday before when it is a holiday. */
export function initialClaimsReleaseDate(thursday: string): string {
  if (!isUsFederalHoliday(thursday)) return thursday;
  const [y, m, d] = thursday.split('-').map(Number) as [number, number, number];
  return iso(Date.UTC(y, m - 1, d) - DAY_MS);
}

/**
 * Deterministic entries for every Thursday from `now - 7 days` to `now + 400 days` (UTC calendar days).
 * key = week ending Saturday (the Thursday minus 5 days).
 */
export function generateInitialClaimsEntries(now: Date): OfficialScheduleEntry[] {
  const today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const from = today - INITIAL_CLAIMS_LOOKBACK_DAYS * DAY_MS;
  const to = today + INITIAL_CLAIMS_LOOKAHEAD_DAYS * DAY_MS;
  const firstThursday = from + ((4 - new Date(from).getUTCDay() + 7) % 7) * DAY_MS;
  const entries: OfficialScheduleEntry[] = [];
  for (let t = firstThursday; t <= to; t += 7 * DAY_MS) {
    entries.push({
      indicatorCode: INITIAL_CLAIMS_INDICATOR_CODE,
      key: iso(t - 5 * DAY_MS),
      releaseDate: initialClaimsReleaseDate(iso(t)),
      time: INITIAL_CLAIMS_RELEASE_TIME,
      precision: 'EXACT',
      timeZone: INITIAL_CLAIMS_TIME_ZONE,
      sources: [INITIAL_CLAIMS_SOURCE_URL],
      checkedAt: iso(today),
    });
  }
  return entries;
}

export function initialClaimsScheduleTable(now: Date): OfficialScheduleTable {
  return { provider: INITIAL_CLAIMS_SCHEDULE_PROVIDER, entries: generateInitialClaimsEntries(now) };
}

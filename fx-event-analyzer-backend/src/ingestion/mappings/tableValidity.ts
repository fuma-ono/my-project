/**
 * 人が確認して書く予定の表の有効期限(valid_until)。設計: release_data_operations_plan_2026-12-22 §1d。
 *
 * 各表は「この日までの予定を載せている」日(validUntil、'YYYY-MM-DD')を持つ。期限の 30 日前からデータ品質チェック
 * (dataQuality.ts の TABLE_VALIDITY)が WARN を出し、/status に載る。期限を過ぎても WARN のまま(予定が無くなる
 * 本当の欠けは SCHEDULE_COVERAGE が ERROR にする)。
 *
 * 表を延長したら、その表の validUntil を新しい最終日に直す。tests/ingestion/tableValidity.test.ts が
 * 「validUntil は表の最終の日付を超えない」ことを確かめる(載っていない日までを有効と書けない)。
 * 規則から毎回生成する表(US_INITIAL_CLAIMS・ISM)は人の表ではないので対象外。
 */
import { BLS_SCHEDULE } from './blsSchedule.js';
import { BOJ_ECB_SCHEDULES } from './centralBankSchedule.js';
import { EUROSTAT_SCHEDULE } from './eurostatSchedule.js';
import { FOMC_MINUTES_SCHEDULE, FOMC_SCHEDULE } from './fomcSchedule.js';
import { GB_AU_CA_SCHEDULES, type OfficialScheduleTable } from './gbAuCaSchedule.js';
import { JP_CPI_SCHEDULE } from './jpCpiSchedule.js';
import { MORE_GLOBAL_SCHEDULES } from './moreGlobalSchedules.js';
import { RETAIL_SALES_SCHEDULE } from './retailSalesSchedule.js';
import { BEA_SCHEDULE, DURABLE_GOODS_SCHEDULE } from './usMoreSchedules.js';

/** 期限の何日前から警告するか。 */
export const TABLE_VALIDITY_WARN_DAYS = 30;

export interface TableValidity {
  /** 表の識別(provider 名、または表の名前)。/status に出る。 */
  id: string;
  /** 'YYYY-MM-DD' この日までの予定を載せている。 */
  validUntil: string;
  /** テスト用: 表の中の最終の日付(validUntil はこれを超えられない)。 */
  lastEntryDate: () => string;
}

const maxDate = (dates: readonly string[]): string => [...dates].sort().at(-1) ?? '';
const providerTable = (tables: readonly OfficialScheduleTable[], provider: string): OfficialScheduleTable => {
  const table = tables.find((t) => t.provider === provider);
  if (!table) throw new Error(`schedule table ${provider} not found`);
  return table;
};
const tableEnd = (tables: readonly OfficialScheduleTable[], provider: string) => () =>
  maxDate(providerTable(tables, provider).entries.map((e) => e.releaseDate));

export const TABLE_VALIDITIES: readonly TableValidity[] = [
  {
    id: 'fomc_schedule',
    validUntil: '2027-12-08',
    lastEntryDate: () => maxDate(FOMC_SCHEDULE.map((e) => e.announcement.date)),
  },
  {
    id: 'fomc_minutes_schedule',
    validUntil: '2026-12-30',
    lastEntryDate: () => maxDate(FOMC_MINUTES_SCHEDULE.map((e) => e.announcement.date)),
  },
  {
    id: 'bls_schedule',
    validUntil: '2027-12-15',
    lastEntryDate: () => maxDate(BLS_SCHEDULE.map((e) => e.releaseDate)),
  },
  {
    id: 'eurostat_schedule',
    validUntil: '2027-07-01',
    lastEntryDate: () => maxDate(EUROSTAT_SCHEDULE.map((e) => e.releaseDate)),
  },
  {
    id: 'retail_sales_schedule',
    validUntil: '2027-12-15',
    lastEntryDate: () => maxDate(RETAIL_SALES_SCHEDULE.map((e) => e.releaseDate)),
  },
  {
    id: 'jp_cpi_schedule',
    validUntil: '2027-03-19',
    lastEntryDate: () => maxDate(JP_CPI_SCHEDULE.map((e) => e.releaseDate)),
  },
  {
    id: 'boj_meeting_schedule',
    validUntil: '2027-12-17',
    lastEntryDate: tableEnd(BOJ_ECB_SCHEDULES, 'boj_meeting_schedule'),
  },
  {
    id: 'ecb_meeting_schedule',
    validUntil: '2027-12-16',
    lastEntryDate: tableEnd(BOJ_ECB_SCHEDULES, 'ecb_meeting_schedule'),
  },
  {
    id: 'ons_release_calendar',
    validUntil: '2028-01-19',
    lastEntryDate: tableEnd(GB_AU_CA_SCHEDULES, 'ons_release_calendar'),
  },
  {
    id: 'abs_release_calendar',
    validUntil: '2027-08-18',
    lastEntryDate: tableEnd(GB_AU_CA_SCHEDULES, 'abs_release_calendar'),
  },
  {
    id: 'statcan_release_schedule',
    validUntil: '2027-03-15',
    lastEntryDate: tableEnd(GB_AU_CA_SCHEDULES, 'statcan_release_schedule'),
  },
  {
    id: 'estat_jp_unemployment_schedule',
    validUntil: '2027-03-30',
    lastEntryDate: tableEnd(MORE_GLOBAL_SCHEDULES, 'estat_jp_unemployment_schedule'),
  },
  {
    id: 'esri_jp_gdp_schedule',
    validUntil: '2027-06-08',
    lastEntryDate: tableEnd(MORE_GLOBAL_SCHEDULES, 'esri_jp_gdp_schedule'),
  },
  {
    id: 'eurostat_gdp_flash_schedule',
    validUntil: '2028-01-31',
    lastEntryDate: tableEnd(MORE_GLOBAL_SCHEDULES, 'eurostat_gdp_flash_schedule'),
  },
  {
    id: 'umich_sentiment_schedule',
    validUntil: '2027-01-08',
    lastEntryDate: tableEnd(MORE_GLOBAL_SCHEDULES, 'umich_sentiment_schedule'),
  },
  {
    id: 'boe_mpc_meeting_schedule',
    validUntil: '2027-12-16',
    lastEntryDate: tableEnd(MORE_GLOBAL_SCHEDULES, 'boe_mpc_meeting_schedule'),
  },
  {
    id: 'rba_board_meeting_schedule',
    validUntil: '2027-12-14',
    lastEntryDate: tableEnd(MORE_GLOBAL_SCHEDULES, 'rba_board_meeting_schedule'),
  },
  {
    id: 'boc_rate_announcement_schedule',
    validUntil: '2027-12-08',
    lastEntryDate: tableEnd(MORE_GLOBAL_SCHEDULES, 'boc_rate_announcement_schedule'),
  },
  {
    id: 'bea_release_schedule',
    validUntil: '2027-12-22',
    lastEntryDate: tableEnd([BEA_SCHEDULE], 'bea_release_schedule'),
  },
  {
    id: 'census_durable_goods_schedule',
    validUntil: '2027-12-22',
    lastEntryDate: tableEnd([DURABLE_GOODS_SCHEDULE], 'census_durable_goods_schedule'),
  },
];

export interface TableValidityFinding {
  id: string;
  validUntil: string;
  /** 期限までの日数(期限日 = 0、過ぎていれば負)。 */
  daysLeft: number;
}

const DAY_MS = 86_400_000;

/** 期限が TABLE_VALIDITY_WARN_DAYS 日以内(過ぎたものを含む)の表。期限の近い順。 */
export function expiringTables(now: Date, tables: readonly TableValidity[] = TABLE_VALIDITIES): TableValidityFinding[] {
  const today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const out: TableValidityFinding[] = [];
  for (const t of tables) {
    const end = Date.parse(`${t.validUntil}T00:00:00Z`);
    if (Number.isNaN(end)) continue;
    const daysLeft = Math.round((end - today) / DAY_MS);
    if (daysLeft <= TABLE_VALIDITY_WARN_DAYS) out.push({ id: t.id, validUntil: t.validUntil, daysLeft });
  }
  return out.sort((a, b) => a.daysLeft - b.daysLeft || a.id.localeCompare(b.id));
}

/**
 * 日本・ユーロ圏・米国の追加指標と、英国・豪州・カナダの中央銀行会合の公表予定(オーナー指示 2026-12-22「指標を増やす」)。
 * CODE-REVIEWED CONFIG(mappings/gbAuCaSchedule.ts・mappings/centralBankSchedule.ts と同じ): 人が公式ページを読んで書く表で、
 * 規則から推測して日付を作らない。ライブのページの取得・解析はしない。値(結果)は入れない。
 * すべて 2026-12-22 に公式ページを取得して確認した日付だけを載せた。時刻が公式ページに無い回は DATE_ONLY
 * (time は代わりの基準時刻で、確認した時刻ではない)。
 *
 * - JP_UNEMPLOYMENT_RATE(労働力調査 基本集計。月次): e-Stat の公表予定
 *   https://www.e-stat.go.jp/release-calendar/statistics/00200531 の「基本集計(2026年11月分)」2026-12-25 08:30、
 *   「(2026年12月分)」2027-01-29 08:30、「(2027年1月分)」2027-03-02 08:30、「(2027年2月分)」2027-03-30 08:30
 *   (統計局の案内 https://www.stat.go.jp/data/guide/3.html からこのページへ。「予定であり変更があり得る」と書かれているので provisional)。
 *   key = 対象月。2026-10 分(2026-12-01 公表)は過去なので載せない。
 * - JP_GDP(四半期別GDP速報。内閣府 経済社会総合研究所): https://www.esri.cao.go.jp/jp/sna/kouhyou/kouhyou_top.html
 *   「2026年10-12月期(1次速報)2027年2月15日(月) 8時50分」「(2次速報)2027年3月9日(火) 8時50分」
 *   「2027年1-3月期(2次速報)2027年6月8日(火) 8時50分」。ページに「現時点での予定であり、変更する可能性があります」とあるので provisional。
 *   2027年1-3月期の1次速報は「鉱工業生産…公表日から10日後」などの規則表記だけで日付が無いため載せない(推測しない)。
 * - EU_GDP(ユーロ圏GDP。Eurostat): QNA release calendar
 *   https://ec.europa.eu/eurostat/documents/24987/6642470/QNA_release_calendar.pdf(「Updated end 2026, 2027 and beginning
 *   of 2028 release planning」。「dates are PROVISIONAL until confirmed in Eurostat weekly release calendar」)の
 *   「Preliminary GDP flash release」の行(2026Q4 = 19.01.2027、2027Q1 = 20.04.2027、2027Q2 = 20.07.2027、
 *   2027Q3 = 29.10.2027、2027Q4 = 31.01.2028)。時刻は表に無いので DATE_ONLY(11:00 CET/CEST は mappings/eurostatSchedule.ts の
 *   ユーロ圏指標と同じ代わりの基準時刻)。provisional。Eurostat の weekly release calendar 自体は JavaScript 描画で取得できなかった。
 * - US_CONSUMER_SENTIMENT(ミシガン大学消費者信頼感指数): https://www.sca.isr.umich.edu/ の
 *   「Next data release: Friday, January 08, 2027 for Preliminary January data at 10am ET」。ページに載っているのは次の1回だけ
 *   (年間の予定表は公式ページに見つからなかった)ので、その1回だけを載せる。確報(Final)の日付は載っていないので載せない。
 * - GB_BOE_RATE(BoE 金融政策委員会 MPC): https://www.bankofengland.co.uk/monetary-policy/upcoming-mpc-dates
 *   「2027 confirmed dates」(Thursday 4 February / 18 March / 29 April / 17 June / 29 July / 16 September / 4 November /
 *   16 December)。2028 は provisional の表記なので載せない。公表時刻はページに無い → DATE_ONLY(12:00 ロンドンは基準時刻)。
 * - AU_RBA_RATE(RBA Monetary Policy Board): https://www.rba.gov.au/schedules-events/board-meeting-schedules.html
 *   「2027: 8–9 February / 22–23 March / 3–4 May / 21–22 June / 9–10 August / 27–28 September / 1–2 November / 13–14 December」。
 *   会合は2日間で、決定は2日目に公表される(releaseDate = 2日目)。時刻はページに無い → DATE_ONLY(14:30 シドニーは基準時刻)。
 *   (RBA のサイトは自動取得を拒否するので、このページは WebFetch ツール経由で読んだ。)
 * - CA_BOC_RATE(カナダ銀行): https://www.bankofcanada.ca/core-functions/monetary-policy/key-interest-rate/
 *   「2027 scheduled announcement dates」(January 27 / March 3 / April 28 / June 2 / July 21 / September 8 / October 27 /
 *   December 8)。時刻はページに無い → DATE_ONLY(09:45 トロントは基準時刻)。
 *
 * 利用条件: BoE は Open Government Licence v3.0(https://www.bankofengland.co.uk/legal)、BoC は出典の表示
 * (https://www.bankofcanada.ca/terms/)、RBA・Eurostat・内閣府・e-Stat・ミシガン大学は日程(事実)だけを使う。法務の確認待ちは centralBankSchedule.ts と同じ。
 */
import type { OfficialScheduleEntry, OfficialScheduleTable } from './gbAuCaSchedule.js';

export const CHECKED_AT = '2026-12-22';

export const JP_UNEMPLOYMENT_CODE = 'JP_UNEMPLOYMENT_RATE';
export const JP_GDP_CODE = 'JP_GDP';
export const EU_GDP_CODE = 'EU_GDP';
export const US_CONSUMER_SENTIMENT_CODE = 'US_CONSUMER_SENTIMENT';
export const GB_BOE_RATE_CODE = 'GB_BOE_RATE';
export const AU_RBA_RATE_CODE = 'AU_RBA_RATE';
export const CA_BOC_RATE_CODE = 'CA_BOC_RATE';

export const ESTAT_LFS_CALENDAR_URL = 'https://www.e-stat.go.jp/release-calendar/statistics/00200531';
export const ESRI_GDP_SCHEDULE_URL = 'https://www.esri.cao.go.jp/jp/sna/kouhyou/kouhyou_top.html';
export const EUROSTAT_QNA_CALENDAR_URL =
  'https://ec.europa.eu/eurostat/documents/24987/6642470/QNA_release_calendar.pdf';
export const UMICH_URL = 'https://www.sca.isr.umich.edu/';
export const BOE_MPC_DATES_URL = 'https://www.bankofengland.co.uk/monetary-policy/upcoming-mpc-dates';
export const RBA_BOARD_SCHEDULE_URL = 'https://www.rba.gov.au/schedules-events/board-meeting-schedules.html';
export const BOC_RATE_SCHEDULE_URL = 'https://www.bankofcanada.ca/core-functions/monetary-policy/key-interest-rate/';

function entry(
  indicatorCode: string,
  key: string,
  releaseDate: string,
  time: string,
  timeZone: string,
  source: string,
  extra: Partial<OfficialScheduleEntry> = {},
): OfficialScheduleEntry {
  return { indicatorCode, key, releaseDate, time, timeZone, sources: [source], checkedAt: CHECKED_AT, ...extra };
}

/** [key(対象月), 公表日] — e-Stat 公表予定の「基本集計(<月>分)」。すべて 08:30 JST。 */
export const JP_UNEMPLOYMENT_RELEASES: readonly (readonly [string, string])[] = [
  ['2026-11', '2026-12-25'],
  ['2026-12', '2027-01-29'],
  ['2027-01', '2027-03-02'],
  ['2027-02', '2027-03-30'],
];

/** [key, 公表日] — 内閣府 四半期別GDP速報。すべて 08:50 JST。 */
export const JP_GDP_RELEASES: readonly (readonly [string, string])[] = [
  ['2026Q4-1st', '2027-02-15'],
  ['2026Q4-2nd', '2027-03-09'],
  ['2027Q1-2nd', '2027-06-08'],
];

/** [key(対象四半期), 公表日] — Eurostat QNA release calendar の「Preliminary GDP flash release」。 */
export const EU_GDP_RELEASES: readonly (readonly [string, string])[] = [
  ['2026Q4', '2027-01-19'],
  ['2027Q1', '2027-04-20'],
  ['2027Q2', '2027-07-20'],
  ['2027Q3', '2027-10-29'],
  ['2027Q4', '2028-01-31'],
];

/** [key(会合の月), 決定日] — BoE MPC 2027(確定分)。 */
export const BOE_MPC_DECISIONS: readonly (readonly [string, string])[] = [
  ['2027-02', '2027-02-04'],
  ['2027-03', '2027-03-18'],
  ['2027-04', '2027-04-29'],
  ['2027-06', '2027-06-17'],
  ['2027-07', '2027-07-29'],
  ['2027-09', '2027-09-16'],
  ['2027-11', '2027-11-04'],
  ['2027-12', '2027-12-16'],
];

/** [key(会合の月), 初日, 2日目(決定日)] — RBA Monetary Policy Board 2027。 */
export const RBA_MEETINGS: readonly (readonly [string, string, string])[] = [
  ['2027-02', '2027-02-08', '2027-02-09'],
  ['2027-03', '2027-03-22', '2027-03-23'],
  ['2027-05', '2027-05-03', '2027-05-04'],
  ['2027-06', '2027-06-21', '2027-06-22'],
  ['2027-08', '2027-08-09', '2027-08-10'],
  ['2027-09', '2027-09-27', '2027-09-28'],
  ['2027-11', '2027-11-01', '2027-11-02'],
  ['2027-12', '2027-12-13', '2027-12-14'],
];

/** [key(会合の月), 決定日] — BoC 2027。 */
export const BOC_DECISIONS: readonly (readonly [string, string])[] = [
  ['2027-01', '2027-01-27'],
  ['2027-03', '2027-03-03'],
  ['2027-04', '2027-04-28'],
  ['2027-06', '2027-06-02'],
  ['2027-07', '2027-07-21'],
  ['2027-09', '2027-09-08'],
  ['2027-10', '2027-10-27'],
  ['2027-12', '2027-12-08'],
];

export const MORE_GLOBAL_SCHEDULES: readonly OfficialScheduleTable[] = [
  {
    provider: 'estat_jp_unemployment_schedule',
    entries: JP_UNEMPLOYMENT_RELEASES.map(([key, date]) =>
      entry(JP_UNEMPLOYMENT_CODE, key, date, '08:30', 'Asia/Tokyo', ESTAT_LFS_CALENDAR_URL, { provisional: true }),
    ),
  },
  {
    provider: 'esri_jp_gdp_schedule',
    entries: JP_GDP_RELEASES.map(([key, date]) =>
      entry(JP_GDP_CODE, key, date, '08:50', 'Asia/Tokyo', ESRI_GDP_SCHEDULE_URL, { provisional: true }),
    ),
  },
  {
    provider: 'eurostat_gdp_flash_schedule',
    entries: EU_GDP_RELEASES.map(([key, date]) =>
      entry(EU_GDP_CODE, key, date, '11:00', 'Europe/Luxembourg', EUROSTAT_QNA_CALENDAR_URL, {
        precision: 'DATE_ONLY',
        provisional: true,
      }),
    ),
  },
  {
    provider: 'umich_sentiment_schedule',
    entries: [
      entry(US_CONSUMER_SENTIMENT_CODE, '2027-01-prelim', '2027-01-08', '10:00', 'America/New_York', UMICH_URL),
    ],
  },
  {
    provider: 'boe_mpc_meeting_schedule',
    entries: BOE_MPC_DECISIONS.map(([key, date]) =>
      entry(GB_BOE_RATE_CODE, key, date, '12:00', 'Europe/London', BOE_MPC_DATES_URL, { precision: 'DATE_ONLY' }),
    ),
  },
  {
    provider: 'rba_board_meeting_schedule',
    entries: RBA_MEETINGS.map(([key, startDate, endDate]) =>
      entry(AU_RBA_RATE_CODE, key, endDate, '14:30', 'Australia/Sydney', RBA_BOARD_SCHEDULE_URL, {
        precision: 'DATE_ONLY',
        meeting: { startDate, endDate },
      }),
    ),
  },
  {
    provider: 'boc_rate_announcement_schedule',
    entries: BOC_DECISIONS.map(([key, date]) =>
      entry(CA_BOC_RATE_CODE, key, date, '09:45', 'America/Toronto', BOC_RATE_SCHEDULE_URL, {
        precision: 'DATE_ONLY',
      }),
    ),
  },
];

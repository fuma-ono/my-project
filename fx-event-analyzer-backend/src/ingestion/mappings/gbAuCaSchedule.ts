/**
 * 英国・豪州・カナダの主要経済指標の公表予定 — HQ指示 2026-11-10「6地域の経済指標拡張・実装準備」。
 * CODE-REVIEWED CONFIG(mappings/retailSalesSchedule.ts・mappings/jpCpiSchedule.ts と同じ): 人が公式ページを読んで書く表で、
 * 規則から推測して日付を作らない。ライブのページの取得・解析はしない。2026-11-10 に公式ページで確認した回だけを載せる。
 *
 * 英国 ONS(https://www.ons.gov.uk/releasecalendar、公表予定の各回の data-gtm-release-date / release-time):
 *   - 「Consumer price inflation, UK: October 2026」2026-11-18 07:00(英国時間)だけが載っていた(2026-11-10 時点。2026-12 以降の回は 2026-12-22 に追加、ONS_CPI 参照)。
 *     CPI とコアCPI は同じ公表(GB_CPI・GB_CORE_CPI の両方に同じ日時)。
 *   - 「UK Labour Market: November 2026 / December 2026 / January 2027 / February 2027」2026-11-17・12-15・2027-01-19・02-16
 *     07:00。題名の月は公表の月(失業率はその前の3か月の平均)なので、キーには公表の月を使う(対象期間を推測しない)。
 * 豪州 ABS(https://www.abs.gov.au/release-calendar/future-releases/<YYYYMM>/all、11:30am AEDT/AEST = Australia/Sydney):
 *   - 「Consumer Price Index, Australia」2026-11-25・2027-01-06・01-27・02-24・03-24・04-28
 *   - 「Labour Force, Australia」2026-11-19・12-17・2027-01-21・02-18・03-25・04-15
 *   公表予定のページから各回の対象月をはっきり読み取れなかったので、キーには公表日を使う(対象月を推測しない)。
 *   対象月(referencePeriod)は、2026-11-10 に各指標の latest-release ページ(下の ABS_LATEST_RELEASE_URLS)の
 *   「Next Release <日付> <題名>, <月> <年>」に書かれていた3回だけに入れる(それより先の回は書かれていない → 保存しない)。
 * カナダ Statistics Canada(主要指標の公表予定 JSON
 *   https://www150.statcan.gc.ca/n1/dai-quo/ssi/homepage/schedule-key_indicators-eng.json の title・description・date。
 *   時刻は「The Daily is released Monday to Friday at 8:30 a.m. Eastern time」https://www150.statcan.gc.ca/n1/dai-quo/index-eng.htm):
 *   - 「Consumer Price Index」October 2026 → 2026-11-16、November → 12-14、December → 2027-01-18、January 2027 → 02-16、
 *     February 2027 → 03-15(CA_CPI_TRIM・CA_CPI_MEDIAN も同じ公表なので同じ日付・時刻)
 *   - 「Labour Force Survey」November 2026 → 2026-12-04、December → 2027-01-08、January 2027 → 02-05、February 2027 → 03-12
 *
 * 利用条件はどれも商用利用可・出典の表示が必要(migration 20261110000002 の説明)。
 */

export interface OfficialScheduleEntry {
  indicatorCode: string;
  /** provider_event_id の後ろの部分。公式ページに対象月があればそれ('YYYY-MM')、無ければ公表日('YYYY-MM-DD')。 */
  key: string;
  /**
   * HQ指示(2026-11-10「実績値の取得・保存」): その回の値の対象期間('YYYY-MM')。**公式ページに対象月が書かれている回だけ**
   * (ONS の CPI「Consumer price inflation, UK: October 2026」、StatCan の JSON の description、ABS の latest-release ページの
   * 「Next Release」)。英国の労働市場(題名の月は公表の月で、失業率の対象の3か月は公表の前の公式ページに書かれていない)と、
   * ABS の「Next Release」に載っていない先の回は undefined。
   * undefined の回は、実績値を保存しない(対象期間を照合できないため)。
   */
  referencePeriod?: string;
  /** 'YYYY-MM-DD' — 公式ページの公表日(timeZone の壁時計の日付)。 */
  releaseDate: string;
  /** 'HH:MM' — 公式ページの公表時刻。 */
  time: string;
  /**
   * 発表時刻の確かさ(省略 = 'EXACT')。公式ページに時刻が無い回(日銀・ECB の会合日程、mappings/centralBankSchedule.ts)は
   * 'DATE_ONLY'(time は代わりの基準時刻で、確認した時刻ではない)。
   */
  precision?: 'EXACT' | 'DATE_ONLY';
  /**
   * 会合(複数日)の期間(日銀・ECB、mappings/centralBankSchedule.ts)。決定の公表日(releaseDate)とは別に
   * economic_event_meetings(migration 20261125000003)へ入れる。省略 = 会合ではない(従来の表)。
   */
  meeting?: { startDate: string; endDate: string };
  /** 公式にまだ確定していない日程なら true(FOMC と同じ is_provisional)。省略 = false。 */
  provisional?: boolean;
  /**
   * true = 公式に中止になった回。DB に行があれば status を CANCELLED にする(行は消さない)。DB に行が無ければ何もしない。
   * 日程が移った場合は、key を変えずに releaseDate(と meeting)を書き換える(同じ行が更新され、DB のトリガーが
   * RESCHEDULED を記録する。新しい行は作らない)。
   */
  cancelled?: boolean;
  timeZone: string;
  sources: readonly string[];
  /** 'YYYY-MM-DD' 人が最後にこの行を公式ページと比べて確認した日。 */
  checkedAt: string;
}

export interface OfficialScheduleTable {
  provider: string;
  entries: readonly OfficialScheduleEntry[];
}

const CHECKED_AT = '2026-11-10';
export const ONS_RELEASE_CALENDAR_URL = 'https://www.ons.gov.uk/releasecalendar';
export const ABS_RELEASE_CALENDAR_URL = 'https://www.abs.gov.au/release-calendar/future-releases';
export const STATCAN_SCHEDULE_URL =
  'https://www150.statcan.gc.ca/n1/dai-quo/ssi/homepage/schedule-key_indicators-eng.json';

function rows(
  indicatorCode: string,
  time: string,
  timeZone: string,
  source: string,
  pairs: readonly (readonly [key: string, releaseDate: string])[],
  /** true = key は公式ページに書かれた対象月(referencePeriod にも入れる)。 */
  keyIsReferencePeriod = false,
  checkedAt = CHECKED_AT,
): OfficialScheduleEntry[] {
  return pairs.map(([key, releaseDate]) => ({
    indicatorCode,
    key,
    releaseDate,
    time,
    timeZone,
    sources: [source],
    checkedAt,
    ...(keyIsReferencePeriod ? { referencePeriod: key } : {}),
  }));
}

/**
 * 「Consumer price inflation, UK: <月> <年>」(GB_CPI・GB_CORE_CPI は同じ公表)。題名の月が値の対象月。
 * 2026-12-22 に公式の ONS 公表予定で確認(取得日 2026-12-22):
 *   1) 一覧(Upcoming): https://www.ons.gov.uk/releasecalendar?query=Consumer+price+inflation%2C+UK&release-type=type-upcoming
 *      (各回の data-gtm-release-date / data-gtm-release-time=07:00 / ステータス)
 *   2) 各回の公式ページ https://www.ons.gov.uk/releases/consumerpriceinflationuk<月><年> の「Release date」
 *      (december2026・january2027・august2027・december2027 を照合し、一覧と一致)
 *   3) 速報ページ https://www.ons.gov.uk/economy/inflationandpriceindices/bulletins/consumerpriceinflation/latest の
 *      「Release date: 16 December 2026 / Next release: 20 January 2027」(2026-12 の回と一致)
 * 下の 2026-12 〜 2027-12 の13回は、一覧で全て Confirmed(確定)。2028-01 以降(2028-02-16 〜 2029-01-17)は
 * 一覧で Provisional(暫定)のため、ここには入れない。
 * 2026-10 の回(2026-11-18)は 2026-11-10 の確認。2026-11 の回(2026-12-16)は公表済みで予定として入れない。
 */
const ONS_CPI_CHECKED_1110: readonly (readonly [string, string])[] = [['2026-10', '2026-11-18']];
const ONS_CPI_URL_1222 =
  'https://www.ons.gov.uk/releasecalendar?query=Consumer+price+inflation%2C+UK&release-type=type-upcoming';
const ONS_CPI: readonly (readonly [string, string])[] = [
  ['2026-12', '2027-01-20'],
  ['2027-01', '2027-02-17'],
  ['2027-02', '2027-03-24'],
  ['2027-03', '2027-04-21'],
  ['2027-04', '2027-05-19'],
  ['2027-05', '2027-06-16'],
  ['2027-06', '2027-07-21'],
  ['2027-07', '2027-08-18'],
  ['2027-08', '2027-09-15'],
  ['2027-09', '2027-10-20'],
  ['2027-10', '2027-11-17'],
  ['2027-11', '2027-12-15'],
  ['2027-12', '2028-01-19'],
];
const ONS_LABOUR_MARKET: readonly (readonly [string, string])[] = [
  ['2026-11', '2026-11-17'],
  ['2026-12', '2026-12-15'],
  ['2027-01', '2027-01-19'],
  ['2027-02', '2027-02-16'],
];

/**
 * 「GDP monthly estimate, UK: <月> <年>」(2026-11-18 に各回の公式ページ https://www.ons.gov.uk/releases/gdpmonthlyestimateuk<月><年> の
 * 「Release date」で確認。どれも 7:00am)。題名の月が値の対象月(2026-11-12 公表分は September 2026 = 対象 2026-09)。
 * 2026-10 の回は系列 ECYX の API の nextRelease「11 December 2026」とも一致。
 */
const ONS_GDP_MONTHLY: readonly (readonly [string, string])[] = [
  ['2026-10', '2026-12-11'],
  ['2026-11', '2027-01-15'],
  ['2026-12', '2027-02-12'],
  ['2027-01', '2027-03-11'],
  ['2027-02', '2027-04-14'],
];

/**
 * 「Retail sales, Great Britain: <月> <年>」(2026-11-18 に各回の公式ページ https://www.ons.gov.uk/releases/retailsalesgreatbritain<月><年>
 * の「Release date」で確認。どれも 7:00am)。題名の月が値の対象月(2026-10-23 公表分は September 2026)。
 * 2026-10 の回は系列 J5EC の API の nextRelease「20 November 2026」とも一致。
 */
const ONS_RETAIL_SALES: readonly (readonly [string, string])[] = [
  ['2026-10', '2026-11-20'],
  ['2026-11', '2026-12-18'],
  ['2026-12', '2027-01-22'],
  ['2027-01', '2027-02-19'],
  ['2027-02', '2027-03-25'],
  ['2027-03', '2027-04-23'],
];

export const ONS_SCHEDULE: OfficialScheduleTable = {
  provider: 'ons_release_calendar',
  entries: [
    ...rows('GB_CPI', '07:00', 'Europe/London', ONS_RELEASE_CALENDAR_URL, ONS_CPI_CHECKED_1110, true),
    ...rows('GB_CPI', '07:00', 'Europe/London', ONS_CPI_URL_1222, ONS_CPI, true, '2026-12-22'),
    ...rows('GB_CORE_CPI', '07:00', 'Europe/London', ONS_RELEASE_CALENDAR_URL, ONS_CPI_CHECKED_1110, true),
    ...rows('GB_CORE_CPI', '07:00', 'Europe/London', ONS_CPI_URL_1222, ONS_CPI, true, '2026-12-22'),
    ...rows('GB_UNEMPLOYMENT_RATE', '07:00', 'Europe/London', ONS_RELEASE_CALENDAR_URL, ONS_LABOUR_MARKET),
    ...rows(
      'GB_GDP_MOM',
      '07:00',
      'Europe/London',
      'https://www.ons.gov.uk/releases/gdpmonthlyestimateuk',
      ONS_GDP_MONTHLY,
      true,
      '2026-11-18',
    ),
    ...rows(
      'GB_RETAIL_SALES_MOM',
      '07:00',
      'Europe/London',
      'https://www.ons.gov.uk/releases/retailsalesgreatbritain',
      ONS_RETAIL_SALES,
      true,
      '2026-11-18',
    ),
  ],
};

const byDate = (dates: readonly string[]) => dates.map((date) => [date, date] as const);

export const ABS_LATEST_RELEASE_URLS = {
  AU_CPI:
    'https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/consumer-price-index-australia/latest-release',
  AU_UNEMPLOYMENT_RATE:
    'https://www.abs.gov.au/statistics/labour/employment-and-unemployment/labour-force-australia/latest-release',
  AU_WPI_QOQ:
    'https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/wage-price-index-australia/latest-release',
} as const;

/** 公表日 → 対象月(latest-release ページの「Next Release」の題名の月。2026-11-10 確認)。 */
const ABS_REFERENCE_PERIODS: Record<string, Record<string, string>> = {
  // 「Consumer Price Index, Australia, October 2026」25/11/2026 ・ November 2026 6/01/2027 ・ December 2026 27/01/2027
  AU_CPI: { '2026-11-25': '2026-10', '2027-01-06': '2026-11', '2027-01-27': '2026-12' },
  // 「Labour Force, Australia, October 2026」19/11/2026 ・ November 2026 17/12/2026 ・ December 2026 21/01/2027
  AU_UNEMPLOYMENT_RATE: { '2026-11-19': '2026-10', '2026-12-17': '2026-11', '2027-01-21': '2026-12' },
  // 「Wage Price Index, Australia, December 2026」23/02/2027 ・ March 2027 19/05/2027 ・ June 2027 18/08/2027
  // (2026-11-18 の latest-release ページ。四半期なので対象期間は 'YYYY-Qn': December = 2026-Q4, March = 2027-Q1, June = 2027-Q2)
  AU_WPI_QOQ: { '2027-02-23': '2026-Q4', '2027-05-19': '2027-Q1', '2027-08-18': '2027-Q2' },
};

const withAbsPeriods = (entries: OfficialScheduleEntry[]): OfficialScheduleEntry[] =>
  entries.map((e) => {
    const period = ABS_REFERENCE_PERIODS[e.indicatorCode]?.[e.releaseDate];
    return period
      ? {
          ...e,
          referencePeriod: period,
          sources: [...e.sources, ABS_LATEST_RELEASE_URLS[e.indicatorCode as keyof typeof ABS_LATEST_RELEASE_URLS]],
        }
      : e;
  });

export const ABS_SCHEDULE: OfficialScheduleTable = {
  provider: 'abs_release_calendar',
  entries: withAbsPeriods([
    ...rows(
      'AU_CPI',
      '11:30',
      'Australia/Sydney',
      ABS_RELEASE_CALENDAR_URL,
      byDate(['2026-11-25', '2027-01-06', '2027-01-27', '2027-02-24', '2027-03-24', '2027-04-28']),
    ),
    ...rows(
      'AU_UNEMPLOYMENT_RATE',
      '11:30',
      'Australia/Sydney',
      ABS_RELEASE_CALENDAR_URL,
      byDate(['2026-11-19', '2026-12-17', '2027-01-21', '2027-02-18', '2027-03-25', '2027-04-15']),
    ),
    // WPI: 2026-11-18 の latest-release ページ「Release date and time 18/11/2026 11:30am AEDT」と「Next Release」の3回。
    // 先の回の時刻は「Next Release」に書かれていないので、同じ ABS の時刻(11:30、シドニー)を使う。
    ...rows(
      'AU_WPI_QOQ',
      '11:30',
      'Australia/Sydney',
      ABS_RELEASE_CALENDAR_URL,
      byDate(['2027-02-23', '2027-05-19', '2027-08-18']),
      false,
      '2026-11-18',
    ),
  ]),
};

/**
 * 「Consumer Price Index」の公表(StatCan の schedule JSON。key は description の対象月)。ヘッドライン CA_CPI と、コア2指標
 * (CA_CPI_TRIM・CA_CPI_MEDIAN。設計書 ca-cpi-detailed-design.md §3・§15.10)は同じ公表なので、同じ日付・時刻を使う。
 */
const STATCAN_CPI: readonly (readonly [string, string])[] = [
  ['2026-10', '2026-11-16'],
  ['2026-11', '2026-12-14'],
  ['2026-12', '2027-01-18'],
  ['2027-01', '2027-02-16'],
  ['2027-02', '2027-03-15'],
];

export const STATCAN_SCHEDULE: OfficialScheduleTable = {
  provider: 'statcan_release_schedule',
  entries: [
    ...rows('CA_CPI', '08:30', 'America/Toronto', STATCAN_SCHEDULE_URL, STATCAN_CPI, true),
    ...rows('CA_CPI_TRIM', '08:30', 'America/Toronto', STATCAN_SCHEDULE_URL, STATCAN_CPI, true),
    ...rows('CA_CPI_MEDIAN', '08:30', 'America/Toronto', STATCAN_SCHEDULE_URL, STATCAN_CPI, true),
    ...rows(
      'CA_UNEMPLOYMENT_RATE',
      '08:30',
      'America/Toronto',
      STATCAN_SCHEDULE_URL,
      [
        ['2026-11', '2026-12-04'],
        ['2026-12', '2027-01-08'],
        ['2027-01', '2027-02-05'],
        ['2027-02', '2027-03-12'],
      ],
      true,
    ),
  ],
};

export const GB_AU_CA_SCHEDULES: readonly OfficialScheduleTable[] = [ONS_SCHEDULE, ABS_SCHEDULE, STATCAN_SCHEDULE];

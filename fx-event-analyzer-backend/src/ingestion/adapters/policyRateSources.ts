/**
 * 政策金利の公式の取得元(市場分析 R4a)。どちらも CSV の応答を読むだけの薄い層で、値は系列の値をそのまま使う
 * (推定・補間・他の金利からの計算はしない)。読めない行は `skipped` に入れ、値を補わない。
 *
 * ECB(ECB Data Portal の SDMX API、2026-12-14 に確認。キー不要):
 *   GET https://data-api.ecb.europa.eu/service/data/FM/B.U2.EUR.4F.KR.<DFR|MRR_FR|MLFR>.LEV?format=csvdata&detail=dataonly&startPeriod=YYYY-MM-DD
 *   「date of changes」の系列 = 値が変わった日だけに観測がある(各行がそのまま変更点)。TIME_PERIOD = 新しい値が有効になった日。
 *   提供元は ECB 自身(SOURCE_AGENCY=4F0 / "provided by ECB")。第三者由来の系列は使わない(ecb_reuse R3・系列ごとの提供元確認)。
 *   告知(domain/attribution.ts の ECB_ATTRIBUTION)を付ける。
 *
 * 日銀(時系列統計データ検索サイトの API、2026-12-14 に確認。キー不要):
 *   GET https://www.stat-search.boj.or.jp/api/v1/getDataCode?format=csv&lang=en&db=IR01&code=MADR1Z@D&startDate=YYYYMM
 *   「基準割引率および基準貸付利率」の日次の系列(値が変わらない日も毎日行がある)。値が前の日と違う最初の日 = 変更点。
 *   取得窓の最初の観測は「その前から続く値」で変更点とは限らないので、変更点として入れない(窓の前の変更点は窓の外)。
 *   null の日(休業日などの系列の欠け)は飛ばす(前の値で埋めない = 変更点の判定にも使わない)。
 *   これは政策金利(無担保コールレートの誘導目標)そのものではなく、基準貸付利率(上限側の水準)。名前を取り違えない。
 *
 * イングランド銀行 Bank Rate(BoE の Statistical Interactive Database の CSV、2026-12-22 に確認。キー不要):
 *   GET https://www.bankofengland.co.uk/boeapps/database/_iadb-fromshowcolumns.asp?csv.x=yes&Datefrom=01/Jan/2000&Dateto=now&SeriesCodes=IUDBEDR&CSVF=TN&UsingCodes=Y&VPD=Y&VFD=N
 *   系列 IUDBEDR = 「Official Bank Rate」(営業日ごとの日次。列 DATE = 'DD Mon YYYY'、IUDBEDR)。値が前の営業日と違う最初の日 = 変更点
 *   (日銀と同じ。窓の最初の観測は変更点として入れない)。データベースの内容は Open Government Licence v3.0
 *   (https://www.bankofengland.co.uk/legal)。
 *
 * カナダ銀行 翌日物金利の誘導目標(Bank of Canada Valet API の CSV、2026-12-22 に確認。キー不要):
 *   GET https://www.bankofcanada.ca/valet/observations/V39079/csv?start_date=2000-01-01
 *   系列 V39079 = 「Target for the overnight rate (business daily)」。CSV は OBSERVATIONS の表(列 date, V39079)のあとに
 *   REVISIONS の表が続く(値の改訂の印。値ではない)ので、OBSERVATIONS の表だけを読む。出典の表示が条件
 *   (https://www.bankofcanada.ca/terms/)。
 *
 * 豪州 RBA のキャッシュレート目標は取り込まない: 公式の履歴は Excel(f01d.xlsx・a02hist.xlsx)だけで、CSV/JSON は見つからず、
 * RBA のサイトは自動取得(curl)を拒否する(403)。ブラウザを装う取得はしない。
 */
import { PROVIDER_HTTP_SETTINGS } from '../config.js';
import { HttpClient, HttpError, NO_REDIRECT, type HttpClientDeps } from '../http.js';

export interface PolicyRateChangePoint {
  /** 'YYYY-MM-DD'。新しい値が有効になった最初の日。 */
  effectiveOn: string;
  ratePercent: number;
}

export type PolicyRateSkipReason = 'DATE_INVALID' | 'VALUE_INVALID' | 'NO_HEADER' | 'DUPLICATE_DATE';

export interface PolicyRateSeriesResult {
  points: PolicyRateChangePoint[];
  skipped: { effectiveOn: string | null; reason: PolicyRateSkipReason }[];
}

export interface PolicyRateSeriesSpec {
  countryCode: 'JP' | 'EU' | 'GB' | 'CA';
  rateType: string;
  /** 利用者向けではなく、ログ・DB の source_series に残す取得元の識別子。 */
  sourceSeries: string;
  /** DB の source(表示名)。 */
  sourceName: string;
  /** DB の source_url(取得に使った API の URL。日付は含めない)。 */
  sourceUrl: string;
  /** sinceDate ('YYYY-MM-DD') は windowed な系列だけが使う(直近だけを取る)。省略 = 全期間。 */
  fetchUrl: (startYear: number, sinceDate?: string) => string;
  /**
   * true = 系列の各行がそのまま変更点(ECB の「date of changes」)なので、記録済みの最新日の少し前から取れば足りる。
   * 窓の最初の行も本物の変更点(日次系列の「窓の最初の観測は基準」の規則は不要)。窓に行が無い(変更なし)のは正常。
   */
  windowed?: boolean;
  parse: (text: string) => PolicyRateSeriesResult;
}

export const ECB_SOURCE_NAME = '欧州中央銀行（ECB）';
export const BOJ_SOURCE_NAME = '日本銀行（時系列統計データ検索サイト）';
export const BOE_SOURCE_NAME = 'イングランド銀行（Bank of England）';
export const BOC_SOURCE_NAME = 'カナダ銀行（Bank of Canada）';
export const BOE_START_DATE = '01/Jan/2000';
export const BOC_START_DATE = '2000-01-01';
/** 保存の範囲(ecb_reuse R8: 保存の上限が未確認なので大量のバックフィルはしない。ECB は固定金利入札(2008-10-15〜)から)。 */
export const ECB_START_DATE = '2008-10-15';
export const BOJ_START_YEAR = 2000;

const ECB_KEYS = { DFR: 'DFR', MRO: 'MRR_FR', MLF: 'MLFR' } as const;
const ECB_BASE = 'https://data-api.ecb.europa.eu/service/data/FM';

function validDate(value: string): string | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return null;
  const [y, m, d] = [Number(match[1]), Number(match[2]), Number(match[3])];
  const probe = new Date(Date.UTC(y, m - 1, d));
  return probe.getUTCFullYear() === y && probe.getUTCMonth() === m - 1 && probe.getUTCDate() === d ? value : null;
}

function parseRate(value: string | undefined): number | null {
  if (value === undefined || value.trim() === '' || value.trim().toLowerCase() === 'null') return null;
  if (!/^-?\d+(\.\d+)?$/.test(value.trim())) return Number.NaN;
  return Number(value.trim());
}

/** 引用符つきの項目に対応する 1 行の分割(ECB の TITLE 列などはカンマを含む)。 */
export function splitCsvLine(line: string): string[] {
  const out: string[] = [];
  let current = '';
  let quoted = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i]!;
    if (quoted) {
      if (ch === '"' && line[i + 1] === '"') {
        current += '"';
        i++;
      } else if (ch === '"') quoted = false;
      else current += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ',') {
      out.push(current);
      current = '';
    } else current += ch;
  }
  out.push(current);
  return out;
}

function lines(text: string): string[] {
  return text
    .replace(/^\uFEFF/, '')
    .split(/\r?\n/)
    .filter((line) => line.trim() !== '');
}

/** ECB の csvdata(列 TIME_PERIOD・OBS_VALUE)。各行がそのまま変更点。日付の昇順。 */
export function parseEcbPolicyRateCsv(text: string): PolicyRateSeriesResult {
  const rows = lines(text);
  const header = rows[0] ? splitCsvLine(rows[0]) : [];
  const dateCol = header.indexOf('TIME_PERIOD');
  const valueCol = header.indexOf('OBS_VALUE');
  const result: PolicyRateSeriesResult = { points: [], skipped: [] };
  if (dateCol < 0 || valueCol < 0) {
    result.skipped.push({ effectiveOn: null, reason: 'NO_HEADER' });
    return result;
  }
  const byDate = new Map<string, number>();
  const conflicted = new Set<string>();
  for (const row of rows.slice(1)) {
    const cells = splitCsvLine(row);
    const date = validDate((cells[dateCol] ?? '').trim());
    if (!date) {
      result.skipped.push({ effectiveOn: null, reason: 'DATE_INVALID' });
      continue;
    }
    const value = parseRate(cells[valueCol]);
    if (value === null || !Number.isFinite(value) || value < -5 || value > 50) {
      result.skipped.push({ effectiveOn: date, reason: 'VALUE_INVALID' });
      continue;
    }
    const existing = byDate.get(date);
    if (existing !== undefined && existing !== value) conflicted.add(date);
    byDate.set(date, value);
  }
  for (const date of conflicted) {
    byDate.delete(date);
    result.skipped.push({ effectiveOn: date, reason: 'DUPLICATE_DATE' });
  }
  result.points = [...byDate.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([effectiveOn, ratePercent]) => ({ effectiveOn, ratePercent }));
  return result;
}

/** 日銀の API の CSV(列 SURVEY_DATES = YYYYMMDD・VALUES)。日次の系列から変更点だけを取り出す(窓の最初の観測は入れない)。 */
export function parseBojPolicyRateCsv(text: string): PolicyRateSeriesResult {
  const rows = lines(text);
  const headerIndex = rows.findIndex((row) => row.startsWith('SERIES_CODE,'));
  const result: PolicyRateSeriesResult = { points: [], skipped: [] };
  if (headerIndex < 0) {
    result.skipped.push({ effectiveOn: null, reason: 'NO_HEADER' });
    return result;
  }
  const header = splitCsvLine(rows[headerIndex]!);
  const dateCol = header.indexOf('SURVEY_DATES');
  const valueCol = header.indexOf('VALUES');
  if (dateCol < 0 || valueCol < 0) {
    result.skipped.push({ effectiveOn: null, reason: 'NO_HEADER' });
    return result;
  }
  const daily: { date: string; value: number }[] = [];
  for (const row of rows.slice(headerIndex + 1)) {
    const cells = splitCsvLine(row);
    const raw = (cells[dateCol] ?? '').trim();
    const date = /^\d{8}$/.test(raw) ? validDate(`${raw.slice(0, 4)}-${raw.slice(4, 6)}-${raw.slice(6, 8)}`) : null;
    if (!date) {
      result.skipped.push({ effectiveOn: null, reason: 'DATE_INVALID' });
      continue;
    }
    const value = parseRate(cells[valueCol]);
    if (value === null) continue; // 系列の欠け(null)。前の値で埋めない。
    if (!Number.isFinite(value) || value < -5 || value > 50) {
      result.skipped.push({ effectiveOn: date, reason: 'VALUE_INVALID' });
      continue;
    }
    daily.push({ date, value });
  }
  result.points = dailyChangePoints(daily);
  return result;
}

/**
 * 日次の系列 → 変更点(値が前の安定した値と違う最初の日)。窓の最初の観測は基準で、変更点として入れない。
 * 新しい値が **連続する 2 回の観測** で続いたときだけ変更点にする(X, Y, X のような 1 日だけの異常値を恒久的な 2 つの変更点にしない)。
 * 系列の最後の観測が新しい値の 1 回目のときは、まだ確定させない(次の取り込みで、変更日 = その最初の日のまま確定する)。
 */
function dailyChangePoints(daily: { date: string; value: number }[]): PolicyRateChangePoint[] {
  const sorted = [...daily].sort((a, b) => a.date.localeCompare(b.date));
  const points: PolicyRateChangePoint[] = [];
  let stable = sorted[0]?.value;
  for (let i = 1; i < sorted.length; i++) {
    const current = sorted[i]!;
    if (current.value === stable) continue;
    if (sorted[i + 1]?.value === current.value) {
      points.push({ effectiveOn: current.date, ratePercent: current.value });
      stable = current.value;
    }
  }
  return points;
}

const MONTHS: Readonly<Record<string, string>> = {
  Jan: '01',
  Feb: '02',
  Mar: '03',
  Apr: '04',
  May: '05',
  Jun: '06',
  Jul: '07',
  Aug: '08',
  Sep: '09',
  Oct: '10',
  Nov: '11',
  Dec: '12',
};

/** BoE の CSV(列 DATE = 'DD Mon YYYY'、IUDBEDR)。日次の系列から変更点だけを取り出す(窓の最初の観測は入れない)。 */
export function parseBoePolicyRateCsv(text: string): PolicyRateSeriesResult {
  const rows = lines(text);
  const result: PolicyRateSeriesResult = { points: [], skipped: [] };
  const header = rows[0] ? splitCsvLine(rows[0]) : [];
  const dateCol = header.indexOf('DATE');
  const valueCol = header.indexOf('IUDBEDR');
  if (dateCol < 0 || valueCol < 0) {
    result.skipped.push({ effectiveOn: null, reason: 'NO_HEADER' });
    return result;
  }
  const daily: { date: string; value: number }[] = [];
  for (const row of rows.slice(1)) {
    const cells = splitCsvLine(row);
    const match = /^(\d{1,2}) ([A-Z][a-z]{2}) (\d{4})$/.exec((cells[dateCol] ?? '').trim());
    const month = match ? MONTHS[match[2]!] : undefined;
    const date = match && month ? validDate(`${match[3]}-${month}-${match[1]!.padStart(2, '0')}`) : null;
    if (!date) {
      result.skipped.push({ effectiveOn: null, reason: 'DATE_INVALID' });
      continue;
    }
    const value = parseRate(cells[valueCol]);
    if (value === null) continue;
    if (!Number.isFinite(value) || value < -5 || value > 50) {
      result.skipped.push({ effectiveOn: date, reason: 'VALUE_INVALID' });
      continue;
    }
    daily.push({ date, value });
  }
  result.points = dailyChangePoints(daily);
  return result;
}

/** BoC Valet の CSV。OBSERVATIONS の表(列 date, V39079)だけを読み、REVISIONS の表(値の改訂の印)は読まない。 */
export function parseBocPolicyRateCsv(text: string): PolicyRateSeriesResult {
  const all = text.replace(/^\uFEFF/, '').split(/\r?\n/);
  const start = all.findIndex((line) => line.trim() === '"OBSERVATIONS"');
  const result: PolicyRateSeriesResult = { points: [], skipped: [] };
  const header = start >= 0 ? splitCsvLine(all[start + 1] ?? '') : [];
  const dateCol = header.indexOf('date');
  const valueCol = header.indexOf('V39079');
  if (dateCol < 0 || valueCol < 0) {
    result.skipped.push({ effectiveOn: null, reason: 'NO_HEADER' });
    return result;
  }
  const daily: { date: string; value: number }[] = [];
  for (const row of all.slice(start + 2)) {
    // 表の終わり(次は REVISIONS)。空行が欠けていても REVISIONS の見出しで止める。
    if (row.trim() === '' || /^"?REVISIONS"?$/.test(row.trim())) break;
    const cells = splitCsvLine(row);
    const date = validDate((cells[dateCol] ?? '').trim());
    if (!date) {
      result.skipped.push({ effectiveOn: null, reason: 'DATE_INVALID' });
      continue;
    }
    const value = parseRate(cells[valueCol]);
    if (value === null) continue;
    if (!Number.isFinite(value) || value < -5 || value > 50) {
      result.skipped.push({ effectiveOn: date, reason: 'VALUE_INVALID' });
      continue;
    }
    daily.push({ date, value });
  }
  result.points = dailyChangePoints(daily);
  return result;
}

export function ecbSeriesSpec(rate: keyof typeof ECB_KEYS): PolicyRateSeriesSpec {
  const key = `B.U2.EUR.4F.KR.${ECB_KEYS[rate]}.LEV`;
  return {
    countryCode: 'EU',
    rateType: rate,
    sourceSeries: `FM.${key}`,
    sourceName: ECB_SOURCE_NAME,
    sourceUrl: `${ECB_BASE}/${key}`,
    fetchUrl: (_startYear, sinceDate) =>
      `${ECB_BASE}/${key}?format=csvdata&detail=dataonly&startPeriod=${sinceDate ?? ECB_START_DATE}`,
    windowed: true,
    parse: parseEcbPolicyRateCsv,
  };
}

const BOJ_API = 'https://www.stat-search.boj.or.jp/api/v1/getDataCode';

export function bojBasicLoanRateSpec(): PolicyRateSeriesSpec {
  const code = 'MADR1Z@D';
  return {
    countryCode: 'JP',
    rateType: 'BASIC_LOAN_RATE',
    sourceSeries: `IR01:${code}`,
    sourceName: BOJ_SOURCE_NAME,
    sourceUrl: `${BOJ_API}?db=IR01&code=${code}`,
    fetchUrl: (startYear) => `${BOJ_API}?format=csv&lang=en&db=IR01&code=${code}&startDate=${startYear}01`,
    parse: parseBojPolicyRateCsv,
  };
}

const BOE_DB = 'https://www.bankofengland.co.uk/boeapps/database/_iadb-fromshowcolumns.asp';

export function boeBankRateSpec(): PolicyRateSeriesSpec {
  const code = 'IUDBEDR';
  return {
    countryCode: 'GB',
    rateType: 'BANK_RATE',
    sourceSeries: `BOE-IADB:${code}`,
    sourceName: BOE_SOURCE_NAME,
    sourceUrl: `${BOE_DB}?SeriesCodes=${code}`,
    fetchUrl: () =>
      `${BOE_DB}?csv.x=yes&Datefrom=${BOE_START_DATE}&Dateto=now&SeriesCodes=${code}&CSVF=TN&UsingCodes=Y&VPD=Y&VFD=N`,
    parse: parseBoePolicyRateCsv,
  };
}

const BOC_VALET = 'https://www.bankofcanada.ca/valet/observations';

export function bocOvernightTargetSpec(): PolicyRateSeriesSpec {
  const code = 'V39079';
  return {
    countryCode: 'CA',
    rateType: 'OVERNIGHT_RATE_TARGET',
    sourceSeries: `VALET:${code}`,
    sourceName: BOC_SOURCE_NAME,
    sourceUrl: `${BOC_VALET}/${code}`,
    fetchUrl: () => `${BOC_VALET}/${code}/csv?start_date=${BOC_START_DATE}`,
    parse: parseBocPolicyRateCsv,
  };
}

export const POLICY_RATE_SERIES: readonly PolicyRateSeriesSpec[] = [
  bojBasicLoanRateSpec(),
  ecbSeriesSpec('DFR'),
  ecbSeriesSpec('MRO'),
  ecbSeriesSpec('MLF'),
  boeBankRateSpec(),
  bocOvernightTargetSpec(),
];

/**
 * 取得元が機械的に取れないと分かっている政策金利(取りに行かない)。ジョブはこれを「失敗」ではなく明示的なスキップ
 * (理由コード付き)として記録する。取れる系列がすべて成功すればジョブは SUCCESS(取れない取得元のせいで
 * 鮮度チェック JOB_FRESHNESS が永遠に ERROR にならない)。取れるはずの系列の失敗は従来どおり PARTIAL/FAILURE。
 * 取得元が使えるようになったら、ここから外して POLICY_RATE_SERIES に系列を足す。
 */
export interface UnavailablePolicyRateSource {
  countryCode: string;
  rateType: string;
  reasonCode: 'NOT_INGESTED_SOURCE_BLOCKED';
  reason: string;
}

export const KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES: readonly UnavailablePolicyRateSource[] = [
  {
    countryCode: 'AU',
    rateType: 'CASH_RATE_TARGET',
    reasonCode: 'NOT_INGESTED_SOURCE_BLOCKED',
    reason: 'RBA publishes the history only as Excel and refuses automated requests (403); not fetched.',
  },
];

const HTTP_PROVIDER_NAMES = { JP: 'boj', EU: 'ecb', GB: 'boe', CA: 'boc' } as const;

/** ECB の全期間(2008 年から)の取得は Render から 20 秒で間に合わなかった(2026-12-22)。ECB だけ長くする(再試行はそのまま)。 */
export const ECB_POLICY_RATE_TIMEOUT_MS = 60_000;
/** 記録済みの最新日からこの日数さかのぼって取り直す(遅れて確定した変更・日付の訂正を拾う余裕)。 */
export const POLICY_RATE_WINDOW_DAYS = 60;

/** 記録済みの最新の変更日 → 取得の開始日('YYYY-MM-DD')。行が無ければ undefined(全期間)。 */
export function policyRateWindowStart(latestEffectiveOn: string | null): string | undefined {
  if (!latestEffectiveOn || validDate(latestEffectiveOn) === null) return undefined;
  const ms = Date.parse(`${latestEffectiveOn}T00:00:00Z`) - POLICY_RATE_WINDOW_DAYS * 86_400_000;
  return new Date(ms).toISOString().slice(0, 10);
}

/**
 * 系列を 1 回取る(取れなければ HttpError などを投げる)。日銀の API は 1 回 60,000 点までで、2000 年からの日次(約 1 万点)は 1 回で足りる。
 * 速度制限は公開サイト向けの控えめな設定(PROVIDER_HTTP_SETTINGS.ecb)を日銀・BoE・BoC にも使う。
 * sinceDate は windowed な系列(ECB)だけが使う。窓に該当が無いと ECB は 404 を返すので、窓つきの取得では「変更なし」(空)として扱う。
 */
export async function fetchPolicyRateSeries(
  spec: PolicyRateSeriesSpec,
  deps: HttpClientDeps = {},
  sinceDate?: string,
): Promise<PolicyRateSeriesResult> {
  const settings =
    spec.countryCode === 'EU'
      ? { ...PROVIDER_HTTP_SETTINGS.ecb, timeoutMs: ECB_POLICY_RATE_TIMEOUT_MS }
      : PROVIDER_HTTP_SETTINGS.ecb;
  const http = new HttpClient(HTTP_PROVIDER_NAMES[spec.countryCode], settings, deps);
  const since = spec.windowed ? sinceDate : undefined;
  try {
    return spec.parse(await http.getText(spec.fetchUrl(BOJ_START_YEAR, since), NO_REDIRECT));
  } catch (error) {
    if (since && error instanceof HttpError && error.status === 404) return { points: [], skipped: [] };
    throw error;
  }
}

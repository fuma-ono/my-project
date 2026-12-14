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
 */
import { PROVIDER_HTTP_SETTINGS } from '../config.js';
import { HttpClient, type HttpClientDeps } from '../http.js';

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
  countryCode: 'JP' | 'EU';
  rateType: string;
  /** 利用者向けではなく、ログ・DB の source_series に残す取得元の識別子。 */
  sourceSeries: string;
  /** DB の source(表示名)。 */
  sourceName: string;
  /** DB の source_url(取得に使った API の URL。日付は含めない)。 */
  sourceUrl: string;
  fetchUrl: (startYear: number) => string;
  parse: (text: string) => PolicyRateSeriesResult;
}

export const ECB_SOURCE_NAME = '欧州中央銀行（ECB）';
export const BOJ_SOURCE_NAME = '日本銀行（時系列統計データ検索サイト）';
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
  daily.sort((a, b) => a.date.localeCompare(b.date));
  for (let i = 1; i < daily.length; i++) {
    const current = daily[i]!;
    if (current.value !== daily[i - 1]!.value)
      result.points.push({ effectiveOn: current.date, ratePercent: current.value });
  }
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
    fetchUrl: () => `${ECB_BASE}/${key}?format=csvdata&detail=dataonly&startPeriod=${ECB_START_DATE}`,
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

export const POLICY_RATE_SERIES: readonly PolicyRateSeriesSpec[] = [
  bojBasicLoanRateSpec(),
  ecbSeriesSpec('DFR'),
  ecbSeriesSpec('MRO'),
  ecbSeriesSpec('MLF'),
];

/**
 * 系列を 1 回取る(取れなければ HttpError などを投げる)。日銀の API は 1 回 60,000 点までで、2000 年からの日次(約 1 万点)は 1 回で足りる。
 * 速度制限は公開サイト向けの控えめな設定(PROVIDER_HTTP_SETTINGS.ecb)を日銀にも使う。
 */
export async function fetchPolicyRateSeries(
  spec: PolicyRateSeriesSpec,
  deps: HttpClientDeps = {},
): Promise<PolicyRateSeriesResult> {
  const http = new HttpClient(spec.countryCode === 'JP' ? 'boj' : 'ecb', PROVIDER_HTTP_SETTINGS.ecb, deps);
  return spec.parse(await http.getText(spec.fetchUrl(BOJ_START_YEAR)));
}

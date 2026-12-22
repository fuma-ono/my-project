/**
 * 市場分析(2 か国の比較)の応答を組み立てる純ロジック(R4a)。DB・HTTP は触らない(読み取りは repositories/marketAnalysisRepository.ts、
 * 経路は routes/marketAnalysis.ts)。
 *
 * 原則(オーナー指示 2026-12-14):
 *  - 本物の値と推定値を混ぜない。すべての値に出所(provenance: source_name・as_of・fetched_at・is_estimate)を付ける。
 *    is_estimate は型で `false` に固定(推定値はこの応答に載せない。予想(forecast)・確率・AI の文・価格由来の値は一切含めない)。
 *  - 値が無い項目は、0・空欄で埋めず `{ status: 'MISSING', reason: { code, message } }` にする(項目ごとに理由が付く)。
 *  - 2 つの値の差(変化幅・方向)は、公式の値どうしの計算(is_derived: true)で、独立した計算結果として明示する(ECB R3)。
 */
import {
  type Attribution,
  BOC_ATTRIBUTION,
  BOE_ATTRIBUTION,
  ECB_ATTRIBUTION,
  nyFedAttribution,
  attributionForIndicator,
} from './attribution.js';

// ---------------------------------------------------------------------------
// ペア → 2 か国・地域
// ---------------------------------------------------------------------------
export type MarketRegionCode = 'US' | 'JP' | 'EU' | 'GB' | 'AU' | 'CA';

/** 比較の 1 行(指標の種類)。indicatorCode が null = 指標が未登録(取り込みも無い)。 */
export interface MacroSlot {
  key:
    | 'CPI'
    | 'CORE_CPI'
    | 'CPI_TRIM'
    | 'CPI_MEDIAN'
    | 'PCE'
    | 'CORE_PCE'
    | 'UNEMPLOYMENT'
    | 'EMPLOYMENT'
    | 'GDP'
    | 'RETAIL_SALES'
    | 'WAGES'
    | 'ISM_MANUFACTURING'
    | 'ISM_SERVICES';
  label: string;
  indicatorCode: string | null;
}

export type PolicySourceKind =
  | { kind: 'FOMC_RANGE' }
  | { kind: 'POLICY_RATES_TABLE'; countryCode: string; rateType: string; label: string; note: string | null }
  /** 政策金利の保存先(policy_rates)に、この国の系列が無い。値は作らず、理由つきの「準備中」にする。 */
  | { kind: 'NOT_INGESTED'; rateType: string; label: string; message: string };

export interface MarketRegion {
  code: MarketRegionCode;
  currency: string;
  centralBank: string;
  /** 次回会合(economic_events)の指標コード。null = 会合の予定が未登録。 */
  meetingIndicatorCode: string | null;
  policy: PolicySourceKind;
  macro: readonly MacroSlot[];
}

const NOT_REGISTERED_SLOTS = {
  PCE: { key: 'PCE', label: 'PCE', indicatorCode: null },
  GDP: { key: 'GDP', label: 'GDP', indicatorCode: null },
} as const;

export const MARKET_REGIONS: Readonly<Record<MarketRegionCode, MarketRegion>> = {
  US: {
    code: 'US',
    currency: 'USD',
    centralBank: '米連邦準備制度理事会(FRB)',
    meetingIndicatorCode: 'US_FOMC',
    policy: { kind: 'FOMC_RANGE' },
    macro: [
      { key: 'CPI', label: 'CPI', indicatorCode: 'US_CPI' },
      { key: 'CORE_CPI', label: 'コアCPI', indicatorCode: 'US_CORE_CPI' },
      { key: 'PCE', label: 'PCE', indicatorCode: 'US_PCE' },
      { key: 'CORE_PCE', label: 'コアPCE', indicatorCode: 'US_CORE_PCE' },
      { key: 'UNEMPLOYMENT', label: '失業率', indicatorCode: 'US_UNEMPLOYMENT_RATE' },
      { key: 'EMPLOYMENT', label: '非農業雇用者数', indicatorCode: 'US_NFP' },
      { key: 'GDP', label: 'GDP', indicatorCode: 'US_GDP' },
      { key: 'ISM_MANUFACTURING', label: 'ISM製造業', indicatorCode: 'US_ISM_MANUFACTURING' },
      { key: 'ISM_SERVICES', label: 'ISMサービス業', indicatorCode: 'US_ISM_SERVICES' },
    ],
  },
  JP: {
    code: 'JP',
    currency: 'JPY',
    centralBank: '日本銀行(BOJ)',
    meetingIndicatorCode: 'BOJ_RATE',
    policy: {
      kind: 'POLICY_RATES_TABLE',
      countryCode: 'JP',
      rateType: 'BASIC_LOAN_RATE',
      label: '基準貸付利率(日銀)',
      note: '日銀の政策金利(無担保コールレート・オーバーナイト物の誘導目標)ではなく、日銀が時系列 API で公表している基準割引率および基準貸付利率です。誘導目標は公表文書(PDF)のみで、構造化された公式の系列がないため取り込んでいません。',
    },
    macro: [
      { key: 'CPI', label: 'CPI', indicatorCode: 'JP_CPI' },
      NOT_REGISTERED_SLOTS.PCE,
      { key: 'UNEMPLOYMENT', label: '失業率', indicatorCode: 'JP_UNEMPLOYMENT_RATE' },
      { key: 'GDP', label: 'GDP', indicatorCode: 'JP_GDP' },
    ],
  },
  EU: {
    code: 'EU',
    currency: 'EUR',
    centralBank: '欧州中央銀行(ECB)',
    meetingIndicatorCode: 'EU_ECB_RATE',
    policy: {
      kind: 'POLICY_RATES_TABLE',
      countryCode: 'EU',
      rateType: 'DFR',
      label: 'ECB預金ファシリティ金利',
      note: null,
    },
    macro: [
      { key: 'CPI', label: 'HICP', indicatorCode: 'EU_HICP' },
      NOT_REGISTERED_SLOTS.PCE,
      { key: 'UNEMPLOYMENT', label: '失業率', indicatorCode: 'EU_UNEMPLOYMENT_RATE' },
      { key: 'GDP', label: 'GDP', indicatorCode: 'EU_GDP' },
    ],
  },
  GB: {
    code: 'GB',
    currency: 'GBP',
    centralBank: 'イングランド銀行(BoE)',
    meetingIndicatorCode: 'GB_BOE_RATE',
    policy: {
      kind: 'POLICY_RATES_TABLE',
      countryCode: 'GB',
      rateType: 'BANK_RATE',
      label: 'BoE 政策金利(Bank Rate)',
      note: null,
    },
    macro: [
      { key: 'CPI', label: 'CPI', indicatorCode: 'GB_CPI' },
      { key: 'CORE_CPI', label: 'コアCPI', indicatorCode: 'GB_CORE_CPI' },
      { key: 'UNEMPLOYMENT', label: '失業率', indicatorCode: 'GB_UNEMPLOYMENT_RATE' },
      { key: 'GDP', label: 'GDP(前月比)', indicatorCode: 'GB_GDP_MOM' },
      { key: 'RETAIL_SALES', label: '小売売上高(前月比)', indicatorCode: 'GB_RETAIL_SALES_MOM' },
    ],
  },
  AU: {
    code: 'AU',
    currency: 'AUD',
    centralBank: 'オーストラリア準備銀行(RBA)',
    meetingIndicatorCode: 'AU_RBA_RATE',
    policy: {
      kind: 'NOT_INGESTED',
      rateType: 'CASH_RATE_TARGET',
      label: 'RBA キャッシュレート',
      message:
        'オーストラリア準備銀行の政策金利は、公式の履歴が Excel のみで機械的に取得できないため、未取り込みです。',
    },
    macro: [
      { key: 'CPI', label: 'CPI', indicatorCode: 'AU_CPI' },
      { key: 'UNEMPLOYMENT', label: '失業率', indicatorCode: 'AU_UNEMPLOYMENT_RATE' },
      { key: 'WAGES', label: '賃金指数(前期比)', indicatorCode: 'AU_WPI_QOQ' },
    ],
  },
  CA: {
    code: 'CA',
    currency: 'CAD',
    centralBank: 'カナダ銀行(BoC)',
    meetingIndicatorCode: 'CA_BOC_RATE',
    policy: {
      kind: 'POLICY_RATES_TABLE',
      countryCode: 'CA',
      rateType: 'OVERNIGHT_RATE_TARGET',
      label: 'BoC 翌日物金利',
      note: null,
    },
    macro: [
      { key: 'CPI', label: 'CPI', indicatorCode: 'CA_CPI' },
      { key: 'CPI_TRIM', label: 'CPI トリム', indicatorCode: 'CA_CPI_TRIM' },
      { key: 'CPI_MEDIAN', label: 'CPI 中央値', indicatorCode: 'CA_CPI_MEDIAN' },
      { key: 'UNEMPLOYMENT', label: '失業率', indicatorCode: 'CA_UNEMPLOYMENT_RATE' },
    ],
  },
};

const CURRENCY_TO_REGION: Readonly<Record<string, MarketRegionCode>> = {
  USD: 'US',
  JPY: 'JP',
  EUR: 'EU',
  GBP: 'GB',
  AUD: 'AU',
  CAD: 'CA',
};

/** 対応するペア。足すときは通貨が CURRENCY_TO_REGION にあればよい(新しい国は MARKET_REGIONS と上の表に足す)。 */
export const MARKET_PAIR_SYMBOLS = ['USDJPY', 'EURUSD', 'EURJPY', 'GBPUSD', 'AUDUSD', 'USDCAD'] as const;

export interface MarketPair {
  symbol: string;
  base: MarketRegion;
  quote: MarketRegion;
}

/** 'USDJPY' → 2 か国。対応外のペア・通貨・同じ地域どうしは null(架空の対応を作らない)。 */
export function resolveMarketPair(rawSymbol: string): MarketPair | null {
  const symbol = rawSymbol.trim().toUpperCase();
  if (!(MARKET_PAIR_SYMBOLS as readonly string[]).includes(symbol)) return null;
  const baseRegion = CURRENCY_TO_REGION[symbol.slice(0, 3)];
  const quoteRegion = CURRENCY_TO_REGION[symbol.slice(3)];
  if (!baseRegion || !quoteRegion || baseRegion === quoteRegion) return null;
  return { symbol, base: MARKET_REGIONS[baseRegion], quote: MARKET_REGIONS[quoteRegion] };
}

// ---------------------------------------------------------------------------
// 応答の型
// ---------------------------------------------------------------------------
export type MissingReasonCode =
  | 'INDICATOR_NOT_REGISTERED' // 指標がこの API で未登録(取り込みも無い)
  | 'NOT_INGESTED' // 取り込み先はあるが、まだ行が無い(ジョブ未実行・migration 未適用)
  | 'NO_RELEASE_YET' // 発表済みの行が無い
  | 'VALUE_NOT_PUBLISHED' // 発表済みだが取得元の値が無い
  | 'INSUFFICIENT_HISTORY' // 比べる前の値が無い
  | 'AMBIGUOUS_DIRECTION' // 下限と上限が逆向きに動いた
  | 'NO_SCHEDULED_MEETING' // 今後の会合の予定が無い
  | 'PLAN_LOCKED' // 無料プランの閲覧範囲の外
  | 'TEMPORARILY_UNAVAILABLE'; // 読み取りの失敗(再試行できる)

export interface MissingReason {
  code: MissingReasonCode;
  message: string;
}

export type Field<T> = { status: 'AVAILABLE'; data: T } | { status: 'MISSING'; reason: MissingReason };

export const available = <T>(data: T): Field<T> => ({ status: 'AVAILABLE', data });
export const missing = <T>(code: MissingReasonCode, message: string): Field<T> => ({
  status: 'MISSING',
  reason: { code, message },
});

export interface Provenance {
  source_name: string;
  source_url: string | null;
  /** その値が指す日付(政策金利 = 有効になった日 YYYY-MM-DD、経済指標 = 発表日時 ISO、会合 = 公表日時 ISO)。 */
  as_of: string;
  /** 本アプリが取得・保存した日時(ISO)。分からなければ null。 */
  fetched_at: string | null;
  /** 常に false: 推定値はこの応答に載せない。 */
  is_estimate: false;
  /** fetched_at が古い(STALE_AFTER_HOURS 超)。fetched_at が無ければ false。 */
  is_stale: boolean;
  /** 取得元の規約が求める出典・告知。null = 出典の表示だけ(source_name)。 */
  attribution: Attribution | null;
}

export type PolicyValue =
  { kind: 'POINT'; percent: number } | { kind: 'RANGE'; lower_percent: number; upper_percent: number };

export interface PolicyPoint {
  effective_on: string;
  value: PolicyValue;
  provenance: Provenance;
}

export interface PolicyChange {
  effective_on: string;
  direction: 'HIKE' | 'CUT';
  from: PolicyValue;
  to: PolicyValue;
  /** 前の値と今の値の公式の値どうしの比較(本アプリの計算)。 */
  is_derived: true;
  provenance: Provenance;
}

export interface NextMeeting {
  /** 決定の公表の予定(ISO、UTC)。precision が DATE_ONLY のときは日付だけが公式で、時刻は基準値。 */
  release_at: string;
  release_precision: string;
  is_provisional: boolean;
  /** 日銀・ECB の会合期間(現地の日付)。FOMC は null。 */
  meeting: { start_date: string; end_date: string } | null;
  days_until: number;
  provenance: Provenance;
}

export interface PolicySection {
  label: string;
  rate_type: string;
  /** DECISIONS = 会合ごとの決定(据え置きを含む。FOMC)/ CHANGES = 値が変わった日だけ(日銀・ECB)。 */
  history_kind: 'DECISIONS' | 'CHANGES';
  note: string | null;
  current: Field<PolicyPoint>;
  last_change: Field<PolicyChange>;
  history: Field<{ points: PolicyPoint[]; locked_older_count: number }>;
  next_meeting: Field<NextMeeting>;
}

export interface MacroReading {
  unit: string | null;
  value: number;
  released_at: string;
  /** 対象期間(取得元が持つときだけ。例 '2026-10')。 */
  reference_period: string | null;
  previous: Field<number>;
  change: Field<{ absolute: number; direction: 'UP' | 'DOWN' | 'FLAT'; is_derived: true }>;
  provenance: Provenance;
}

/** 次回の発表予定(economic_events の SCHEDULED。予想値ではなく予定の日時だけ)。 */
export interface NextRelease {
  release_at: string;
  /** DATE_ONLY のときは日付だけが公式(時刻は基準値)。 */
  release_precision: string;
  is_provisional: boolean;
}

export interface MacroRow {
  key: MacroSlot['key'];
  label: string;
  indicator_code: string | null;
  reading: Field<MacroReading>;
  next_release: Field<NextRelease>;
}

export interface CountrySection {
  region: MarketRegionCode;
  currency: string;
  central_bank: string;
  policy_rate: PolicySection;
  macro: MacroRow[];
}

/** policy_rates / FOMC の取り込みが 3 日(72 時間)以上止まっていれば「古い」。 */
export const STALE_AFTER_HOURS = 72;
/** policy_rates: 取り込みジョブ(ingest:policy-rates)の最後の SUCCESS からこの時間を超えたら「古い」。 */
export const POLICY_INGEST_STALE_AFTER_HOURS = 24;
/** 画面の「更新が遅れています」の基準: 関連ジョブの最後の SUCCESS からこの時間を超えたら古い(データ品質チェックの 13 時間と同じ)。 */
export const DATA_AS_OF_STALE_AFTER_HOURS = 13;

export interface DataAsOf {
  /** 関連ジョブの最後の SUCCESS のうち最も古い時刻(ISO)。どれかが未実行・読めないときは null。 */
  as_of: string | null;
  is_stale: boolean;
  stale_after_hours: number;
  jobs: Array<{ job: string; last_success_at: string | null }>;
}

/** 通貨ペアの応答が頼る取り込みジョブ(ingest:policy-rates は日銀・ECB の政策金利、他は国別の発表予定)。 */
const REGION_FRESHNESS_JOBS: Record<MarketRegionCode, string[]> = {
  US: ['ingest:fomc-schedule', 'ingest:us-more-schedules', 'ingest:initial-claims-schedule'],
  JP: ['ingest:policy-rates', 'ingest:boj-ecb-schedule', 'ingest:jp-cpi-schedule'],
  EU: ['ingest:policy-rates', 'ingest:boj-ecb-schedule'],
  GB: ['ingest:gb-au-ca-schedules'],
  AU: ['ingest:gb-au-ca-schedules'],
  CA: ['ingest:gb-au-ca-schedules'],
};

export function freshnessJobsFor(regions: MarketRegionCode[]): string[] {
  return [...new Set(regions.flatMap((r) => REGION_FRESHNESS_JOBS[r]))];
}

/**
 * 応答の鮮度(画面で「最終更新」を出す元)。最も古いジョブで決める(新しい 1 件で古い部分を隠さない)。
 * 1 つでも SUCCESS が無い(未実行・ログが読めない)なら as_of は null・is_stale は true(画面は嘘をつかない)。
 */
export function buildDataAsOf(jobs: Array<{ job: string; lastSuccessAt: string | null }>, now: Date): DataAsOf {
  const times = jobs.map((j) => (j.lastSuccessAt ? Date.parse(j.lastSuccessAt) : NaN));
  const complete = jobs.length > 0 && times.every((t) => Number.isFinite(t));
  const oldest = complete ? Math.min(...times) : null;
  return {
    as_of: oldest === null ? null : new Date(oldest).toISOString(),
    is_stale: oldest === null ? true : now.getTime() - oldest > DATA_AS_OF_STALE_AFTER_HOURS * 3_600_000,
    stale_after_hours: DATA_AS_OF_STALE_AFTER_HOURS,
    jobs: jobs.map((j) => ({ job: j.job, last_success_at: j.lastSuccessAt })),
  };
}

/** 履歴の件数(M4: 約 6 回)。 */
export const HISTORY_LIMIT = 6;

export function provenanceOf(input: {
  sourceName: string;
  sourceUrl: string | null;
  asOf: string;
  fetchedAt: string | null;
  attribution: Attribution | null;
  now: Date;
  /**
   * 取り込みジョブの最後の SUCCESS(ISO)。渡されて読めるときは行の fetched_at ではなくこちらで古さを決める
   * (policy_rates は追記のみで、値が変わらない行の fetched_at は何週間も前のままになるため)。
   */
  ingestLastSuccessAt?: string | null;
}): Provenance {
  const fetched = input.fetchedAt ? Date.parse(input.fetchedAt) : Number.NaN;
  const success = input.ingestLastSuccessAt ? Date.parse(input.ingestLastSuccessAt) : Number.NaN;
  if (Number.isFinite(success)) {
    return {
      source_name: input.sourceName,
      source_url: input.sourceUrl,
      as_of: input.asOf,
      fetched_at: input.fetchedAt,
      is_estimate: false,
      is_stale: input.now.getTime() - success > POLICY_INGEST_STALE_AFTER_HOURS * 3_600_000,
      attribution: input.attribution,
    };
  }
  return {
    source_name: input.sourceName,
    source_url: input.sourceUrl,
    as_of: input.asOf,
    fetched_at: input.fetchedAt,
    is_estimate: false,
    is_stale: Number.isFinite(fetched) ? input.now.getTime() - fetched > STALE_AFTER_HOURS * 3_600_000 : false,
    attribution: input.attribution,
  };
}

// ---------------------------------------------------------------------------
// 政策金利
// ---------------------------------------------------------------------------
export interface PolicyInputRow {
  effectiveOn: string;
  value: PolicyValue;
  sourceName: string;
  sourceUrl: string | null;
  fetchedAt: string | null;
}

function sameValue(a: PolicyValue, b: PolicyValue): boolean {
  if (a.kind === 'POINT' && b.kind === 'POINT') return a.percent === b.percent;
  if (a.kind === 'RANGE' && b.kind === 'RANGE') {
    return a.lower_percent === b.lower_percent && a.upper_percent === b.upper_percent;
  }
  return false;
}

function bounds(value: PolicyValue): [number, number] {
  return value.kind === 'POINT' ? [value.percent, value.percent] : [value.lower_percent, value.upper_percent];
}

/** 前の値 → 今の値の向き。下限・上限が逆向きに動けば null(判定しない)。同じ値なら 'NONE'。 */
export function compareDirection(from: PolicyValue, to: PolicyValue): 'HIKE' | 'CUT' | 'NONE' | null {
  const [fl, fu] = bounds(from);
  const [tl, tu] = bounds(to);
  const lower = Math.sign(tl - fl);
  const upper = Math.sign(tu - fu);
  if (lower === 0 && upper === 0) return 'NONE';
  if (lower >= 0 && upper >= 0) return 'HIKE';
  if (lower <= 0 && upper <= 0) return 'CUT';
  return null;
}

/** 政策金利の出典・告知(取得元の規約が求めるもの)。日銀は出所の明記だけ(null)。 */
export function policyAttributionFor(region: MarketRegionCode, now: Date): Attribution | null {
  if (region === 'US') return nyFedAttribution(now);
  if (region === 'EU') return ECB_ATTRIBUTION;
  if (region === 'GB') return BOE_ATTRIBUTION;
  if (region === 'CA') return BOC_ATTRIBUTION;
  return null;
}

/**
 * 履歴(新しい順)から current・last_change・history を作る。rows は新しい順。
 * `attribution` は取得元の規約が求める出典(ECB・NY連銀。日銀は null = 出所の明記だけ)。
 * `visibleMax` = 無料プランで見られる件数(null = 制限なし)。超えた分は locked_older_count に数える(値は出さない)。
 */
export function buildPolicyHistory(
  rows: readonly PolicyInputRow[],
  options: {
    now: Date;
    attribution: Attribution | null;
    visibleMax: number | null;
    /** DB の表が無い・ジョブ未実行などで、行が無いときの理由。 */
    emptyReason: { code: MissingReasonCode; message: string };
    /** ingest:policy-rates の最後の SUCCESS(ISO)。無い・読めないときは行の fetched_at で判定する。 */
    ingestLastSuccessAt?: string | null;
  },
): Pick<PolicySection, 'current' | 'last_change' | 'history'> {
  const toPoint = (row: PolicyInputRow): PolicyPoint => ({
    effective_on: row.effectiveOn,
    value: row.value,
    provenance: provenanceOf({
      sourceName: row.sourceName,
      sourceUrl: row.sourceUrl,
      asOf: row.effectiveOn,
      fetchedAt: row.fetchedAt,
      attribution: options.attribution,
      now: options.now,
      ...(options.ingestLastSuccessAt !== undefined ? { ingestLastSuccessAt: options.ingestLastSuccessAt } : {}),
    }),
  });
  if (rows.length === 0) {
    return {
      current: missing(options.emptyReason.code, options.emptyReason.message),
      last_change: missing(options.emptyReason.code, options.emptyReason.message),
      history: missing(options.emptyReason.code, options.emptyReason.message),
    };
  }
  const visibleCount = options.visibleMax === null ? rows.length : Math.min(rows.length, options.visibleMax);
  if (visibleCount === 0) {
    const locked = { code: 'PLAN_LOCKED' as const, message: '無料プランでは閲覧できない期間の値です。' };
    return {
      current: missing(locked.code, locked.message),
      last_change: missing(locked.code, locked.message),
      history: missing(locked.code, locked.message),
    };
  }
  const visible = rows.slice(0, visibleCount);
  const shown = visible.slice(0, HISTORY_LIMIT);
  const lockedOlder = Math.min(rows.length, HISTORY_LIMIT) - Math.min(shown.length, HISTORY_LIMIT);

  // last_change: 新しい順に見て、値が今と違う最初の点(今の値に変わった点 = それより新しい側の最も古い点)。
  let lastChange: Field<PolicyChange> = missing(
    'INSUFFICIENT_HISTORY',
    '値が変わった履歴がまだありません(比べる前の値がありません)。',
  );
  for (let i = 0; i + 1 < visible.length; i++) {
    const newer = visible[i]!;
    const older = visible[i + 1]!;
    if (sameValue(newer.value, older.value)) continue;
    const direction = compareDirection(older.value, newer.value);
    lastChange =
      direction === 'HIKE' || direction === 'CUT'
        ? available({
            effective_on: newer.effectiveOn,
            direction,
            from: older.value,
            to: newer.value,
            is_derived: true,
            provenance: toPoint(newer).provenance,
          })
        : missing('AMBIGUOUS_DIRECTION', '下限と上限が逆向きに動いたため、方向を判定しません。');
    break;
  }

  return {
    current: available(toPoint(visible[0]!)),
    last_change: lastChange,
    history: available({ points: shown.map(toPoint), locked_older_count: lockedOlder }),
  };
}

export function buildNextMeeting(
  event: {
    releaseDatetime: string;
    precision: string;
    isProvisional: boolean;
    updatedAt: string | null;
    meeting: { start_date: string; end_date: string } | null;
    sourceName: string;
    sourceUrl: string | null;
  } | null,
  now: Date,
): Field<NextMeeting> {
  if (!event) return missing('NO_SCHEDULED_MEETING', '今後の会合の予定が登録されていません。');
  const releaseAt = Date.parse(event.releaseDatetime);
  const days = Math.ceil((releaseAt - now.getTime()) / 86_400_000);
  return available({
    release_at: event.releaseDatetime,
    release_precision: event.precision,
    is_provisional: event.isProvisional && releaseAt > now.getTime(),
    meeting: event.meeting,
    days_until: Math.max(0, days),
    provenance: provenanceOf({
      sourceName: event.sourceName,
      sourceUrl: event.sourceUrl,
      asOf: event.releaseDatetime,
      fetchedAt: event.updatedAt,
      attribution: null,
      now,
    }),
  });
}

// ---------------------------------------------------------------------------
// 経済指標
// ---------------------------------------------------------------------------
export function buildNextRelease(
  event: { releaseDatetime: string; precision: string; isProvisional: boolean } | null,
  now: Date,
): Field<NextRelease> {
  if (!event) return missing('NO_SCHEDULED_MEETING', '次回の発表予定が登録されていません。');
  return available({
    release_at: event.releaseDatetime,
    release_precision: event.precision,
    is_provisional: event.isProvisional && Date.parse(event.releaseDatetime) > now.getTime(),
  });
}

export interface MacroInput {
  indicatorCode: string;
  unit: string | null;
  sourceName: string | null;
  sourceUrl: string | null;
  /** 発表済みの最新の行。null = 発表済みの行が無い。 */
  latest: {
    releaseDatetime: string;
    actual: number | null;
    previous: number | null;
    snapshotSource: string | null;
    snapshotSourceUrl: string | null;
    capturedAt: string | null;
    referencePeriod: string | null;
  } | null;
}

export function buildMacroRow(
  slot: MacroSlot,
  input: MacroInput | 'NOT_FOUND' | null,
  options: { now: Date; latestVisible: boolean; previousVisible: boolean },
): MacroRow {
  // 次回の発表予定は、呼び出し側(ルート)が economic_events から読んで差し替える。既定は「予定なし」。
  const base = {
    key: slot.key,
    label: slot.label,
    indicator_code: slot.indicatorCode,
    next_release: missing<NextRelease>('NO_SCHEDULED_MEETING', '次回の発表予定が登録されていません。'),
  };
  if (slot.indicatorCode === null) {
    return {
      ...base,
      reading: missing('INDICATOR_NOT_REGISTERED', `${slot.label} は指標として未登録のため、データがありません。`),
    };
  }
  if (input === 'NOT_FOUND' || input === null) {
    return {
      ...base,
      reading: missing(
        'INDICATOR_NOT_REGISTERED',
        `${slot.label}(${slot.indicatorCode})はこの環境に登録がありません。`,
      ),
    };
  }
  if (!input.latest) {
    return { ...base, reading: missing('NO_RELEASE_YET', `${slot.label} の発表済みの値がまだありません。`) };
  }
  if (input.latest.actual === null) {
    return { ...base, reading: missing('VALUE_NOT_PUBLISHED', `${slot.label} の最新の発表に値がありません。`) };
  }
  if (!options.latestVisible) {
    return { ...base, reading: missing('PLAN_LOCKED', '無料プランでは閲覧できない期間の値です。') };
  }
  const latest = input.latest;
  const actual = latest.actual as number;
  const previous: Field<number> = !options.previousVisible
    ? missing('PLAN_LOCKED', '無料プランでは閲覧できない期間の値です。')
    : latest.previous === null
      ? missing('INSUFFICIENT_HISTORY', '前回の値が取得元にありません。')
      : available(latest.previous);
  const change: MacroReading['change'] =
    previous.status === 'AVAILABLE'
      ? available({
          absolute: Math.round((actual - previous.data) * 1e6) / 1e6,
          direction: actual > previous.data ? 'UP' : actual < previous.data ? 'DOWN' : 'FLAT',
          is_derived: true,
        })
      : missing(
          previous.reason.code,
          previous.reason.code === 'PLAN_LOCKED'
            ? previous.reason.message
            : '前回の値がないため、変化を計算できません。',
        );
  return {
    ...base,
    reading: available({
      unit: input.unit,
      value: actual,
      released_at: latest.releaseDatetime,
      reference_period: latest.referencePeriod,
      previous,
      change,
      provenance: provenanceOf({
        sourceName: latest.snapshotSource ?? input.sourceName ?? '(出典なし)',
        sourceUrl: latest.snapshotSourceUrl ?? input.sourceUrl,
        asOf: latest.releaseDatetime,
        fetchedAt: latest.capturedAt,
        attribution: attributionForIndicator(input.indicatorCode),
        now: options.now,
      }),
    }),
  };
}

import type { FastifyInstance } from 'fastify';
import { FEATURE_CODES } from '../authorization/entitlements.js';
import { requireEntitlementAndResolvePlan } from '../authorization/plan.js';
import {
  buildDataAsOf,
  buildMacroRow,
  type DataAsOf,
  freshnessJobsFor,
  buildNextRelease,
  type MacroRow,
  type NextRelease,
  buildNextMeeting,
  buildPolicyHistory,
  type CountrySection,
  type Field,
  type NextMeeting,
  HISTORY_LIMIT,
  type MarketRegion,
  type MarketPair,
  type MissingReasonCode,
  policyAttributionFor,
  type PolicySection,
  resolveMarketPair,
  missing,
  MARKET_PAIR_SYMBOLS,
} from '../domain/marketAnalysis.js';
import { pastReleasesMaxFor } from '../domain/pastReleaseAccess.js';
import type { Plan } from '../domain/planLimits.js';
import { ApiError } from '../errors/ApiError.js';
import {
  getFomcDecisionRows,
  getIndicatorBriefs,
  getLatestReleasedReading,
  getNextMeetingEvent,
  getNextScheduledRelease,
  getPolicyRateRows,
  type IndicatorBrief,
} from '../repositories/marketAnalysisRepository.js';
import { createIngestionLogReader } from '../repositories/ingestionRepository.js';
import { POLICY_RATES_JOB } from '../ingestion/pipelines/policyRates.js';
import { TtlCache } from '../utils/ttlCache.js';

/** クライアントが再利用してよい秒数(Cache-Control)。値の更新は日次〜月次なので短くてよい。 */
export const MARKET_ANALYSIS_CLIENT_MAX_AGE_SECONDS = 300;
/** サーバー内のキャッシュの秒数(同じペア・同じプランへの連続リクエストで DB を読み直さない)。 */
export const MARKET_ANALYSIS_SERVER_TTL_SECONDS = 60;

const UNAVAILABLE = {
  code: 'TEMPORARILY_UNAVAILABLE' as MissingReasonCode,
  message: '一時的に読み取れませんでした。しばらくしてからやり直してください。',
};

type Logger = { warn: (obj: unknown, msg?: string) => void };

async function guarded<T>(log: Logger, what: string, run: () => Promise<T>, fallback: () => T): Promise<T> {
  try {
    return await run();
  } catch (error) {
    log.warn({ err: error, section: what }, 'market-analysis: section unavailable');
    return fallback();
  }
}

async function buildPolicySection(
  app: FastifyInstance,
  region: MarketRegion,
  brief: IndicatorBrief | undefined,
  plan: Plan,
  now: Date,
  log: Logger,
): Promise<PolicySection> {
  const supabase = app.supabase;
  const attribution = policyAttributionFor(region.code, now);
  const visibleMax = pastReleasesMaxFor(plan);
  const policy = region.policy;
  const unavailable = () => ({
    current: missing<never>(UNAVAILABLE.code, UNAVAILABLE.message),
    last_change: missing<never>(UNAVAILABLE.code, UNAVAILABLE.message),
    history: missing<never>(UNAVAILABLE.code, UNAVAILABLE.message),
  });

  const nextMeeting = await guarded<Field<NextMeeting>>(
    log,
    `${region.code}.next_meeting`,
    async () =>
      brief
        ? buildNextMeeting(await getNextMeetingEvent(supabase, brief, now), now)
        : missing(
            'INDICATOR_NOT_REGISTERED',
            region.meetingIndicatorCode
              ? `${region.meetingIndicatorCode} はこの環境に登録がありません。`
              : `${region.centralBank}の会合日程は、まだ登録がありません。`,
          ),
    () => missing(UNAVAILABLE.code, UNAVAILABLE.message),
  );

  if (policy.kind === 'NOT_INGESTED') {
    const notIngested = () => missing<never>('NOT_INGESTED', policy.message);
    return {
      label: policy.label,
      rate_type: policy.rateType,
      history_kind: 'CHANGES',
      note: null,
      current: notIngested(),
      last_change: notIngested(),
      history: notIngested(),
      next_meeting: nextMeeting,
    };
  }

  if (policy.kind === 'FOMC_RANGE') {
    const history = await guarded(
      log,
      'US.policy_history',
      async () => {
        if (!brief) {
          return buildPolicyHistory([], {
            now,
            attribution,
            visibleMax,
            emptyReason: { code: 'INDICATOR_NOT_REGISTERED', message: 'FOMC の指標がこの環境に登録がありません。' },
          });
        }
        // 履歴 +1 件(直近の変化を見つけるため)。無料プランの閲覧範囲は buildPolicyHistory が適用する。
        const { rows } = await getFomcDecisionRows(supabase, brief.id, HISTORY_LIMIT + 1);
        return buildPolicyHistory(rows, {
          now,
          attribution,
          visibleMax,
          emptyReason: { code: 'NOT_INGESTED', message: 'FOMC の政策金利の記録がまだありません。' },
        });
      },
      unavailable,
    );
    return {
      label: 'FF金利誘導目標レンジ(FOMC)',
      rate_type: 'TARGET_RANGE',
      history_kind: 'DECISIONS',
      note: null,
      ...history,
      next_meeting: nextMeeting,
    };
  }

  const history = await guarded(
    log,
    `${region.code}.policy_history`,
    async () => {
      const { rows, tableMissing } = await getPolicyRateRows(
        supabase,
        policy.countryCode,
        policy.rateType,
        HISTORY_LIMIT + 1,
      );
      // policy_rates は追記のみ: 値が変わらない行の fetched_at は古いままなので、古さは取り込みジョブの最後の SUCCESS で決める。
      // ログを読めない・まだ SUCCESS が無いときは null(従来の fetched_at の規則に戻る)。
      let ingestLastSuccessAt: string | null = null;
      try {
        ingestLastSuccessAt = await createIngestionLogReader(supabase).latestSuccessAt(POLICY_RATES_JOB);
      } catch (error) {
        log.warn({ err: error }, 'market-analysis: ingestion log unavailable; using fetched_at for staleness');
      }
      return buildPolicyHistory(rows, {
        now,
        attribution,
        ingestLastSuccessAt,
        // 日銀・ECB の履歴は FREE の過去の発表の制限(FOMC と同じ「直近 N 回」)に合わせる。
        visibleMax,
        emptyReason: {
          code: 'NOT_INGESTED',
          message: tableMissing
            ? '政策金利の保存先がまだ準備できていません。'
            : '政策金利の取り込みがまだ行われていません。',
        },
      });
    },
    unavailable,
  );
  return {
    label: policy.label,
    rate_type: policy.rateType,
    history_kind: 'CHANGES',
    note: policy.note,
    ...history,
    next_meeting: nextMeeting,
  };
}

async function buildCountry(
  app: FastifyInstance,
  region: MarketRegion,
  briefs: Map<string, IndicatorBrief>,
  plan: Plan,
  now: Date,
  log: Logger,
): Promise<CountrySection> {
  const max = pastReleasesMaxFor(plan);
  const options = { now, latestVisible: max === null || max >= 1, previousVisible: max === null || max >= 2 };
  const macro = await Promise.all(
    region.macro.map(async (slot) => {
      const fallback = () => ({
        key: slot.key,
        label: slot.label,
        indicator_code: slot.indicatorCode,
        reading: missing<never>(UNAVAILABLE.code, UNAVAILABLE.message),
        next_release: missing<never>(UNAVAILABLE.code, UNAVAILABLE.message),
      });
      if (slot.indicatorCode === null) return buildMacroRow(slot, null, options);
      const brief = briefs.get(slot.indicatorCode);
      if (!brief) return buildMacroRow(slot, 'NOT_FOUND', options);
      const row: MacroRow = await guarded(
        log,
        `${region.code}.macro.${slot.indicatorCode}`,
        async () => buildMacroRow(slot, await getLatestReleasedReading(app.supabase, brief), options),
        fallback,
      );
      // 次回の発表予定は値の有無と別に読む(値が未取り込みでも予定は出せる)。
      row.next_release = await guarded<Field<NextRelease>>(
        log,
        `${region.code}.next_release.${slot.indicatorCode}`,
        async () => buildNextRelease(await getNextScheduledRelease(app.supabase, brief, now), now),
        () => missing(UNAVAILABLE.code, UNAVAILABLE.message),
      );
      return row;
    }),
  );
  return {
    region: region.code,
    currency: region.currency,
    central_bank: region.centralBank,
    policy_rate: await buildPolicySection(
      app,
      region,
      region.meetingIndicatorCode ? briefs.get(region.meetingIndicatorCode) : undefined,
      plan,
      now,
      log,
    ),
    macro,
  };
}

export interface MarketAnalysisResponse {
  data: {
    pair: { symbol: string; base_currency: string; quote_currency: string };
    countries: [CountrySection, CountrySection];
    meta: {
      generated_at: string;
      /** 値の出所と性質の宣言(この応答は公式の値だけ)。 */
      contains_estimates: false;
      contains_probabilities: false;
      contains_ai_generated_text: false;
      contains_price_derived_values: false;
      plan: Plan;
      /** 取り込みの鮮度(追加フィールド。古いクライアントは無視する)。 */
      data_as_of: DataAsOf;
    };
    cache: { client_max_age_seconds: number; server_ttl_seconds: number };
  };
}

export async function buildMarketAnalysis(
  app: FastifyInstance,
  pair: MarketPair,
  plan: Plan,
  now: Date,
  log: Logger,
): Promise<MarketAnalysisResponse> {
  const codes = [pair.base, pair.quote].flatMap((region) => [
    ...(region.meetingIndicatorCode ? [region.meetingIndicatorCode] : []),
    ...region.macro.flatMap((slot) => (slot.indicatorCode ? [slot.indicatorCode] : [])),
  ]);
  const briefs = await getIndicatorBriefs(app.supabase, codes);
  const [base, quote] = await Promise.all([
    buildCountry(app, pair.base, briefs, plan, now, log),
    buildCountry(app, pair.quote, briefs, plan, now, log),
  ]);
  const reader = createIngestionLogReader(app.supabase);
  const jobs = await Promise.all(
    freshnessJobsFor([pair.base.code, pair.quote.code]).map(async (job) => ({
      job,
      lastSuccessAt: await reader.latestSuccessAt(job).catch((error: unknown) => {
        log.warn({ err: error, job }, 'market-analysis: ingestion log unavailable for data_as_of');
        return null;
      }),
    })),
  );
  return {
    data: {
      pair: { symbol: pair.symbol, base_currency: pair.base.currency, quote_currency: pair.quote.currency },
      countries: [base, quote],
      meta: {
        generated_at: now.toISOString(),
        contains_estimates: false,
        contains_probabilities: false,
        contains_ai_generated_text: false,
        contains_price_derived_values: false,
        plan,
        data_as_of: buildDataAsOf(jobs, now),
      },
      cache: {
        client_max_age_seconds: MARKET_ANALYSIS_CLIENT_MAX_AGE_SECONDS,
        server_ttl_seconds: MARKET_ANALYSIS_SERVER_TTL_SECONDS,
      },
    },
  };
}

/**
 * GET /market-analysis/pairs/{symbol} — 通貨ペアを構成する 2 か国・地域の金融政策と経済指標を 1 回で返す(R4a)。
 * 認証は他の /api/v1 と同じ(JWT)・VIEW_BASIC_EVENT。価格・確率・AI・推定値は含まない(domain/marketAnalysis.ts)。
 * 対応外のペアは 404 FX_PAIR_NOT_FOUND(対応: MARKET_PAIR_SYMBOLS)。
 */
export function registerMarketAnalysisRoutes(app: FastifyInstance): void {
  const cache = new TtlCache<MarketAnalysisResponse>(MARKET_ANALYSIS_SERVER_TTL_SECONDS * 1000);

  app.get<{ Params: { symbol: string } }>('/market-analysis/pairs/:symbol', async (request, reply) => {
    const plan = await requireEntitlementAndResolvePlan(app.supabase, request.user!.id, FEATURE_CODES.VIEW_BASIC_EVENT);
    const pair = resolveMarketPair(request.params.symbol);
    if (!pair) {
      throw new ApiError('FX_PAIR_NOT_FOUND', 'Market analysis is not available for this currency pair.', {
        supported_symbols: MARKET_PAIR_SYMBOLS,
      });
    }
    const key = `${pair.symbol}:${plan}`;
    let body = cache.get(key);
    if (!body) {
      body = await buildMarketAnalysis(app, pair, plan, new Date(), request.log);
      // 一部が一時的に読めなかった応答はキャッシュしない(次のリクエストで取り直す)。
      if (!JSON.stringify(body).includes('"TEMPORARILY_UNAVAILABLE"')) cache.set(key, body);
    }
    void reply.header('Cache-Control', `private, max-age=${MARKET_ANALYSIS_CLIENT_MAX_AGE_SECONDS}`);
    return body;
  });
}

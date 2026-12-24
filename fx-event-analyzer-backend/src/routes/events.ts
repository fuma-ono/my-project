import type { FastifyInstance } from 'fastify';
import { createRouteDataAsOf } from './eventDataAsOf.js';
import {
  attributionForIndicator,
  isCaCoreCpiIndicator,
  nyFedAttribution,
  type Attribution,
} from '../domain/attribution.js';
import type { DataAsOf } from '../domain/marketAnalysis.js';
import { valueDecimalsForIndicator } from '../domain/valueDecimals.js';
import { resolveReactionState } from '../domain/reactionState.js';
import { chartWindow } from '../domain/chartWindow.js';
import { ApiError } from '../errors/ApiError.js';
import { FEATURE_CODES } from '../authorization/entitlements.js';
import { requireEntitlementAndResolvePlan } from '../authorization/plan.js';
import { priceFeaturesEnabled, requirePriceFeatures } from '../authorization/priceFeatures.js';
import { isPolicyRateLockedForPlan } from '../authorization/policyRateAccess.js';
import {
  countRevisions,
  getEventById,
  getEventMeetingRow,
  getLatestExplanation,
  getFomcPolicyDecision,
  getReleaseSnapshot,
  getSnapshotVerificationSource,
  listRevisions,
  type EventRow,
} from '../repositories/eventsRepository.js';
import {
  requireUnlockedEvent,
  requireUnlockedEventForPlan,
  resolvePastReleaseAccessForPlan,
} from '../authorization/pastReleaseAccess.js';
import {
  accessFields,
  LOCKED,
  LOCKED_ANALYSIS_STATUS,
  LOCKED_REVISION_STATUS,
  nullFields,
  PREVIOUS_REVISION_FIELD,
  PREVIOUS_VALUE_FIELDS,
  RELEASE_VALUE_FIELDS,
} from '../domain/pastReleaseAccess.js';
import { listRelatedFxPairs } from '../repositories/indicatorsRepository.js';
import { listActiveFxPairs } from '../repositories/fxPairsRepository.js';
import {
  getFxPairById,
  getReaction,
  listChartPrices,
  listReactionsForPair,
  listReactionsForPairsAndTimeframes,
  listReactionsForTimeframe,
} from '../repositories/reactionsRepository.js';
import { buildMajorFxReactions, MAJOR_FX_REACTION_TIMEFRAMES, selectMajorFxPairs } from '../domain/majorFxReactions.js';
import {
  availableTimeframes,
  mapEventDataStatus,
  resolveTimeframeAnalysisStatus,
  type EconomicEventDbStatus,
  type ReleaseDatetimePrecision,
} from '../domain/dataQuality.js';
import { buildEventMeeting, isMeetingProvider, type EventMeeting } from '../domain/meetingDisplay.js';
import { effectiveIsProvisional } from '../domain/provisional.js';
import { resolveRevisionStatus } from '../domain/revisionStatus.js';
import { buildMeta, parsePagination, rangeFor } from '../utils/pagination.js';

const RELATED_FX_PAIR_SUMMARY_TIMEFRAME = '5m';
const VALID_TIMEFRAMES = ['1m', '5m', '15m', '30m', '60m'] as const;
type ValidTimeframe = (typeof VALID_TIMEFRAMES)[number];

function isValidTimeframe(value: unknown): value is ValidTimeframe {
  return typeof value === 'string' && (VALID_TIMEFRAMES as readonly string[]).includes(value);
}

/**
 * GET /events/{id} for an event locked by the past-release limit (HQ判断
 * 2026-10-22): same shape as the unlocked response, but every field that
 * carries released values or their analysis is null — snapshot
 * forecast/actual/previous/surprise/surprise_direction, `analysis`,
 * `explanation`, and the pips / change_percent of every reaction.
 * `event.revision_status` and each reaction's `analysis_status` get fixed
 * placeholders (LOCKED_REVISION_STATUS / LOCKED_ANALYSIS_STATUS) instead of
 * null, so older app builds that decode them as non-optional still open the
 * screen; they never depend on the hidden data. Dates, status, data_status,
 * indicator info, the snapshot's unit/source/captured_at and the pair lists
 * stay. Explanations, revisions and reactions are not even read.
 */
/** v1.47: FOMC の会合(US_FOMC)の政策決定。fomc_policy_decisions に行がある会合だけ(ほかの指標は読まない)。 */
const POLICY_RATE_INDICATOR_CODE = 'US_FOMC';

/**
 * 出典。カナダのコアCPIだけ、対象月(キー = provider_event_id の最後の部分。スナップショットの verification_source があれば一致を
 * 確認)を notice に入れる(設計書 ca-cpi-detailed-design.md §16.5)。ロック中でも出す(値ではない)。不正なら月なしの基本形で、
 * ATTRIBUTION_REFERENCE_PERIOD_INVALID をログに残す(値は出さない)。ほかの指標は従来どおり。
 */
/**
 * 日銀・ECB の会合の期間(event.meeting)。対象の provider だけ economic_event_meetings を読む。読めない・行が無い・不正なら
 * null(キーごと外す。古い端末も新しい端末も、これが無くても詳細を開ける)。値ではないのでロックしても隠さない。
 */
export async function eventMeeting(app: FastifyInstance, event: EventRow): Promise<EventMeeting | null> {
  if (!isMeetingProvider(event.provider)) return null;
  try {
    return buildEventMeeting(event.provider, await getEventMeetingRow(app.supabase, event.id));
  } catch (error) {
    app.log.warn({ err: error, event_id: event.id }, 'EVENT_MEETING_READ_FAILED');
    return null;
  }
}

async function eventMeetingField(app: FastifyInstance, event: EventRow): Promise<{ meeting?: EventMeeting }> {
  const meeting = await eventMeeting(app, event);
  return meeting ? { meeting } : {};
}

export async function eventAttribution(app: FastifyInstance, event: EventRow): Promise<Attribution | null> {
  if (!isCaCoreCpiIndicator(event.indicator_code)) return attributionForIndicator(event.indicator_code);
  const snapshotVerificationSource = await getSnapshotVerificationSource(app.supabase, event.id);
  return attributionForIndicator(event.indicator_code, {
    providerEventId: event.provider_event_id,
    snapshotVerificationSource,
    releaseDatetime: event.release_datetime,
    onInvalidReferencePeriod: (info) =>
      app.log.error({ ...info, event_id: event.id, indicator: event.indicator_code }, info.code),
  });
}

async function lockedEventDetail(
  app: FastifyInstance,
  event: EventRow,
  precision: ReleaseDatetimePrecision,
  dataAsOf: DataAsOf,
) {
  const withPrices = priceFeaturesEnabled(app);
  const [snapshot, relatedFxPairs, activeFxPairs] = await Promise.all([
    getReleaseSnapshot(app.supabase, event.id),
    listRelatedFxPairs(app.supabase, event.indicator_id),
    // 価格由来の機能が無効なら、主要ペアの反応は返さないので、通貨ペアの一覧も読まない。
    withPrices ? listActiveFxPairs(app.supabase) : Promise.resolve([]),
  ]);
  const majorFxPairs = selectMajorFxPairs(activeFxPairs, relatedFxPairs, event.currency_code);

  return {
    event: {
      id: event.id,
      indicator_id: event.indicator_id,
      indicator_name: event.indicator_name,
      display_name: event.indicator_display_name,
      country_code: event.country_code,
      currency_code: event.currency_code,
      release_datetime: event.release_datetime,
      release_datetime_precision: event.release_datetime_precision,
      importance: event.importance,
      status: event.status,
      data_status: mapEventDataStatus(event.data_status as EconomicEventDbStatus),
      revision_status: LOCKED_REVISION_STATUS,
      // v1.32 is_provisional: ロックされるのは過去の RELEASED だけなので常に false(応答の形を揃える)。
      is_provisional: false,
      // v1.43: 出典と告知(Eurostat の指標だけ。domain/attribution.ts)。ロックしても出典は隠さない。
      attribution: await eventAttribution(app, event),
      // v1.46: 値を表示する小数の桁数(domain/valueDecimals.ts)。値ではないのでロックしても隠さない。
      value_decimals: valueDecimalsForIndicator(event.indicator_code),
      // v1.47: 値なので、ロックしたら隠す。FOMC の会合は RELEASED にならないので、RELEASED のロックでは起きないが、
      // 過去の会合の政策金利は FREE には直近 3 回だけ(authorization/policyRateAccess.ts。HQ 指示 2026-11-19)で、その外の会合がここに来る。
      policy_rate: null,
      ...(await eventMeetingField(app, event)),
      ...LOCKED,
    },
    snapshot: snapshot ? nullFields(snapshot, RELEASE_VALUE_FIELDS) : null,
    analysis: { surprise: null, surprise_direction: null },
    explanation: null,
    related_fx_pairs: relatedFxPairs.map((pair) => ({
      fx_pair_id: pair.fx_pair_id,
      symbol: pair.symbol,
      priority: pair.priority,
      // 価格由来の機能が無効なら reaction キーごと外す(通貨ペアの識別・名前だけ)。
      ...(withPrices
        ? {
            reaction: {
              timeframe: RELATED_FX_PAIR_SUMMARY_TIMEFRAME,
              pips: null,
              change_percent: null,
              analysis_status: LOCKED_ANALYSIS_STATUS,
            },
          }
        : {}),
    })),
    major_fx_reactions: majorFxPairs.map((pair) => ({
      fx_pair_id: pair.fx_pair_id,
      symbol: pair.symbol,
      reactions: MAJOR_FX_REACTION_TIMEFRAMES.map((timeframe) => ({
        timeframe,
        pips: null,
        change_percent: null,
        analysis_status: LOCKED_ANALYSIS_STATUS,
      })),
    })),
    available_timeframes: availableTimeframes(precision),
    data_as_of: dataAsOf,
  };
}

export function registerEventRoutes(app: FastifyInstance): void {
  const readDataAsOf = createRouteDataAsOf(app);
  app.get<{ Params: { event_id: string } }>('/events/:event_id', async (request) => {
    const userId = request.user!.id;
    // 機能の確認とプランを1回の読み込みで(このリクエストではもう読まない)。
    const plan = await requireEntitlementAndResolvePlan(app.supabase, userId, FEATURE_CODES.VIEW_BASIC_EVENT);

    const { event_id: eventId } = request.params;
    const event = await getEventById(app.supabase, eventId);
    if (!event) {
      throw new ApiError('EVENT_NOT_FOUND', 'Event not found.');
    }

    const precision = event.release_datetime_precision as ReleaseDatetimePrecision;

    // HQ判断 2026-10-22: FREE は指標ごとに直近3回の発表だけ値を見られる。
    // ロックされた発表も 403 にはせず、値を隠して locked: true で返す。
    const { lockedIds, previousLockedIds } = await resolvePastReleaseAccessForPlan(app.supabase, plan, [event]);
    if (lockedIds.has(event.id)) {
      return lockedEventDetail(app, event, precision, await readDataAsOf());
    }
    // HQ 指示 2026-11-19: FOMC の会合は RELEASED にならず、上の RELEASED のロックの対象外。過去の会合の政策金利を、FREE には直近 3 回だけ見せる
    // (authorization/policyRateAccess.ts)。ロックなら、同じ形(locked: true、値は null)で返す。
    if (await isPolicyRateLockedForPlan(app.supabase, plan, event)) {
      return lockedEventDetail(app, event, precision, await readDataAsOf());
    }
    // HQ指示 2026-10-22: ひとつ前の発表がロックされていれば(FREE で見られる一番古い
    // 発表)、その結果にあたる「前回」と、前回の改定・解説(前回を書いていることがある)を隠す。
    const previousLocked = previousLockedIds.has(event.id);

    const withPrices = priceFeaturesEnabled(app);
    const [rawSnapshot, explanation, revisionCount, relatedFxPairs, activeFxPairs, policyRate] = await Promise.all([
      getReleaseSnapshot(app.supabase, eventId),
      previousLocked ? Promise.resolve(null) : getLatestExplanation(app.supabase, eventId),
      countRevisions(app.supabase, eventId, previousLocked ? { excludeField: PREVIOUS_REVISION_FIELD } : {}),
      listRelatedFxPairs(app.supabase, event.indicator_id),
      withPrices ? listActiveFxPairs(app.supabase) : Promise.resolve([]),
      event.indicator_code === POLICY_RATE_INDICATOR_CODE
        ? getFomcPolicyDecision(app.supabase, eventId)
        : Promise.resolve(null),
    ]);

    const snapshot = rawSnapshot && previousLocked ? nullFields(rawSnapshot, PREVIOUS_VALUE_FIELDS) : rawSnapshot;
    const majorFxPairs = selectMajorFxPairs(activeFxPairs, relatedFxPairs, event.currency_code);
    // 価格由来の機能が無効なら、価格反応の行は読まない(応答にも出さない)。
    const [reactions, majorReactionRows] = withPrices
      ? await Promise.all([
          listReactionsForTimeframe(
            app.supabase,
            eventId,
            relatedFxPairs.map((pair) => pair.fx_pair_id),
            RELATED_FX_PAIR_SUMMARY_TIMEFRAME,
          ),
          listReactionsForPairsAndTimeframes(
            app.supabase,
            eventId,
            majorFxPairs.map((pair) => pair.fx_pair_id),
            MAJOR_FX_REACTION_TIMEFRAMES,
          ),
        ])
      : [[], []];
    const reactionByFxPairId = new Map(reactions.map((reaction) => [reaction.fx_pair_id, reaction]));
    // v1.44 reaction_state: 行が無い理由を事実で言える範囲だけ(domain/reactionState.ts)。analysis_status は変えない。
    const reactionStateContext = {
      precision,
      eventStatus: event.status,
      releaseDatetime: event.release_datetime,
      now: new Date(),
    };

    return {
      event: {
        id: event.id,
        indicator_id: event.indicator_id,
        indicator_name: event.indicator_name,
        display_name: event.indicator_display_name,
        country_code: event.country_code,
        currency_code: event.currency_code,
        release_datetime: event.release_datetime,
        release_datetime_precision: event.release_datetime_precision,
        importance: event.importance,
        status: event.status,
        // 過ぎた予定は暫定と出さない(domain/provisional.ts、GET /calendar と同じ)。
        is_provisional: effectiveIsProvisional(event.is_provisional, event.release_datetime, new Date()),
        data_status: mapEventDataStatus(event.data_status as EconomicEventDbStatus),
        revision_status: resolveRevisionStatus(revisionCount),
        // v1.43: 出典と告知(Eurostat の指標だけ。domain/attribution.ts)。v1.47: 政策決定があれば NY連銀。
        attribution: policyRate ? nyFedAttribution() : await eventAttribution(app, event),
        // v1.46: 値を表示する小数の桁数(BLS の%の指標は 1、それ以外は null。domain/valueDecimals.ts)
        value_decimals: valueDecimalsForIndicator(event.indicator_code),
        // v1.47: FOMC の誘導目標レンジ(下限・上限は別々の値)。まだ記録が無い会合・ほかの指標は null。
        policy_rate: policyRate,
        ...(await eventMeetingField(app, event)),
        ...accessFields(false, previousLocked),
      },
      snapshot: snapshot ?? null,
      analysis: {
        surprise: snapshot?.surprise ?? null,
        surprise_direction: snapshot?.surprise_direction ?? null,
      },
      explanation: explanation ?? null,
      related_fx_pairs: relatedFxPairs.map((pair) => {
        if (!withPrices) {
          return { fx_pair_id: pair.fx_pair_id, symbol: pair.symbol, priority: pair.priority };
        }
        const reaction = reactionByFxPairId.get(pair.fx_pair_id);
        return {
          fx_pair_id: pair.fx_pair_id,
          symbol: pair.symbol,
          priority: pair.priority,
          reaction: {
            timeframe: RELATED_FX_PAIR_SUMMARY_TIMEFRAME,
            pips: reaction?.pips ?? null,
            change_percent: reaction?.change_percent ?? null,
            analysis_status: resolveTimeframeAnalysisStatus(
              RELATED_FX_PAIR_SUMMARY_TIMEFRAME,
              precision,
              (reaction?.data_status as 'PENDING' | 'AVAILABLE' | 'UNAVAILABLE') ?? 'PENDING',
            ),
            ...resolveReactionState({
              ...reactionStateContext,
              timeframe: RELATED_FX_PAIR_SUMMARY_TIMEFRAME,
              hasRow: reaction !== undefined,
            }),
          },
        };
      }),
      major_fx_reactions: withPrices
        ? buildMajorFxReactions(majorFxPairs, majorReactionRows, precision, reactionStateContext)
        : [],
      available_timeframes: availableTimeframes(precision),
      // v1.51: 予定の取り込みの最終成功時刻(追加フィールド)。
      data_as_of: await readDataAsOf(),
    };
  });

  app.get<{ Params: { event_id: string }; Querystring: { page?: string; limit?: string } }>(
    '/events/:event_id/revisions',
    async (request) => {
      // api-design.md §27.1: no Entitlement required, authenticated only.
      const { event_id: eventId } = request.params;
      const event = await getEventById(app.supabase, eventId);
      if (!event) {
        throw new ApiError('EVENT_NOT_FOUND', 'Event not found.');
      }
      // HQ判断 2026-10-22: 親の発表がロックされていれば 403 PLAN_LIMIT_EXCEEDED。
      // 「前回」を隠す発表では、前回の改定(= ひとつ前の発表の結果の改定)も返さない。
      const { previousLocked } = await requireUnlockedEvent(app.supabase, request.user!.id, event);

      const pagination = parsePagination(request.query);
      const { rows, total } = await listRevisions(
        app.supabase,
        eventId,
        rangeFor(pagination.page, pagination.limit),
        previousLocked ? { excludeField: PREVIOUS_REVISION_FIELD } : {},
      );

      return {
        // v1.46: old_value / new_value を表示する小数の桁数(domain/valueDecimals.ts)
        data: rows.map((row) => ({
          event_id: eventId,
          ...row,
          value_decimals: valueDecimalsForIndicator(event.indicator_code),
        })),
        meta: buildMeta(pagination.page, pagination.limit, total),
      };
    },
  );

  app.get<{ Params: { event_id: string }; Querystring: { fx_pair_id?: string; timeframe?: string } }>(
    '/events/:event_id/reaction',
    async (request) => {
      requirePriceFeatures(app);
      const userId = request.user!.id;
      const plan = await requireEntitlementAndResolvePlan(app.supabase, userId, FEATURE_CODES.VIEW_MARKET_REACTION);

      const { event_id: eventId } = request.params;
      const { fx_pair_id: fxPairId, timeframe } = request.query;
      if (!fxPairId) {
        throw ApiError.validation('fx_pair_id is required.');
      }

      const event = await getEventById(app.supabase, eventId);
      if (!event) {
        throw new ApiError('EVENT_NOT_FOUND', 'Event not found.');
      }
      await requireUnlockedEventForPlan(app.supabase, plan, event);
      const fxPair = await getFxPairById(app.supabase, fxPairId);
      if (!fxPair) {
        throw new ApiError('FX_PAIR_NOT_FOUND', 'FX pair not found.');
      }

      const precision = event.release_datetime_precision as ReleaseDatetimePrecision;
      // v1.44 reaction_state(domain/reactionState.ts)。analysis_status は変えない。
      const reactionStateContext = {
        precision,
        eventStatus: event.status,
        releaseDatetime: event.release_datetime,
        now: new Date(),
      };

      if (timeframe === 'all' || !timeframe) {
        const reactions = await listReactionsForPair(app.supabase, eventId, fxPairId);
        const byTimeframe = new Map(reactions.map((reaction) => [reaction.timeframe, reaction]));
        const preReleasePrice = reactions[0]?.pre_release_price ?? null;

        return {
          event_id: eventId,
          fx_pair_id: fxPairId,
          // v1.45: 反応の起点(発表の時刻)の精度。APPROXIMATE なら概算の時刻から計算した値(端末が注記を出す)。
          release_datetime_precision: event.release_datetime_precision,
          pre_release_price: preReleasePrice,
          reactions: VALID_TIMEFRAMES.map((tf) => {
            const reaction = byTimeframe.get(tf);
            return {
              timeframe: tf,
              post_release_price: reaction?.post_release_price ?? null,
              movement: reaction?.movement ?? null,
              pips: reaction?.pips ?? null,
              change_percent: reaction?.change_percent ?? null,
              max_upward: reaction?.max_upward ?? null,
              max_downward: reaction?.max_downward ?? null,
              max_upward_pips: reaction?.max_upward_pips ?? null,
              max_downward_pips: reaction?.max_downward_pips ?? null,
              analysis_status: resolveTimeframeAnalysisStatus(
                tf,
                precision,
                (reaction?.data_status as 'PENDING' | 'AVAILABLE' | 'UNAVAILABLE') ?? 'PENDING',
              ),
              ...resolveReactionState({ ...reactionStateContext, timeframe: tf, hasRow: reaction !== undefined }),
            };
          }),
        };
      }

      if (!isValidTimeframe(timeframe)) {
        throw ApiError.validation('timeframe must be one of 1m, 5m, 15m, 30m, 60m, all.');
      }

      const reaction = await getReaction(app.supabase, eventId, fxPairId, timeframe);
      return {
        event_id: eventId,
        fx_pair_id: fxPairId,
        timeframe,
        // v1.45: 反応の起点(発表の時刻)の精度(全時間枠の応答と同じ)。
        release_datetime_precision: event.release_datetime_precision,
        pre_release_price: reaction?.pre_release_price ?? null,
        post_release_price: reaction?.post_release_price ?? null,
        movement: reaction?.movement ?? null,
        pips: reaction?.pips ?? null,
        change_percent: reaction?.change_percent ?? null,
        max_upward: reaction?.max_upward ?? null,
        max_downward: reaction?.max_downward ?? null,
        max_upward_pips: reaction?.max_upward_pips ?? null,
        max_downward_pips: reaction?.max_downward_pips ?? null,
        analysis_status: resolveTimeframeAnalysisStatus(
          timeframe,
          precision,
          (reaction?.data_status as 'PENDING' | 'AVAILABLE' | 'UNAVAILABLE') ?? 'PENDING',
        ),
        ...resolveReactionState({ ...reactionStateContext, timeframe, hasRow: reaction !== null }),
      };
    },
  );

  app.get<{ Params: { event_id: string }; Querystring: { fx_pair_id?: string; timeframe?: string } }>(
    '/events/:event_id/reaction/chart',
    async (request) => {
      requirePriceFeatures(app);
      const userId = request.user!.id;
      const plan = await requireEntitlementAndResolvePlan(app.supabase, userId, FEATURE_CODES.VIEW_MARKET_REACTION);

      const { event_id: eventId } = request.params;
      const { fx_pair_id: fxPairId, timeframe } = request.query;
      if (!fxPairId || !isValidTimeframe(timeframe)) {
        throw ApiError.validation('fx_pair_id and a valid timeframe are required.');
      }

      const event = await getEventById(app.supabase, eventId);
      if (!event) {
        throw new ApiError('EVENT_NOT_FOUND', 'Event not found.');
      }
      await requireUnlockedEventForPlan(app.supabase, plan, event);

      // MVP Chart Window: release -30min to +60min (api-design.md §19).
      // 時間足ごとに、発表時刻を基準にした表示範囲(domain/chartWindow.ts)。
      const { from, to } = chartWindow(event.release_datetime, timeframe);

      const prices = await listChartPrices(app.supabase, fxPairId, timeframe, from, to);

      return {
        event_id: eventId,
        fx_pair_id: fxPairId,
        timeframe,
        release_datetime: event.release_datetime,
        // v1.45: release_datetime の精度。APPROXIMATE なら発表の印は概算の時刻(端末は「約」を付ける)。
        release_datetime_precision: event.release_datetime_precision,
        window_from: from,
        window_to: to,
        prices,
      };
    },
  );
}

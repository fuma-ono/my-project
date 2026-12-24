import type { FastifyInstance } from 'fastify';
import { createRouteDataAsOf } from './eventDataAsOf.js';
import { attributionForIndicator } from '../domain/attribution.js';
import { valueDecimalsForIndicator } from '../domain/valueDecimals.js';
import { ApiError } from '../errors/ApiError.js';
import {
  getIndicatorById,
  getIndicatorReleaseSummaries,
  getLatestEvent,
  listEventsForIndicator,
  listIndicators,
  listRelatedFxPairs,
} from '../repositories/indicatorsRepository.js';
import { listIndicatorEventsQuerySchema, listIndicatorsQuerySchema } from '../schemas/indicators.js';
import { buildMeta, parsePagination, resolveSort } from '../utils/pagination.js';
import { EMPTY_RELEASE_SUMMARY } from '../domain/indicators.js';
import { resultTypeForIndicator } from '../domain/resultType.js';
import { mapEventDataStatus, type EconomicEventDbStatus } from '../domain/dataQuality.js';
import { resolvePastReleaseAccess } from '../authorization/pastReleaseAccess.js';
import { pastReleaseLimitFor, redactRelease } from '../domain/pastReleaseAccess.js';

// `next_release` (v1.20, SCR-005): next SCHEDULED release ascending, none last, then name.
const SORT_ALLOWLIST = ['name', 'importance', 'created_at', 'next_release'] as const;

export function registerIndicatorRoutes(app: FastifyInstance): void {
  const readDataAsOf = createRouteDataAsOf(app);
  app.get('/indicators', async (request) => {
    const query = listIndicatorsQuerySchema.parse(request.query);
    const pagination = parsePagination(query);
    const sort = resolveSort(query.sort, SORT_ALLOWLIST, 'name');

    const { rows, total } = await listIndicators(
      app.supabase,
      {
        q: query.q,
        countryCode: query.country_code,
        currencyCode: query.currency_code,
        importance: query.importance,
        sort,
      },
      pagination,
    );

    return { data: rows, meta: buildMeta(pagination.page, pagination.limit, total), data_as_of: await readDataAsOf() };
  });

  app.get<{ Params: { indicator_id: string } }>('/indicators/:indicator_id', async (request) => {
    const { indicator_id: indicatorId } = request.params;
    const indicator = await getIndicatorById(app.supabase, indicatorId);
    if (!indicator) {
      throw new ApiError('INDICATOR_NOT_FOUND', 'Indicator not found.');
    }

    const [relatedFxPairs, latestEvent, releaseSummaries] = await Promise.all([
      listRelatedFxPairs(app.supabase, indicatorId),
      getLatestEvent(app.supabase, indicatorId),
      getIndicatorReleaseSummaries(app.supabase, [indicatorId]),
    ]);

    return {
      indicator: {
        ...indicator,
        ...(releaseSummaries.get(indicatorId) ?? EMPTY_RELEASE_SUMMARY),
        // 結果の値が出ない指標は NONE(日銀・ECBの会合など。端末は過去イベント比較を出さない)。
        result_type: resultTypeForIndicator(indicator.code),
      },
      // v1.43: 出典と告知(Eurostat の指標だけ。domain/attribution.ts)。
      attribution: attributionForIndicator(indicator.code),
      favorable_direction: indicator.favorable_direction,
      related_fx_pairs: relatedFxPairs,
      latest_event: latestEvent,
      data_as_of: await readDataAsOf(),
    };
  });

  // GET /indicators/{id}/events — api-design.md §13.3. Not yet built in
  // Phase 2 (only §13.1/13.2 were), needed by SCR-003's historical event
  // list (Phase 3). Same auth as the rest of this file — no feature_code
  // required, per §27.1.
  app.get<{ Params: { indicator_id: string }; Querystring: Record<string, string | undefined> }>(
    '/indicators/:indicator_id/events',
    async (request) => {
      const { indicator_id: indicatorId } = request.params;
      const indicator = await getIndicatorById(app.supabase, indicatorId);
      if (!indicator) {
        throw new ApiError('INDICATOR_NOT_FOUND', 'Indicator not found.');
      }

      const query = listIndicatorEventsQuerySchema.parse(request.query);
      const pagination = parsePagination(query);

      const { rows, total } = await listEventsForIndicator(
        app.supabase,
        indicatorId,
        { from: query.from, to: query.to, status: query.status, order: query.order },
        pagination,
      );

      // HQ判断 2026-10-22: FREE は直近3回より古い RELEASED の値を隠す(locked)。
      const { plan, lockedIds, previousLockedIds } = await resolvePastReleaseAccess(
        app.supabase,
        request.user!.id,
        rows.map((row) => ({ id: row.id, indicator_id: indicatorId, status: row.status })),
      );

      return {
        data: rows.map(({ id, data_status: dataStatus, ...rest }) =>
          redactRelease(
            {
              event_id: id,
              indicator_id: indicatorId,
              ...rest,
              data_status: mapEventDataStatus(dataStatus as EconomicEventDbStatus),
              // v1.46: 値を表示する小数の桁数(domain/valueDecimals.ts)
              value_decimals: valueDecimalsForIndicator(indicator.code),
            },
            lockedIds.has(id),
            previousLockedIds.has(id),
          ),
        ),
        meta: buildMeta(pagination.page, pagination.limit, total),
        past_release_limit: pastReleaseLimitFor(plan),
        data_as_of: await readDataAsOf(),
      };
    },
  );
}

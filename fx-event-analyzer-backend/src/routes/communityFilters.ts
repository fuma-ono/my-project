import type { FastifyInstance } from 'fastify';
import { PREDICTION_DEADLINE_MINUTES, PREDICTION_WINDOW_MINUTES } from '../config/communityPrediction.js';
import { eventDateOnly, isPredictable } from '../domain/communityFilters.js';
import {
  countPublishedPostsBy,
  listFilterEventsByIds,
  listPredictableCandidates,
  PREDICTABLE_EVENTS_MAX,
  type FilterEventRow,
} from '../repositories/communityFiltersRepository.js';
import { listActiveFxPairs } from '../repositories/fxPairsRepository.js';
import { listRelatedFxPairsForIndicators } from '../repositories/homeRepository.js';
import { filterEventsQuerySchema, predictableEventsQuerySchema } from '../schemas/communityFilters.js';

const WITH_POSTS_EVENTS_MAX = 100;

function eventName(event: FilterEventRow): string {
  return event.indicator_display_name ?? event.indicator_name;
}

/**
 * 『みんなの分析』絞り込み・投稿作成の選択肢(B9)。読み取りだけ(書き込みガード・
 * write_mode の対象外)。認証は /api/v1 の共通。価格・チャートの項目は返さない。
 * 発表の時刻(時分)は返さず、日付だけ(日付案2)。
 */
export function registerCommunityFilterRoutes(app: FastifyInstance): void {
  /** GET /community/filters/pairs — 有効な fx_pairs と、公開中の投稿数(0 でも返す)。 */
  app.get('/community/filters/pairs', async () => {
    const [pairs, counts] = await Promise.all([
      listActiveFxPairs(app.supabase),
      countPublishedPostsBy(app.supabase, 'fx_pair_id'),
    ]);
    return {
      items: pairs.map((pair) => ({ ...pair, post_count: counts.get(pair.fx_pair_id) ?? 0 })),
    };
  });

  /** GET /community/filters/events?scope=with_posts — 公開中の投稿があるイベント(新しい発表順)。 */
  app.get('/community/filters/events', async (request) => {
    const query = filterEventsQuerySchema.parse(request.query);
    const counts = await countPublishedPostsBy(app.supabase, 'event_id');
    const events = await listFilterEventsByIds(app.supabase, [...counts.keys()]);
    const items = events
      .sort((a, b) => Date.parse(b.release_datetime) - Date.parse(a.release_datetime) || (a.id < b.id ? -1 : 1))
      .slice(0, WITH_POSTS_EVENTS_MAX)
      .map((event) => ({
        event_id: event.id,
        name: eventName(event),
        country_code: event.country_code,
        currency_code: event.currency_code,
        date: eventDateOnly(event.release_datetime, event.release_datetime_precision, query.timezone),
        post_count: counts.get(event.id) ?? 0,
      }));
    return { scope: query.scope, items };
  });

  /** GET /community/predictable-events — 予想を作れるイベント(EXACT・SCHEDULED・締切前)。 */
  app.get('/community/predictable-events', async (request) => {
    const query = predictableEventsQuerySchema.parse(request.query);
    const now = new Date();
    const earliest = new Date(now.getTime() + PREDICTION_DEADLINE_MINUTES * 60_000).toISOString();
    const candidates = (await listPredictableCandidates(app.supabase, earliest))
      .filter((event) => isPredictable(event, now))
      .slice(0, PREDICTABLE_EVENTS_MAX);
    const pairsByIndicator = await listRelatedFxPairsForIndicators(
      app.supabase,
      candidates.map((event) => event.indicator_id),
    );
    return {
      prediction_deadline_minutes: PREDICTION_DEADLINE_MINUTES,
      items: candidates.map((event) => ({
        id: event.id,
        name: eventName(event),
        country_code: event.country_code,
        currency_code: event.currency_code,
        date: eventDateOnly(event.release_datetime, event.release_datetime_precision, query.timezone),
        fx_pairs: (pairsByIndicator.get(event.indicator_id) ?? []).map((pair) => ({
          fx_pair_id: pair.fx_pair_id,
          symbol: pair.symbol,
        })),
        window_minutes: [...PREDICTION_WINDOW_MINUTES],
      })),
    };
  });
}

import type { FastifyInstance } from 'fastify';
import { eventDateOnly, isPredictable } from '../domain/communityFilters.js';
import { PREDICTION_WINDOW_MINUTES } from '../domain/communityPredictions.js';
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
  /** GET /community/filters/pairs — 有効な fx_pairs(既存の listActiveFxPairs)。投稿数は付けない(設計書に定めなし)。 */
  app.get('/community/filters/pairs', async () => {
    return { items: await listActiveFxPairs(app.supabase) };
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
    // 締切 X は B4(予想つき投稿の受付)と同じ設定源。
    const deadlineMinutes = app.env.COMMUNITY_PREDICTION_DEADLINE_MINUTES;
    const earliest = new Date(now.getTime() + deadlineMinutes * 60_000).toISOString();
    const open = (await listPredictableCandidates(app.supabase, earliest)).filter((event) =>
      isPredictable(event, now, deadlineMinutes),
    );
    const pairsByIndicator = await listRelatedFxPairsForIndicators(
      app.supabase,
      open.map((event) => event.indicator_id),
    );
    // 予想にはペアが要る: 使えるペアが無いイベントは返さない。
    const candidates = open
      .filter((event) => (pairsByIndicator.get(event.indicator_id) ?? []).length > 0)
      .slice(0, PREDICTABLE_EVENTS_MAX);
    return {
      prediction_deadline_minutes: deadlineMinutes,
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

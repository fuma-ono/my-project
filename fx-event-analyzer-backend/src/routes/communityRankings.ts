import type { FastifyInstance } from 'fastify';
import { formatIsoSeconds } from '../domain/notifications.js';
import { priceFeaturesEnabled } from '../authorization/priceFeatures.js';
import {
  appGroundsText,
  buildAppOutlook,
  DIRECTION_LABEL,
  overallAgreement,
  predictionResultStatus,
  UNAVAILABLE_MESSAGE,
  type AppOutlook,
  type ComparisonPoint,
  type GradeOutcome,
  type PredictionResultStatus,
} from '../domain/communityPredictionGrading.js';
import {
  ACCURACY_MIN_GRADED,
  buildAccuracyRanking,
  buildPopularityRanking,
  buildStreakRanking,
  computeStreak,
  lookbackStart,
  POPULARITY_CANDIDATE_LIMIT,
  STREAK_LOOKBACK_WEEKS,
  summarizeAccuracy,
  topStrengths,
  weekStartJst,
} from '../domain/communityRankings.js';
import { STRATEGY_SAMPLE_WINDOW } from '../domain/eventStrategyAnalysis.js';
import { ApiError } from '../errors/ApiError.js';
import { getEventById } from '../repositories/eventsRepository.js';
import { listReleasedEventsBefore, listStrategyReactions } from '../repositories/historicalRepository.js';
import {
  createFollowerCountSource,
  countAuthorPublishedPosts,
  getAuthorAccuracyCounts,
  getStoredOutcome,
  isMissingDbObject,
  listAccuracyCandidates,
  listActiveWeeks,
  listAuthorActiveWeeks,
  listAuthorStrengthPosts,
  listMyPredictions,
  listMyPredictionsWithoutGradings,
  listPopularityCandidates,
  type MyPredictionRow,
} from '../repositories/communityRankingsRepository.js';
import {
  getAuthorBios,
  getAuthorById,
  getAuthorByUserId,
  getPostById,
  listBlockedAuthorIds,
} from '../repositories/communityPostsRepository.js';
import { authorIdParamsSchema, rankingsQuerySchema } from '../schemas/communityRankings.js';
import { communityIdParamsSchema } from '../schemas/communityPosts.js';

type RankingStatus = 'READY' | 'EMPTY' | 'PREPARING';
type PreparingReason = 'FEATURE_OFF' | 'PREDICTIONS_OFF' | 'GRADING_OFF' | 'DATA_NOT_READY' | 'PRICE_DATA_NOT_READY';

const UNAVAILABLE_RESULT = { status: 'UNAVAILABLE' as const, message: UNAVAILABLE_MESSAGE };
const PREPARING_RESULT = { status: 'PREPARING' as const, message: '答え合わせは準備中です' };

function gradingEnabled(app: FastifyInstance): boolean {
  return app.env.COMMUNITY_PREDICTIONS_ENABLED && app.env.COMMUNITY_GRADING_ENABLED;
}

function resultView(status: PredictionResultStatus) {
  return status === 'UNAVAILABLE' ? UNAVAILABLE_RESULT : { status, message: null };
}

function authorView(
  a: { id: string; handle: string | null; display_name: string; bio?: string | null },
  bios?: ReadonlyMap<string, string>,
) {
  return { id: a.id, handle: a.handle, display_name: a.display_name, bio: bios?.get(a.id) ?? a.bio ?? null };
}

/**
 * みんなの分析: rankings, author profile (strengths), post comparison with the app's own analysis, and my prediction history.
 * All routes are GET (no write-path classification needed) and need only a valid JWT. Nothing returns a price value.
 *
 * Switches (config/communityRankings.ts): COMMUNITY_RANKINGS_ENABLED / COMMUNITY_COMPARISON_ENABLED (default ON),
 * COMMUNITY_GRADING_ENABLED (default OFF; also needs COMMUNITY_PREDICTIONS_ENABLED). A switched-off or not-yet-migrated
 * feature answers 200 with status PREPARING (never fake data) so the app can show 「準備中」.
 */
export function registerCommunityRankingRoutes(app: FastifyInstance): void {
  // ----- GET /community/rankings ------------------------------------------------------------------------------
  app.get('/community/rankings', async (request) => {
    const query = rankingsQuerySchema.parse(request.query);
    const preparing = (reason: PreparingReason) => ({
      type: query.type,
      status: 'PREPARING' as RankingStatus,
      reason,
      min_graded: query.type === 'accuracy' ? ACCURACY_MIN_GRADED : null,
      follower_data: null,
      items: [],
    });
    if (!app.env.COMMUNITY_RANKINGS_ENABLED) return preparing('FEATURE_OFF');
    if (query.type === 'accuracy') {
      if (!app.env.COMMUNITY_PREDICTIONS_ENABLED) return preparing('PREDICTIONS_OFF');
      if (!app.env.COMMUNITY_GRADING_ENABLED) return preparing('GRADING_OFF');
    }

    const userId = request.user!.id;
    const viewer = await getAuthorByUserId(app.supabase, userId);
    const blocked = new Set(await listBlockedAuthorIds(app.supabase, userId));
    const mine = (id: string) => viewer !== null && viewer.id === id;
    // The ranking SQL functions do not return the bio: read it for the listed authors in one query.
    const biosFor = async (entries: readonly { id: string }[]) =>
      (await getAuthorBios(
        app.supabase,
        entries.map((e) => e.id),
      )) ?? new Map<string, string>();
    const done = (items: Record<string, unknown>[], extra: Record<string, unknown> = {}) => ({
      type: query.type,
      status: (items.length === 0 ? 'EMPTY' : 'READY') as RankingStatus,
      reason: null,
      min_graded: query.type === 'accuracy' ? ACCURACY_MIN_GRADED : null,
      follower_data: null,
      items,
      ...extra,
    });

    try {
      if (query.type === 'popularity') {
        const candidates = (await listPopularityCandidates(app.supabase, POPULARITY_CANDIDATE_LIMIT)).filter(
          (c) => !blocked.has(c.id),
        );
        const followers = await createFollowerCountSource(app.supabase).countsFor(candidates.map((c) => c.id));
        const entries = buildPopularityRanking(candidates, followers.counts, query.limit);
        const bios = await biosFor(entries);
        return done(
          entries.map((e) => ({
            rank: e.rank,
            author: authorView(e, bios),
            is_me: mine(e.id),
            metrics: {
              score: e.score,
              like_total: e.like_total,
              follower_count: e.follower_count,
              post_count: e.post_count,
            },
          })),
          { follower_data: followers.available ? 'AVAILABLE' : 'PREPARING' },
        );
      }
      if (query.type === 'streak') {
        const now = new Date();
        const rows = (await listActiveWeeks(app.supabase, lookbackStart(now, STREAK_LOOKBACK_WEEKS))).filter(
          (r) => !blocked.has(r.id),
        );
        const entries = buildStreakRanking(rows, weekStartJst(now), query.limit);
        const bios = await biosFor(entries);
        return done(
          entries.map((e) => ({
            rank: e.rank,
            author: authorView(e, bios),
            is_me: mine(e.id),
            metrics: {
              current_streak: e.current_streak,
              longest_streak: e.longest_streak,
              active_weeks: e.active_weeks,
            },
          })),
        );
      }
      const rows = (await listAccuracyCandidates(app.supabase, ACCURACY_MIN_GRADED, 300)).filter(
        (r) => !blocked.has(r.id),
      );
      const entries = buildAccuracyRanking(rows, query.limit);
      const bios = await biosFor(entries);
      return done(
        entries.map((e) => ({
          rank: e.rank,
          author: authorView(e, bios),
          is_me: mine(e.id),
          metrics: { hit_rate: e.hit_rate, graded: e.graded, hits: e.hits, misses: e.misses, draws: e.draws },
        })),
      );
    } catch (error) {
      if (isMissingDbObject(error)) return preparing('DATA_NOT_READY');
      throw error;
    }
  });

  // ----- GET /community/authors/:id/profile (得意通貨ペア・得意イベント・継続・精度) ----------------------------------
  app.get('/community/authors/:id/profile', async (request) => {
    const userId = request.user!.id;
    const { id } = authorIdParamsSchema.parse(request.params);
    const author = await getAuthorById(app.supabase, id);
    if (author === null || author.status === 'suspended' || author.status === 'banned') {
      throw ApiError.notFound('Author not found.');
    }
    if ((await listBlockedAuthorIds(app.supabase, userId)).includes(id)) throw ApiError.notFound('Author not found.');
    const viewer = await getAuthorByUserId(app.supabase, userId);

    const base = { author: authorView(author), is_me: viewer !== null && viewer.id === id };
    if (!app.env.COMMUNITY_RANKINGS_ENABLED) {
      return { ...base, status: 'PREPARING' as RankingStatus, reason: 'FEATURE_OFF' as PreparingReason };
    }

    const now = new Date();
    const [postCount, strengthPosts, createdAts, followers] = await Promise.all([
      countAuthorPublishedPosts(app.supabase, id),
      listAuthorStrengthPosts(app.supabase, id),
      listAuthorActiveWeeks(app.supabase, id, lookbackStart(now, STREAK_LOOKBACK_WEEKS)),
      createFollowerCountSource(app.supabase).countsFor([id]),
    ]);
    const weeks = createdAts.map((createdAt) => weekStartJst(new Date(createdAt)));

    let accuracy: Record<string, unknown>;
    if (!gradingEnabled(app)) {
      accuracy = {
        status: 'PREPARING',
        reason: app.env.COMMUNITY_PREDICTIONS_ENABLED ? 'GRADING_OFF' : 'PREDICTIONS_OFF',
        summary: null,
      };
    } else {
      try {
        const summary = summarizeAccuracy(await getAuthorAccuracyCounts(app.supabase, id));
        accuracy = {
          status: summary.hit_rate === null ? 'INSUFFICIENT' : 'READY',
          reason: null,
          min_graded: ACCURACY_MIN_GRADED,
          summary,
        };
      } catch (error) {
        if (!isMissingDbObject(error)) throw error;
        accuracy = { status: 'PREPARING', reason: 'DATA_NOT_READY', summary: null };
      }
    }

    return {
      ...base,
      status: 'READY' as RankingStatus,
      reason: null,
      stats: {
        post_count: postCount,
        follower_count: followers.available ? (followers.counts.get(id) ?? 0) : null,
        streak: computeStreak(weeks, weekStartJst(now)),
      },
      strengths: {
        pairs: topStrengths(
          strengthPosts.map((p) => ({ key: p.fx_pair?.id ?? null, label: p.fx_pair?.symbol ?? null })),
        ),
        events: topStrengths(
          strengthPosts.map((p) => {
            const indicator = p.event?.indicator ?? null;
            const label = indicator === null ? null : (indicator.display_name ?? indicator.name);
            return { key: label, label };
          }),
        ),
      },
      accuracy,
    };
  });

  // ----- GET /community/posts/:id/comparison (アプリの分析との比較) -----------------------------------------------
  app.get('/community/posts/:id/comparison', async (request) => {
    const userId = request.user!.id;
    const { id } = communityIdParamsSchema.parse(request.params);
    const label = 'アプリの分析';
    const note =
      '過去の同じ指標の発表後の値動き(保存済みの記録)を数えたルールベースの分析です。AIではありません。売買の推奨ではありません。';
    if (!app.env.COMMUNITY_COMPARISON_ENABLED) {
      return { status: 'PREPARING', reason: 'FEATURE_OFF', label, note };
    }
    const viewer = await getAuthorByUserId(app.supabase, userId);
    const row = await getPostById(app.supabase, id);
    const own = row !== null && viewer !== null && row.author_id === viewer.id;
    if (row === null || (row.status !== 'published' && !own)) throw ApiError.notFound('Post not found.');
    if ((await listBlockedAuthorIds(app.supabase, userId)).includes(row.author_id)) {
      throw ApiError.notFound('Post not found.');
    }
    if (row.prediction === null || row.fx_pair === null || row.event === null || row.event_id === null) {
      return {
        status: 'NO_USER_OUTLOOK',
        reason: null,
        label,
        note,
        message: 'この投稿には見通し(上昇・下落の予想)が設定されていないため、比較できません。',
      };
    }

    const { direction, window_minutes: windowMinutes } = row.prediction;
    const eventName = row.event.indicator?.display_name ?? row.event.indicator?.name ?? 'このイベント';
    const symbol = row.fx_pair.symbol;
    const user = {
      direction,
      direction_label: DIRECTION_LABEL[direction],
      window_minutes: windowMinutes,
      grounds: row.body,
    };

    // The app side reads stored reactions, so it needs the price switch (rights L17). Off -> honest PREPARING.
    let appOutlook: AppOutlook | null = null;
    let appReason: PreparingReason | null = null;
    if (!priceFeaturesEnabled(app)) {
      appReason = 'PRICE_DATA_NOT_READY';
    } else {
      const event = await getEventById(app.supabase, row.event_id);
      if (event === null) {
        appReason = 'DATA_NOT_READY';
      } else {
        const releases = await listReleasedEventsBefore(
          app.supabase,
          event.indicator_id,
          event.release_datetime,
          STRATEGY_SAMPLE_WINDOW,
        );
        const reactions = await listStrategyReactions(
          app.supabase,
          releases.map((r) => r.event_id),
          row.fx_pair.id,
          [`${windowMinutes}m`],
        );
        appOutlook = buildAppOutlook(reactions, windowMinutes);
      }
    }

    let result: Record<string, unknown>;
    if (!gradingEnabled(app)) {
      result = PREPARING_RESULT;
    } else {
      let outcome: GradeOutcome | null = null;
      try {
        outcome = await getStoredOutcome(app.supabase, id);
      } catch (error) {
        if (!isMissingDbObject(error)) throw error;
      }
      result = resultView(
        predictionResultStatus({
          outcome,
          releaseDatetime: row.event.release_datetime,
          windowMinutes,
          now: new Date(),
        }),
      );
    }

    const agreement = appOutlook === null ? 'UNKNOWN' : overallAgreement(direction, appOutlook);
    const points: ComparisonPoint[] = [
      { key: 'fx_pair', label: '通貨ペア', user: symbol, app: symbol, result: 'MATCH' },
      { key: 'event', label: 'イベント', user: eventName, app: eventName, result: 'MATCH' },
      {
        key: 'direction',
        label: `${windowMinutes}分後の方向`,
        user: DIRECTION_LABEL[direction],
        app: appOutlook?.direction ? DIRECTION_LABEL[appOutlook.direction] : null,
        result: agreement,
      },
    ];
    return {
      status: appOutlook === null ? 'PREPARING' : 'READY',
      reason: appReason,
      label,
      note,
      fx_pair: { id: row.fx_pair.id, symbol },
      event: {
        id: row.event_id,
        name: eventName,
        release_datetime: formatIsoSeconds(new Date(row.event.release_datetime)),
      },
      user,
      app:
        appOutlook === null
          ? null
          : {
              status: appOutlook.status,
              direction: appOutlook.direction,
              direction_label: appOutlook.direction ? DIRECTION_LABEL[appOutlook.direction] : null,
              samples: appOutlook.samples,
              up: appOutlook.up,
              down: appOutlook.down,
              flat: appOutlook.flat,
              window_minutes: appOutlook.window_minutes,
              grounds: appGroundsText(appOutlook, eventName, symbol),
            },
      agreement,
      points,
      result,
    };
  });

  // ----- GET /community/me/history (過去の分析履歴・答え合わせ・的中率) --------------------------------------------
  app.get('/community/me/history', async (request) => {
    const author = await getAuthorByUserId(app.supabase, request.user!.id);
    const enabled = gradingEnabled(app);
    const empty = {
      status: (enabled ? 'READY' : 'PREPARING') as RankingStatus,
      reason: enabled ? null : app.env.COMMUNITY_PREDICTIONS_ENABLED ? 'GRADING_OFF' : 'PREDICTIONS_OFF',
      min_graded: ACCURACY_MIN_GRADED,
      summary: null,
      items: [],
    };
    if (author === null) return empty;

    let rows: MyPredictionRow[];
    try {
      rows = await listMyPredictions(app.supabase, author.id);
    } catch (error) {
      if (!isMissingDbObject(error)) throw error;
      rows = await listMyPredictionsWithoutGradings(app.supabase, author.id);
    }
    const now = new Date();
    const items = rows.map((r) => {
      const grading = Array.isArray(r.grading) ? (r.grading[0] ?? null) : r.grading;
      const status = predictionResultStatus({
        outcome: grading?.outcome ?? null,
        releaseDatetime: r.event?.release_datetime ?? null,
        windowMinutes: r.window_minutes,
        now,
      });
      return {
        post_id: r.post_id,
        title: r.post?.title ?? '',
        post_status: r.post?.status ?? null,
        fx_pair: r.fx_pair?.symbol ?? null,
        event_name: r.event?.indicator?.display_name ?? r.event?.indicator?.name ?? null,
        release_datetime: r.event ? formatIsoSeconds(new Date(r.event.release_datetime)) : null,
        direction: r.direction,
        direction_label: DIRECTION_LABEL[r.direction],
        window_minutes: r.window_minutes,
        predicted_at: formatIsoSeconds(new Date(r.created_at)),
        graded_at: grading ? formatIsoSeconds(new Date(grading.graded_at)) : null,
        result: enabled ? resultView(status) : PREPARING_RESULT,
      };
    });
    const count = (outcome: GradeOutcome) =>
      items.filter((i) => 'status' in i.result && i.result.status === outcome).length;
    return {
      ...empty,
      summary: enabled ? summarizeAccuracy({ hits: count('HIT'), misses: count('MISS'), draws: count('DRAW') }) : null,
      items,
    };
  });
}

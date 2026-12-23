import { resultTypeForIndicator } from '../domain/resultType.js';
import { valueDecimalsForIndicator } from '../domain/valueDecimals.js';
import type { FastifyInstance } from 'fastify';
import {
  listEventsInRange,
  listMajorFx,
  listRelatedFxPairsForIndicators,
  listSnapshotsForEvents,
} from '../repositories/homeRepository.js';
import { priceFeaturesEnabled } from '../authorization/priceFeatures.js';
import { getHomeFxPairSymbols } from '../repositories/userSettingsRepository.js';
import { resolveDayRangeUtc } from '../domain/timezone.js';
import { homeQuerySchema } from '../schemas/home.js';
import { mapEventDataStatus, type EconomicEventDbStatus } from '../domain/dataQuality.js';
import {
  HOME_SPEECHES_MAX,
  homeSpeechesRange,
  readHomeSpeechRunsSafely,
  toHomeSpeechesStatus,
  toHomeSpeechItem,
} from '../domain/homeSpeeches.js';
import { resolvePublicBaseUrl } from '../domain/speakerPhotos.js';
import { SPEECH_HOME_PROVIDER } from '../ingestion/quality/metrics.js';
import { listRecentDeliveredSpeeches, listSpeechIngestionRuns } from '../repositories/speechesRepository.js';
import { withTiming } from '../utils/requestTiming.js';
import { createEventDataAsOfProvider } from '../domain/eventDataAsOf.js';
import { createIngestionLogReader } from '../repositories/ingestionRepository.js';
import { resolvePastReleaseAccess } from '../authorization/pastReleaseAccess.js';
import { pastReleaseLimitFor, redactRelease } from '../domain/pastReleaseAccess.js';

/**
 * GET /home — api-design.md §12. "最近のイベント" is not a separate
 * field/endpoint (H-2, resolved) — the client splits this same day-scoped
 * `events` array by `status` (SCHEDULED vs RELEASED) itself.
 *
 * `speeches` (v1.27, 直近の要人発言): the latest DELIVERED speeches of the
 * last 7 days (relative to now, not `date`), newest first, max 3 — see
 * src/domain/homeSpeeches.ts.
 *
 * `speeches_status` (v1.34, 任意項目): 要人発言の取得状況(frb_calendar の
 * ingest:speeches の実行記録から。toHomeSpeechesStatus)。`speeches` は変えない。
 */
export function registerHomeRoutes(app: FastifyInstance): void {
  // app.supabase は登録時ではなく最初の要求で読む(テストの差し替え・登録順に依存しない)。
  const readDataAsOf = createEventDataAsOfProvider(
    { latestSuccessAt: (job) => createIngestionLogReader(app.supabase).latestSuccessAt(job) },
    app.log,
  );
  app.get('/home', async (request) =>
    withTiming(
      'GET /home',
      async (mark) => {
        const query = homeQuerySchema.parse(request.query);
        const { startUtc, endUtc } = resolveDayRangeUtc(query.date, query.timezone);

        const events = await listEventsInRange(app.supabase, startUtc, endUtc);
        // HQ承認(2026-10-21)「/homeの各段階の所要時間」: 3段階それぞれの終わりに印を付ける(処理の順番は変えない)。
        mark('events');

        // HQ指示(2026-10-20)「`/home`の独立したDB取得処理を安全に並列化する」:
        // 以下4つ(v1.34 で speechRuns を追加して5つ)はいずれも`events`(とその上の`request.user!.id`/現在時刻)
        // だけに依存し、互いには依存しない(snapshotsとrelatedFxPairsは両方
        // `events`から作る配列を使うだけで、片方の結果を使って片方を呼んで
        // いるわけではない)。直列6回のawaitを、依存関係のある部分だけ順に
        // 待つ形に変えた — 取得対象・フィルタ条件・返却データは一切変えて
        // いない(各関数自体は無変更)。
        const now = new Date();
        const withPrices = priceFeaturesEnabled(app);
        const speechRange = homeSpeechesRange(now);
        const [snapshots, relatedFxPairsByIndicator, homeFxPairSymbols, recentSpeeches, speechRuns, pastReleaseAccess] =
          await Promise.all([
            listSnapshotsForEvents(
              app.supabase,
              events.map((event) => event.id),
            ),
            listRelatedFxPairsForIndicators(
              app.supabase,
              events.map((event) => event.indicator_id),
            ),
            // SCR-026: the user's home.fx_pairs (in that order), else the default 3.
            // 価格由来の機能が無効なら major_fx は [] なので、読まない(priceFeaturesEnabled)。
            withPrices ? getHomeFxPairSymbols(app.supabase, request.user!.id) : Promise.resolve([]),
            listRecentDeliveredSpeeches(
              app.supabase,
              speechRange.from.toISOString(),
              speechRange.to.toISOString(),
              HOME_SPEECHES_MAX,
            ),
            // v1.34 speeches_status(HQ承認 2026-10-23): 他の取得とは独立(ingestion_logs を読むだけ)。
            // 読めなくても /home は 200 のまま(null → stale。readHomeSpeechRunsSafely)。
            readHomeSpeechRunsSafely(() => listSpeechIngestionRuns(app.supabase, SPEECH_HOME_PROVIDER), request.log),
            // HQ判断 2026-10-22: FREE は指標ごとに直近3回より古い RELEASED の値を隠す。
            // これも`events`だけに依存する。
            resolvePastReleaseAccess(app.supabase, request.user!.id, events),
          ]);
        mark('parallel');
        const snapshotByEventId = new Map(snapshots.map((snapshot) => [snapshot.event_id, snapshot]));
        // majorFxはhomeFxPairSymbolsの結果が無いと呼べないため、これだけは
        // 上の並列処理の後に残す(依存関係があるため直列のまま)。
        const majorFx = withPrices ? await listMajorFx(app.supabase, homeFxPairSymbols) : [];
        mark('major_fx');
        const baseUrl = resolvePublicBaseUrl(app.env.PUBLIC_BASE_URL, request);
        const dataAsOf = await readDataAsOf(now);

        return {
          date: query.date,
          timezone: query.timezone,
          events: events.map((event) => {
            const snapshot = snapshotByEventId.get(event.id);
            return redactRelease(
              {
                event_id: event.id,
                indicator_id: event.indicator_id,
                indicator_name: event.indicator_name,
                display_name: event.indicator_display_name,
                country_code: event.country_code,
                currency_code: event.currency_code,
                unit: event.unit,
                importance: event.importance,
                release_datetime: event.release_datetime,
                release_datetime_precision: event.release_datetime_precision,
                status: event.status,
                data_status: mapEventDataStatus(event.data_status as EconomicEventDbStatus),
                // 結果の値が出るか(VALUE / NONE、domain/resultType.ts)。NONE = FOMC議事要旨(発表後「公表済み」)
                result_type: resultTypeForIndicator(event.indicator_code),
                // v1.46: 値を表示する小数の桁数(BLS の%の指標は 1、それ以外は null。domain/valueDecimals.ts)
                value_decimals: valueDecimalsForIndicator(event.indicator_code),
                forecast: snapshot?.forecast ?? null,
                actual: snapshot?.actual ?? null,
                previous: snapshot?.previous ?? null,
                surprise: snapshot?.surprise ?? null,
                surprise_direction: snapshot?.surprise_direction ?? null,
                related_fx_pairs: relatedFxPairsByIndicator.get(event.indicator_id) ?? [],
              },
              pastReleaseAccess.lockedIds.has(event.id),
              pastReleaseAccess.previousLockedIds.has(event.id),
            );
          }),
          past_release_limit: pastReleaseLimitFor(pastReleaseAccess.plan),
          major_fx: majorFx,
          speeches: recentSpeeches.map((speech) => toHomeSpeechItem(speech, baseUrl, app.env.SPEECH_TEXT_EXPOSED)),
          speeches_status: toHomeSpeechesStatus(speechRuns, now),
          // 追加フィールド(v1.50): 予定の取り込みの最終成功時刻。古いクライアントは無視する。
          data_as_of: dataAsOf,
        };
      },
      request.log,
    ),
  );
}

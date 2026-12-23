import { buildDataAsOf, type DataAsOf } from './marketAnalysis.js';

/**
 * /calendar と /home の「最終更新」(`data_as_of`)の元。画面に出る予定(economic_events)は次の取り込みジョブが作る。
 * 最も古い最後の SUCCESS で決める(1 つでも未実行・読めないなら as_of は null・is_stale は true = 画面は嘘をつかない)。
 * policy_rates / speeches は予定の一覧には出ないので含めない。
 */
export const EVENT_SCHEDULE_JOBS: readonly string[] = [
  'ingest:retail-sales-schedule',
  'ingest:fomc-schedule',
  'ingest:boj-ecb-schedule',
  'ingest:jp-cpi-schedule',
  'ingest:gb-au-ca-schedules',
  'ingest:initial-claims-schedule',
  'ingest:us-more-schedules',
  'ingest:more-global-schedules',
];

/** 応答の鮮度の再計算を抑える(/home は頻繁に呼ばれる)。ジョブは 6 時間おきなので 60 秒で十分。 */
export const EVENT_DATA_AS_OF_TTL_MS = 60_000;

export interface LatestSuccessReader {
  latestSuccessAt(job: string): Promise<string | null>;
}

export interface WarnLogger {
  warn(obj: unknown, msg?: string): void;
}

/**
 * 鮮度を読む関数を作る。読み取りが失敗した(または SUCCESS が無い)ジョブは null として数える
 * = is_stale true。ここで例外は投げない(予定の一覧を鮮度の読み取り失敗で落とさない)。
 */
export function createEventDataAsOfProvider(
  reader: LatestSuccessReader,
  log: WarnLogger,
  ttlMs: number = EVENT_DATA_AS_OF_TTL_MS,
): (now: Date) => Promise<DataAsOf> {
  let cached: { readAtMs: number; jobs: Array<{ job: string; lastSuccessAt: string | null }> } | null = null;
  return async (now: Date): Promise<DataAsOf> => {
    if (!cached || now.getTime() - cached.readAtMs >= ttlMs || now.getTime() < cached.readAtMs) {
      const jobs = await Promise.all(
        EVENT_SCHEDULE_JOBS.map(async (job) => ({
          job,
          lastSuccessAt: await reader.latestSuccessAt(job).catch((error: unknown) => {
            log.warn({ err: error, job }, 'data_as_of: ingestion log unavailable');
            return null;
          }),
        })),
      );
      cached = { readAtMs: now.getTime(), jobs };
    }
    // is_stale は毎回その時点の now で計算し直す(キャッシュの間に基準を超えても気づける)。
    return buildDataAsOf(cached.jobs, now);
  };
}

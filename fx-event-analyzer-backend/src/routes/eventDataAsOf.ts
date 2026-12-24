import type { FastifyInstance } from 'fastify';
import { createEventDataAsOfProvider } from '../domain/eventDataAsOf.js';
import type { DataAsOf } from '../domain/marketAnalysis.js';
import { createIngestionLogReader } from '../repositories/ingestionRepository.js';

/**
 * 検索・指標・イベント・要人発言の一覧/詳細が `data_as_of` を載せるための共通の読み取り口(api-design v1.51)。
 * 鮮度を読めなくても本体の応答は落とさない(読めない = as_of null・is_stale true)。
 * app.supabase は登録時ではなく最初の要求で読む(テストの差し替えに依存しない)。
 */
export function createRouteDataAsOf(app: FastifyInstance): (now?: Date) => Promise<DataAsOf> {
  const provider = createEventDataAsOfProvider(
    { latestSuccessAt: async (job) => createIngestionLogReader(app.supabase).latestSuccessAt(job) },
    app.log,
  );
  return (now: Date = new Date()) => provider(now);
}

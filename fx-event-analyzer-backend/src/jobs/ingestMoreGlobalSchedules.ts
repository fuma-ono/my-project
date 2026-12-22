import 'dotenv/config';
import { loadEnv } from '../config/env.js';
import { createSupabaseClient } from '../db/supabaseClient.js';
import { MORE_GLOBAL_SCHEDULES } from '../ingestion/mappings/moreGlobalSchedules.js';
import { readOnlyIngestionStore } from '../ingestion/pipelines/blsCalendar.js';
import { ingestOfficialScheduleTables } from '../ingestion/pipelines/officialScheduleTable.js';
import { JobCounters } from '../ingestion/runner.js';
import { runMoreGlobalSchedulesJob } from '../ingestion/scheduleJobs.js';
import { createIngestionRepository } from '../repositories/ingestionRepository.js';

/**
 * 日本失業率・日本GDP・ユーロ圏GDP・ミシガン大学消費者信頼感指数の発表予定と、BoE・RBA・BoC の会合日程を、公式日程の表
 * (ingestion/mappings/moreGlobalSchedules.ts。2026-12-22 に公式ページで確認した日付だけ)から economic_events に入れる。
 * 外部へのアクセスは無い。値は入れない。
 *
 *   npm run ingest:more-global-schedules
 *   npm run ingest:more-global-schedules -- --dry-run   # 書かない(ingestion_logs にも)
 *
 * 前提: migration 20261223000001(各指標の行。無い指標の表は何も書かずにエラー)。アプリ内スケジューラでも動く。Exit 0 / 1。
 */
async function main(): Promise<void> {
  const env = loadEnv();
  const store = createIngestionRepository(createSupabaseClient(env));
  if (process.argv.includes('--dry-run')) {
    const counters = new JobCounters();
    const planned = await ingestOfficialScheduleTables(
      { store: readOnlyIngestionStore(store), tables: MORE_GLOBAL_SCHEDULES, dryRun: true },
      counters,
    );
    console.log(
      JSON.stringify({
        job: 'ingest:more-global-schedules',
        dry_run: true,
        would_insert: planned.inserted,
        would_update: planned.updated,
        unchanged: planned.unchanged,
        past: planned.past,
        removed: planned.removed,
        errors: counters.errorMessages,
        at: new Date().toISOString(),
      }),
    );
    process.exitCode = counters.errors > 0 ? 1 : 0;
    return;
  }
  const result = await runMoreGlobalSchedulesJob(store);
  const d = result.counters.details;
  console.log(
    JSON.stringify({
      job: 'ingest:more-global-schedules',
      status: result.status,
      fetched: result.counters.fetched,
      success: result.counters.success,
      inserted: d.inserted,
      updated: d.updated,
      unchanged: d.unchanged,
      past: d.past,
      removed: d.removed,
      errors: result.counters.errorMessages,
      at: new Date().toISOString(),
    }),
  );
  if (result.status === 'FAILURE') process.exitCode = 1;
}

main().catch((error: unknown) => {
  console.error(JSON.stringify({ job: 'ingest:more-global-schedules', error: String(error) }));
  process.exit(1);
});

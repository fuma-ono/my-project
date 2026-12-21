import 'dotenv/config';
import { loadEnv } from '../config/env.js';
import { createSupabaseClient } from '../db/supabaseClient.js';
import { usMoreScheduleTables } from '../ingestion/mappings/usMoreSchedules.js';
import { readOnlyIngestionStore } from '../ingestion/pipelines/blsCalendar.js';
import { ingestOfficialScheduleTables } from '../ingestion/pipelines/officialScheduleTable.js';
import { JobCounters } from '../ingestion/runner.js';
import { runUsMoreSchedulesJob } from '../ingestion/scheduleJobs.js';
import { createIngestionRepository } from '../repositories/ingestionRepository.js';

/**
 * 米国の追加指標の発表予定: ISM製造業(第1営業日)・ISM非製造業(第3営業日)は規則から生成、GDP・PCE・コアPCE(BEA)と
 * 耐久財受注(Census)は公式日程の表(ingestion/mappings/usMoreSchedules.ts)から economic_events に入れる。
 * 外部へのアクセスは無い。値は入れない。
 *
 *   npm run ingest:us-more-schedules
 *   npm run ingest:us-more-schedules -- --dry-run   # 書かない(ingestion_logs にも)
 *
 * 前提: migration 20261222000001(各指標の行。無い指標の表は何も書かずにエラー)。アプリ内スケジューラでも動く。Exit 0 / 1。
 */
async function main(): Promise<void> {
  const env = loadEnv();
  const store = createIngestionRepository(createSupabaseClient(env));
  if (process.argv.includes('--dry-run')) {
    const counters = new JobCounters();
    const planned = await ingestOfficialScheduleTables(
      { store: readOnlyIngestionStore(store), tables: usMoreScheduleTables(new Date()), dryRun: true },
      counters,
    );
    console.log(
      JSON.stringify({
        job: 'ingest:us-more-schedules',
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
  const result = await runUsMoreSchedulesJob(store);
  const d = result.counters.details;
  console.log(
    JSON.stringify({
      job: 'ingest:us-more-schedules',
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
  console.error(JSON.stringify({ job: 'ingest:us-more-schedules', error: String(error) }));
  process.exit(1);
});

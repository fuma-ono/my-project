import 'dotenv/config';
import { loadEnv } from '../config/env.js';
import { createSupabaseClient } from '../db/supabaseClient.js';
import { readOnlyIngestionStore } from '../ingestion/pipelines/blsCalendar.js';
import { ingestInitialClaimsSchedule } from '../ingestion/pipelines/initialClaimsSchedule.js';
import { JobCounters } from '../ingestion/runner.js';
import { runInitialClaimsScheduleJob } from '../ingestion/scheduleJobs.js';
import { createIngestionRepository } from '../repositories/ingestionRepository.js';

/**
 * 米新規失業保険申請件数(US_INITIAL_CLAIMS、週次)の発表予定: 毎週木曜 08:30 America/New_York(夏時間込み)、木曜が
 * 連邦の祝日なら水曜、という規則から決定的に生成(ingestion/mappings/initialClaimsSchedule.ts。今日-7日〜今日+400日)し、
 * economic_events に入れる。外部へのアクセスは無い。値は入れない。
 *
 *   npm run ingest:initial-claims-schedule
 *   npm run ingest:initial-claims-schedule -- --dry-run   # 書かない(ingestion_logs にも)
 *
 * 前提: migration 20261221000001(US_INITIAL_CLAIMS の指標)。アプリ内スケジューラ(INGEST_SCHEDULER_ENABLED=true)でも動く。Exit 0 / 1。
 */
async function main(): Promise<void> {
  const env = loadEnv();
  const store = createIngestionRepository(createSupabaseClient(env));
  if (process.argv.includes('--dry-run')) {
    const counters = new JobCounters();
    const planned = await ingestInitialClaimsSchedule({ store: readOnlyIngestionStore(store), dryRun: true }, counters);
    console.log(
      JSON.stringify({
        job: 'ingest:initial-claims-schedule',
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
  const result = await runInitialClaimsScheduleJob(store);
  const d = result.counters.details;
  console.log(
    JSON.stringify({
      job: 'ingest:initial-claims-schedule',
      status: result.status,
      fetched: result.counters.fetched,
      success: result.counters.success,
      inserted: d.inserted,
      updated: d.updated,
      unchanged: d.unchanged,
      past: d.past,
      removed: d.removed,
      skipped: result.counters.skipReasons,
      errors: result.counters.errorMessages,
      at: new Date().toISOString(),
    }),
  );
  if (result.status === 'FAILURE') process.exitCode = 1;
}

main().catch((error: unknown) => {
  console.error(JSON.stringify({ job: 'ingest:initial-claims-schedule', error: String(error) }));
  process.exit(1);
});

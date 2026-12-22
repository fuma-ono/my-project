import 'dotenv/config';
import { loadEnv } from '../config/env.js';
import { createSupabaseClient } from '../db/supabaseClient.js';
import { DATA_QUALITY_JOB } from '../ingestion/dataQuality.js';
import { runDataQualityCheckJob } from '../ingestion/scheduleJobs.js';
import { createDataQualityReader } from '../repositories/dataQualityRepository.js';
import { createIngestionRepository } from '../repositories/ingestionRepository.js';

/**
 * リリース前後のデータ品質チェック(設計: release_data_operations_plan_2026-12-22 §2)。DB は読むだけで、書くのは自分の
 * ingestion_logs の 1 行(結果と件数)だけ。結果は GET /status が要約して返す。in-process scheduler が毎サイクル最後に動かす。
 *
 *   npm run ingest:data-quality-check
 *
 * Exit 0(ERROR のチェックが無い)/ 1(ERROR あり、または読み取り失敗)。
 */
async function main(): Promise<void> {
  const supabase = createSupabaseClient(loadEnv());
  const result = await runDataQualityCheckJob(createIngestionRepository(supabase), {
    dataQualityReader: createDataQualityReader(supabase),
  });
  console.log(
    JSON.stringify({
      job: DATA_QUALITY_JOB,
      status: result.status,
      summary: result.counters.details.summary,
      issues: (result.counters.details.checks as { code: string; severity: string; message: string }[] | undefined)
        ?.filter((c) => c.severity !== 'OK')
        .map((c) => `${c.severity} ${c.code}: ${c.message}`),
      errors: result.counters.errorMessages,
      at: new Date().toISOString(),
    }),
  );
  if (result.counters.errors > 0) process.exitCode = 1;
}

main().catch((error: unknown) => {
  console.error(JSON.stringify({ job: DATA_QUALITY_JOB, error: String(error) }));
  process.exit(1);
});

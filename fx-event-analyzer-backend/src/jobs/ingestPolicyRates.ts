import 'dotenv/config';
import { loadEnv } from '../config/env.js';
import { createSupabaseClient } from '../db/supabaseClient.js';
import {
  fetchPolicyRateSeries,
  KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
  POLICY_RATE_SERIES,
} from '../ingestion/adapters/policyRateSources.js';
import { ingestPolicyRates, POLICY_RATES_JOB, POLICY_RATES_LOG_PROVIDER } from '../ingestion/pipelines/policyRates.js';
import { JobCounters, runIngestionJob } from '../ingestion/runner.js';
import { createIngestionRepository } from '../repositories/ingestionRepository.js';
import { createPolicyRateStore } from '../repositories/policyRatesRepository.js';

/**
 * 日銀(基準貸付利率)・ECB(預金ファシリティ・主要リファイナンス・限界貸付の 3 金利)の政策金利の変更点を policy_rates に入れる
 * (市場分析 R4a。pipelines/policyRates.ts)。
 *
 *   npm run ingest:policy-rates              # 書く
 *   npm run ingest:policy-rates -- --dry-run # 書かず、入れる件数だけ数える(取得は行う)
 *
 * 外部へのアクセスは ECB Data Portal 3 回と日銀の時系列 API 1 回(キー不要)。定期実行・workflow には登録していない(手動で動かす)。
 * 前提: migration 20261214000001(policy_rates)が適用済み(無ければ書き込みがエラーになる)。Exit 0 / 1。
 */
const dryRun = process.argv.includes('--dry-run');

async function main(): Promise<void> {
  const env = loadEnv();
  const supabase = createSupabaseClient(env);
  const result = await runIngestionJob(
    createIngestionRepository(supabase),
    { provider: POLICY_RATES_LOG_PROVIDER, dataType: 'ECONOMIC_EVENT', job: POLICY_RATES_JOB },
    async (counters: JobCounters) => {
      await ingestPolicyRates(
        {
          store: createPolicyRateStore(supabase),
          series: POLICY_RATE_SERIES,
          unavailable: KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
          fetchSeries: (spec, sinceDate) => fetchPolicyRateSeries(spec, {}, sinceDate),
          dryRun,
        },
        counters,
      );
    },
  );
  console.log(
    JSON.stringify({
      job: POLICY_RATES_JOB,
      dry_run: dryRun,
      status: result.status,
      ...result.counters.details,
      skipped: result.counters.skipReasons,
      errors: result.counters.errorMessages,
      at: new Date().toISOString(),
    }),
  );
  if (result.status === 'FAILURE') process.exitCode = 1;
}

main().catch((error: unknown) => {
  console.error(JSON.stringify({ job: POLICY_RATES_JOB, error: String(error) }));
  process.exit(1);
});

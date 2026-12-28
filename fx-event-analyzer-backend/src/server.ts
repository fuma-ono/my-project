import 'dotenv/config';
import { buildApp } from './app.js';
import { loadEnv } from './config/env.js';
import { createSupabaseClient } from './db/supabaseClient.js';
import { startInProcessSchedulerSafely, type InProcessScheduler } from './ingestion/inProcessScheduler.js';
import { startSettlementScheduler, type SettlementScheduler } from './services/communitySettlementScheduler.js';
import { createDataQualityReader } from './repositories/dataQualityRepository.js';
import { createPolicyRateStore } from './repositories/policyRatesRepository.js';
import { createIngestionLogReader, createIngestionRepository } from './repositories/ingestionRepository.js';

const env = loadEnv();
const supabase = createSupabaseClient(env);
const app = buildApp({ env, supabase });

let scheduler: InProcessScheduler | null = null;
let settlementScheduler: SettlementScheduler | null = null;

async function start(): Promise<void> {
  try {
    await app.listen({ port: env.PORT, host: env.HOST });
    // HQ承認(2026-10-21)「サーバー起動開始からlisten完了までの時間」: process.uptime() は
    // プロセスの起動(モジュールの読み込みを含む)からの秒数。Render の起動直後かを見分ける目印にもなる。
    app.log.info({ event: 'startup_timing', listen_ms: Math.round(process.uptime() * 1000) }, 'startup timing');
    // 2026-12-21 オーナー指示: INGEST_SCHEDULER_ENABLED=true のときだけ、予定表系の取り込みをこのプロセスで定期実行する(既定 off)。
    // 失敗しても API は止めない(startInProcessSchedulerSafely がログだけ残す)。
    scheduler = startInProcessSchedulerSafely(
      () => ({
        env: {
          ...process.env,
          SUPABASE_URL: env.SUPABASE_URL,
          SUPABASE_SERVICE_ROLE_KEY: env.SUPABASE_SERVICE_ROLE_KEY,
        },
        store: createIngestionRepository(supabase),
        policyRateStore: createPolicyRateStore(supabase),
        dataQualityReader: createDataQualityReader(supabase),
        latestSuccessAt: (job) => createIngestionLogReader(supabase).latestSuccessAt(job),
        latestAttemptStartedAt: (job) => createIngestionLogReader(supabase).latestAttemptStartedAt(job),
        logger: app.log,
      }),
      app.log,
    );
    // 予想の答え合わせ(COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED=true かつ DEV のデータベースのときだけ。既定 off)。失敗しても API は止めない。
    try {
      settlementScheduler = startSettlementScheduler({
        env: {
          ...process.env,
          SUPABASE_URL: env.SUPABASE_URL,
          SUPABASE_SERVICE_ROLE_KEY: env.SUPABASE_SERVICE_ROLE_KEY,
        },
        supabase,
        switches: {
          predictionsEnabled: env.COMMUNITY_PREDICTIONS_ENABLED,
          gradingEnabled: env.COMMUNITY_GRADING_ENABLED,
          priceFeaturesEnabled: env.PRICE_FEATURES_ENABLED,
        },
        logger: app.log,
      });
    } catch (error) {
      app.log.error(
        { event: 'community_settlement_start_failed', error: String(error) },
        'settlement scheduler not started',
      );
    }
  } catch (error) {
    app.log.error(error);
    process.exit(1);
  }
}

async function shutdown(signal: string): Promise<void> {
  app.log.info({ signal }, 'Shutting down');
  try {
    scheduler?.stop();
    settlementScheduler?.stop();
    await app.close();
    process.exit(0);
  } catch (error) {
    app.log.error(error, 'Error during shutdown');
    process.exit(1);
  }
}

process.on('SIGTERM', () => void shutdown('SIGTERM'));
process.on('SIGINT', () => void shutdown('SIGINT'));

void start();

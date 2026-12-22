import 'dotenv/config';
import { buildApp } from './app.js';
import { loadEnv } from './config/env.js';
import { createSupabaseClient } from './db/supabaseClient.js';
import { startInProcessScheduler } from './ingestion/inProcessScheduler.js';
import { createPolicyRateStore } from './repositories/policyRatesRepository.js';
import { createIngestionLogReader, createIngestionRepository } from './repositories/ingestionRepository.js';

const env = loadEnv();
const supabase = createSupabaseClient(env);
const app = buildApp({ env, supabase });

async function start(): Promise<void> {
  try {
    await app.listen({ port: env.PORT, host: env.HOST });
    // HQ承認(2026-10-21)「サーバー起動開始からlisten完了までの時間」: process.uptime() は
    // プロセスの起動(モジュールの読み込みを含む)からの秒数。Render の起動直後かを見分ける目印にもなる。
    app.log.info({ event: 'startup_timing', listen_ms: Math.round(process.uptime() * 1000) }, 'startup timing');
    // 2026-12-21 オーナー指示: INGEST_SCHEDULER_ENABLED=true のときだけ、予定表系の取り込みをこのプロセスで定期実行する(既定 off)。
    startInProcessScheduler({
      env: { ...process.env, SUPABASE_URL: env.SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY: env.SUPABASE_SERVICE_ROLE_KEY },
      store: createIngestionRepository(supabase),
      policyRateStore: createPolicyRateStore(supabase),
      latestSuccessAt: (job) => createIngestionLogReader(supabase).latestSuccessAt(job),
      logger: app.log,
    });
  } catch (error) {
    app.log.error(error);
    process.exit(1);
  }
}

async function shutdown(signal: string): Promise<void> {
  app.log.info({ signal }, 'Shutting down');
  try {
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

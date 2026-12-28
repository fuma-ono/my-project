import { assertDevTarget } from '../ingestion/devTarget.js';
import { parseCommunitySettlementSchedulerEnabled } from '../config/communityRankings.js';
import { settlePredictions, type SettlementResult, type SettlementSwitches } from './communitySettlement.js';
import type { SupabaseClient } from '@supabase/supabase-js';

/**
 * In-process timer for the prediction settlement job. Same safety shape as src/ingestion/inProcessScheduler.ts:
 * - Off by default: started from server.ts only when COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED === 'true'.
 * - assertDevTarget first: when it throws (the database is not the DEV project), log and never schedule.
 * - One run at a time (a cycle that starts while one is running is skipped); a failure is logged and never stops the
 *   timer or crashes the server.
 * - The job itself still needs the prediction / grading / price switches (communitySettlement.ts) and reports SKIPPED otherwise.
 * - Never logs secrets: only counts, statuses and error messages.
 */
export const SETTLEMENT_FIRST_RUN_DELAY_MS = 120_000;
export const SETTLEMENT_INTERVAL_MS = 10 * 60_000;

export interface SettlementLogger {
  info(obj: Record<string, unknown>, msg?: string): void;
  warn(obj: Record<string, unknown>, msg?: string): void;
  error(obj: Record<string, unknown>, msg?: string): void;
}

export interface SettlementSchedulerDeps {
  env: Readonly<Record<string, string | undefined>>;
  supabase: SupabaseClient;
  switches: SettlementSwitches;
  logger: SettlementLogger;
  now?: () => Date;
  firstRunDelayMs?: number;
  intervalMs?: number;
  /** Test seam: replaces the settlement call. */
  run?: (supabase: SupabaseClient, switches: SettlementSwitches, now: Date) => Promise<SettlementResult>;
}

export interface SettlementScheduler {
  stop(): void;
  /** Runs one cycle now. Resolves with false when skipped by the lock. */
  runCycle(): Promise<boolean>;
}

export function startSettlementScheduler(deps: SettlementSchedulerDeps): SettlementScheduler | null {
  const { logger } = deps;
  if (!parseCommunitySettlementSchedulerEnabled(deps.env)) return null;
  try {
    assertDevTarget(deps.env);
  } catch (error) {
    logger.error(
      { event: 'community_settlement_refused', reason: error instanceof Error ? error.message : String(error) },
      'community settlement scheduler not started',
    );
    return null;
  }
  const now = deps.now ?? (() => new Date());
  const run = deps.run ?? ((supabase, switches, at) => settlePredictions(supabase, switches, at));
  let running = false;

  async function runCycle(): Promise<boolean> {
    if (running) {
      logger.warn({ event: 'community_settlement_busy' }, 'previous settlement still running; skipped');
      return false;
    }
    running = true;
    try {
      const result = await run(deps.supabase, deps.switches, now());
      logger.info({ event: 'community_settlement', ...result }, 'community settlement finished');
    } catch (error) {
      logger.error({ event: 'community_settlement_failed', error: String(error) }, 'community settlement failed');
    } finally {
      running = false;
    }
    return true;
  }

  const tick = () => {
    void runCycle();
  };
  let interval: ReturnType<typeof setInterval> | null = null;
  const first = setTimeout(() => {
    tick();
    interval = setInterval(tick, deps.intervalMs ?? SETTLEMENT_INTERVAL_MS);
    interval.unref?.();
  }, deps.firstRunDelayMs ?? SETTLEMENT_FIRST_RUN_DELAY_MS);
  first.unref?.();
  logger.info({ event: 'community_settlement_started' }, 'community settlement scheduler started');

  return {
    runCycle,
    stop() {
      clearTimeout(first);
      if (interval) clearInterval(interval);
    },
  };
}

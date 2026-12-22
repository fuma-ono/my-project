/**
 * In-process scheduler (owner directive 2026-12-21: ingestion must complete by itself, without GitHub
 * workflow_dispatch). Runs the schedule-only ingestion jobs (src/ingestion/scheduleJobs.ts) inside the API
 * process: first run ~90 s after boot, then every 6 hours while the process is alive.
 *
 * - Off by default; started from server.ts only when INGEST_SCHEDULER_ENABLED === 'true'.
 * - assertDevTarget first: when it throws, log and never schedule.
 * - Jobs run strictly one after another; a re-entrancy lock skips a cycle that starts while one is running.
 * - Each job is wrapped: a failure (or a throw) is logged and never stops the other jobs or crashes the server.
 * - A job is skipped when ingestion_logs shows a SUCCESS for it within the last 5 hours (restarts / wake-ups of
 *   the host do not re-run needlessly). If that check itself fails the job runs (all jobs are idempotent).
 * - Per-job backoff: a job whose latest attempt (any status, e.g. a persistent PARTIAL/FAILURE) started within the
 *   last 30 minutes is skipped too (needs latestAttemptStartedAt; a failing check never blocks the run).
 * - Never logs secrets: only job names, statuses, counts and error messages.
 */
import type { DataQualityReader } from './dataQuality.js';
import { assertDevTarget } from './devTarget.js';
import type { JobResult } from './runner.js';
import type { PolicyRateStore } from './pipelines/policyRates.js';
import { SCHEDULE_JOBS, type ScheduledJobDef } from './scheduleJobs.js';
import type { IngestionStore } from './store.js';

export const SCHEDULER_FIRST_RUN_DELAY_MS = 90_000;
export const SCHEDULER_INTERVAL_MS = 6 * 3_600_000;
export const SCHEDULER_RECENT_SUCCESS_MS = 5 * 3_600_000;
/** Backoff for a job whose latest attempt (any status) started this recently: a persistently PARTIAL/FAILURE job is not re-run on every restart. */
export const SCHEDULER_RECENT_ATTEMPT_MS = 30 * 60_000;

export interface SchedulerLogger {
  info(obj: Record<string, unknown>, msg?: string): void;
  warn(obj: Record<string, unknown>, msg?: string): void;
  error(obj: Record<string, unknown>, msg?: string): void;
}

export interface InProcessSchedulerDeps {
  env: Readonly<Record<string, string | undefined>>;
  store: IngestionStore;
  /** policy_rates read/write for the policy-rates job (optional; the job reports an error without it). */
  policyRateStore?: PolicyRateStore;
  /** Read-only queries for the data-quality job (optional; the job reports an error without it). */
  dataQualityReader?: DataQualityReader;
  /** completed_at (ISO) of the latest SUCCESS of `job`, or null. */
  latestSuccessAt: (job: string) => Promise<string | null>;
  /** started_at (ISO) of the latest attempt of `job` with any status, or null. Optional: without it only the SUCCESS skip applies. */
  latestAttemptStartedAt?: (job: string) => Promise<string | null>;
  logger: SchedulerLogger;
  jobs?: readonly ScheduledJobDef[];
  now?: () => Date;
  firstRunDelayMs?: number;
  intervalMs?: number;
  recentSuccessMs?: number;
  recentAttemptMs?: number;
}

export interface InProcessScheduler {
  /** Stops the timers (a run in progress finishes). */
  stop(): void;
  /** Runs one cycle now (also what the timer calls). Resolves with false when skipped by the lock. */
  runCycle(): Promise<boolean>;
}

export function isSchedulerEnabled(env: Readonly<Record<string, string | undefined>>): boolean {
  return env.INGEST_SCHEDULER_ENABLED === 'true';
}

/** Returns null (and schedules nothing) when disabled or when the target is not the DEV database. */
export function startInProcessScheduler(deps: InProcessSchedulerDeps): InProcessScheduler | null {
  const { logger } = deps;
  if (!isSchedulerEnabled(deps.env)) return null;
  try {
    assertDevTarget(deps.env);
  } catch (error) {
    logger.error(
      { event: 'ingest_scheduler_refused', reason: error instanceof Error ? error.message : String(error) },
      'in-process ingestion scheduler not started',
    );
    return null;
  }

  const jobs = deps.jobs ?? SCHEDULE_JOBS;
  const now = deps.now ?? (() => new Date());
  const recentMs = deps.recentSuccessMs ?? SCHEDULER_RECENT_SUCCESS_MS;
  const attemptMs = deps.recentAttemptMs ?? SCHEDULER_RECENT_ATTEMPT_MS;
  let running = false;

  async function runOne(def: ScheduledJobDef): Promise<void> {
    try {
      let last: string | null = null;
      try {
        last = await deps.latestSuccessAt(def.job);
      } catch (error) {
        logger.warn(
          { event: 'ingest_scheduler_recent_check_failed', job: def.job, error: String(error) },
          'recent-success check failed; running the job',
        );
      }
      if (last !== null && now().getTime() - Date.parse(last) < recentMs) {
        logger.info({ event: 'ingest_scheduler_skip_recent', job: def.job, last_success_at: last }, 'job skipped');
        return;
      }
      if (deps.latestAttemptStartedAt) {
        let attempt: string | null = null;
        try {
          attempt = await deps.latestAttemptStartedAt(def.job);
        } catch (error) {
          logger.warn(
            { event: 'ingest_scheduler_attempt_check_failed', job: def.job, error: String(error) },
            'recent-attempt check failed; running the job',
          );
        }
        if (attempt !== null && now().getTime() - Date.parse(attempt) < attemptMs) {
          logger.info(
            { event: 'ingest_scheduler_skip_recent_attempt', job: def.job, last_attempt_at: attempt },
            'job skipped (recent attempt)',
          );
          return;
        }
      }
      const result: JobResult = await def.run(deps.store, {
        ...(deps.policyRateStore ? { policyRateStore: deps.policyRateStore } : {}),
        ...(deps.dataQualityReader ? { dataQualityReader: deps.dataQualityReader } : {}),
      });
      logger.info(
        {
          event: 'ingest_scheduler_job',
          job: def.job,
          status: result.status,
          fetched: result.counters.fetched,
          success: result.counters.success,
          errors: result.counters.errors,
        },
        'job finished',
      );
    } catch (error) {
      logger.error({ event: 'ingest_scheduler_job_failed', job: def.job, error: String(error) }, 'job threw');
    }
  }

  async function runCycle(): Promise<boolean> {
    if (running) {
      logger.warn({ event: 'ingest_scheduler_busy' }, 'previous cycle still running; skipped');
      return false;
    }
    running = true;
    try {
      for (const def of jobs) await runOne(def);
    } finally {
      running = false;
    }
    return true;
  }

  const tick = () => {
    void runCycle().catch((error: unknown) =>
      logger.error({ event: 'ingest_scheduler_cycle_failed', error: String(error) }, 'cycle failed'),
    );
  };
  let interval: ReturnType<typeof setInterval> | null = null;
  const first = setTimeout(() => {
    tick();
    interval = setInterval(tick, deps.intervalMs ?? SCHEDULER_INTERVAL_MS);
    interval.unref?.();
  }, deps.firstRunDelayMs ?? SCHEDULER_FIRST_RUN_DELAY_MS);
  first.unref?.();
  logger.info(
    { event: 'ingest_scheduler_started', jobs: jobs.map((j) => j.job) },
    'in-process ingestion scheduler started',
  );

  return {
    runCycle,
    stop() {
      clearTimeout(first);
      if (interval) clearInterval(interval);
    },
  };
}

/**
 * Builds the deps (repositories etc.) and starts the scheduler, never throwing: the scheduler is optional, so a
 * synchronous failure (client construction, a bad env) is logged and the API keeps serving. Returns the handle (or null).
 */
export function startInProcessSchedulerSafely(
  buildDeps: () => InProcessSchedulerDeps,
  logger: SchedulerLogger,
): InProcessScheduler | null {
  try {
    return startInProcessScheduler(buildDeps());
  } catch (error) {
    logger.error(
      { event: 'ingest_scheduler_start_failed', error: error instanceof Error ? error.message : String(error) },
      'in-process ingestion scheduler could not start; the API continues without it',
    );
    return null;
  }
}

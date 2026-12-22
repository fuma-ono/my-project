/* eslint-disable @typescript-eslint/require-await -- fake async jobs/readers */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  SCHEDULER_FIRST_RUN_DELAY_MS,
  SCHEDULER_INTERVAL_MS,
  isSchedulerEnabled,
  startInProcessScheduler,
  startInProcessSchedulerSafely,
  type InProcessSchedulerDeps,
} from '../../src/ingestion/inProcessScheduler.js';
import { JobCounters, type JobResult } from '../../src/ingestion/runner.js';
import { SCHEDULE_JOBS, type ScheduledJobDef } from '../../src/ingestion/scheduleJobs.js';
import { MemoryIngestionStore } from '../helpers/memoryIngestionStore.js';

const REF = 'abcdefghijklmnopqrst';
function jwt(ref: string): string {
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
  return `${b64({ alg: 'HS256' })}.${b64({ ref })}.sig`;
}
const DEV_ENV = {
  INGEST_SCHEDULER_ENABLED: 'true',
  DEV_PROJECT_REF: REF,
  SUPABASE_URL: `https://${REF}.supabase.co`,
  SUPABASE_SERVICE_ROLE_KEY: jwt(REF),
};

const okResult = (): JobResult => ({ status: 'SUCCESS', counters: new JobCounters() });

function makeLogger() {
  return { info: vi.fn(), warn: vi.fn(), error: vi.fn() };
}

describe('in-process scheduler', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-21T00:00:00Z'));
  });
  afterEach(() => vi.useRealTimers());

  function setup(overrides: Partial<InProcessSchedulerDeps> & { order?: string[] } = {}) {
    const order: string[] = overrides.order ?? [];
    const jobs: ScheduledJobDef[] = ['a', 'b', 'c'].map((name) => ({
      job: name,
      run: vi.fn(async () => {
        order.push(name);
        return okResult();
      }),
    }));
    const logger = makeLogger();
    const deps: InProcessSchedulerDeps = {
      env: DEV_ENV,
      store: new MemoryIngestionStore(),
      latestSuccessAt: vi.fn(async () => null),
      logger,
      jobs,
      ...overrides,
    };
    return { deps, jobs, logger, order };
  }

  it('is disabled by default', () => {
    expect(isSchedulerEnabled({})).toBe(false);
    expect(isSchedulerEnabled({ INGEST_SCHEDULER_ENABLED: 'TRUE' })).toBe(false);
    const { deps, jobs } = setup({ env: { ...DEV_ENV, INGEST_SCHEDULER_ENABLED: undefined } });
    expect(startInProcessScheduler(deps)).toBeNull();
    vi.advanceTimersByTime(10 * 3_600_000);
    expect(jobs[0]!.run).not.toHaveBeenCalled();
  });

  it('refuses a non-DEV target: logs and never schedules', async () => {
    const { deps, jobs, logger } = setup({
      env: { ...DEV_ENV, SUPABASE_URL: 'https://prodprodprodprodprod.supabase.co' },
    });
    expect(startInProcessScheduler(deps)).toBeNull();
    await vi.advanceTimersByTimeAsync(24 * 3_600_000);
    expect(jobs[0]!.run).not.toHaveBeenCalled();
    expect(logger.error).toHaveBeenCalledOnce();
    expect(JSON.stringify(logger.error.mock.calls)).not.toContain(DEV_ENV.SUPABASE_SERVICE_ROLE_KEY);
  });

  it('first run after ~90s, then every 6 hours, jobs in order', async () => {
    const { deps, jobs, order } = setup();
    const s = startInProcessScheduler(deps)!;
    expect(s).not.toBeNull();
    await vi.advanceTimersByTimeAsync(SCHEDULER_FIRST_RUN_DELAY_MS - 1);
    expect(order).toEqual([]);
    await vi.advanceTimersByTimeAsync(1);
    expect(order).toEqual(['a', 'b', 'c']);
    // latestSuccessAt is faked as null, so the next cycle runs again
    await vi.advanceTimersByTimeAsync(SCHEDULER_INTERVAL_MS);
    expect(order).toEqual(['a', 'b', 'c', 'a', 'b', 'c']);
    expect(jobs[1]!.run).toHaveBeenCalledTimes(2);
    s.stop();
    await vi.advanceTimersByTimeAsync(SCHEDULER_INTERVAL_MS * 2);
    expect(order).toHaveLength(6);
  });

  it('runs strictly sequentially and the lock skips an overlapping cycle', async () => {
    let active = 0;
    let maxActive = 0;
    let release!: () => void;
    const gate = new Promise<void>((r) => (release = r));
    const slow: ScheduledJobDef = {
      job: 'slow',
      run: vi.fn(async () => {
        active += 1;
        maxActive = Math.max(maxActive, active);
        await gate;
        active -= 1;
        return okResult();
      }),
    };
    const next: ScheduledJobDef = { job: 'next', run: vi.fn(async () => okResult()) };
    const { deps, logger } = setup({ jobs: [slow, next] });
    const s = startInProcessScheduler(deps)!;
    const first = s.runCycle();
    await vi.advanceTimersByTimeAsync(0);
    expect(await s.runCycle()).toBe(false); // lock
    expect(next.run).not.toHaveBeenCalled(); // sequential: next waits for slow
    expect(logger.warn).toHaveBeenCalled();
    release();
    expect(await first).toBe(true);
    expect(next.run).toHaveBeenCalledOnce();
    expect(slow.run).toHaveBeenCalledOnce();
    expect(maxActive).toBe(1);
    expect(await s.runCycle()).toBe(true); // lock released
    s.stop();
  });

  it('a throwing or failing job does not stop the others', async () => {
    const order: string[] = [];
    const jobs: ScheduledJobDef[] = [
      {
        job: 'boom',
        run: async () => {
          order.push('boom');
          throw new Error('boom');
        },
      },
      {
        job: 'fail',
        run: async () => {
          order.push('fail');
          return { status: 'FAILURE', counters: new JobCounters() };
        },
      },
      {
        job: 'ok',
        run: async () => {
          order.push('ok');
          return okResult();
        },
      },
    ];
    const { deps, logger } = setup({ jobs });
    const s = startInProcessScheduler(deps)!;
    expect(await s.runCycle()).toBe(true);
    expect(order).toEqual(['boom', 'fail', 'ok']);
    expect(logger.error).toHaveBeenCalledWith(expect.objectContaining({ job: 'boom' }), expect.any(String));
    s.stop();
  });

  it('skips a job with a SUCCESS within 5 hours, runs it after', async () => {
    const recent = new Date(Date.now() - 4 * 3_600_000).toISOString();
    const old = new Date(Date.now() - 6 * 3_600_000).toISOString();
    const latest: Record<string, string | null> = { a: recent, b: old, c: null };
    const { deps, jobs } = setup({ latestSuccessAt: async (job) => latest[job] ?? null });
    const s = startInProcessScheduler(deps)!;
    await s.runCycle();
    expect(jobs[0]!.run).not.toHaveBeenCalled();
    expect(jobs[1]!.run).toHaveBeenCalledOnce();
    expect(jobs[2]!.run).toHaveBeenCalledOnce();
    s.stop();
  });

  it('backs off a job whose latest attempt (any status) started within 30 minutes', async () => {
    const at = (minAgo: number) => new Date(Date.now() - minAgo * 60_000).toISOString();
    const attempts: Record<string, string | null> = { a: at(10), b: at(45), c: null };
    const { deps, jobs, logger } = setup({ latestAttemptStartedAt: async (job) => attempts[job] ?? null });
    const s = startInProcessScheduler(deps)!;
    await s.runCycle();
    expect(jobs[0]!.run).not.toHaveBeenCalled();
    expect(jobs[1]!.run).toHaveBeenCalledOnce();
    expect(jobs[2]!.run).toHaveBeenCalledOnce();
    expect(logger.info).toHaveBeenCalledWith(
      expect.objectContaining({ event: 'ingest_scheduler_skip_recent_attempt', job: 'a' }),
      expect.any(String),
    );
    // 30 minutes later the same job runs again
    await vi.advanceTimersByTimeAsync(21 * 60_000);
    await s.runCycle();
    expect(jobs[0]!.run).toHaveBeenCalledOnce();
    s.stop();
  });

  it('still runs the job when the recent-attempt check fails, and keeps the 5h SUCCESS skip', async () => {
    const recent = new Date(Date.now() - 4 * 3_600_000).toISOString();
    const { deps, jobs } = setup({
      latestSuccessAt: async (job) => (job === 'a' ? recent : null),
      latestAttemptStartedAt: async () => {
        throw new Error('db down');
      },
    });
    const s = startInProcessScheduler(deps)!;
    await s.runCycle();
    expect(jobs[0]!.run).not.toHaveBeenCalled();
    expect(jobs[1]!.run).toHaveBeenCalledOnce();
    s.stop();
  });

  it('startInProcessSchedulerSafely: a synchronous failure while building the deps is logged, never thrown', () => {
    const logger = makeLogger();
    const result = startInProcessSchedulerSafely(() => {
      throw new Error('client construction failed');
    }, logger);
    expect(result).toBeNull();
    expect(logger.error).toHaveBeenCalledWith(
      expect.objectContaining({ event: 'ingest_scheduler_start_failed', error: 'client construction failed' }),
      expect.any(String),
    );
    // a healthy start returns the handle
    const { deps } = setup();
    const ok = startInProcessSchedulerSafely(() => deps, logger);
    expect(ok).not.toBeNull();
    ok!.stop();
  });

  it('runs the job when the recent-success check itself fails', async () => {
    const { deps, jobs } = setup({
      latestSuccessAt: async () => {
        throw new Error('db down');
      },
    });
    const s = startInProcessScheduler(deps)!;
    await s.runCycle();
    expect(jobs.every((j) => (j.run as ReturnType<typeof vi.fn>).mock.calls.length === 1)).toBe(true);
    s.stop();
  });

  it('the production job list is the schedule jobs, the policy-rates loader and the data-quality check', () => {
    expect(SCHEDULE_JOBS.map((j) => j.job)).toEqual([
      'ingest:retail-sales-schedule',
      'ingest:fomc-schedule',
      'ingest:boj-ecb-schedule',
      'ingest:jp-cpi-schedule',
      'ingest:gb-au-ca-schedules',
      'ingest:initial-claims-schedule',
      'ingest:us-more-schedules',
      'ingest:more-global-schedules',
      'ingest:policy-rates',
      'ingest:data-quality-check',
    ]);
  });
});

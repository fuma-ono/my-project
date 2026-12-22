/**
 * GET /status payload (public: no auth, no secrets, no row ids). Derived from the latest `ingest:data-quality-check`
 * run (ingestion_logs.details) plus the latest SUCCESS time per ingest job.
 */
import { DATA_QUALITY_JOB, JOB_EXPECTATIONS, type CheckResult, type Severity } from './dataQuality.js';

export const STATUS_MAX_RUN_AGE_MS = 13 * 3_600_000;
export const STATUS_JOBS: readonly string[] = [...JOB_EXPECTATIONS.map((j) => j.job), DATA_QUALITY_JOB];

export interface DataQualityRunRecord {
  completed_at: string;
  details: Record<string, unknown> | null;
}

export interface StatusReader {
  latestDataQualityRun(): Promise<DataQualityRunRecord | null>;
  /** ISO of the latest SUCCESS per job (null when none). */
  latestSuccessByJob(jobs: readonly string[]): Promise<Record<string, string | null>>;
}

export interface StatusIssue {
  code: string;
  severity: Severity;
  message: string;
}

export interface StatusBody {
  status: 'ok' | 'degraded' | 'error';
  checked_at: string;
  reason?: string;
  last_successful_ingest: Record<string, string>;
  data_quality: {
    ran_at: string | null;
    counts: Record<Severity, number>;
    issues: StatusIssue[];
  };
  version: string | null;
}

const EMPTY_COUNTS = (): Record<Severity, number> => ({ OK: 0, WARN: 0, ERROR: 0 });

/** First 7 hex chars of a commit sha, or null (an unset / malformed env value is never echoed). */
export function shortCommit(raw: string | undefined): string | null {
  return raw && /^[0-9a-f]{7,40}$/i.test(raw) ? raw.slice(0, 7).toLowerCase() : null;
}

function readChecks(details: Record<string, unknown> | null): CheckResult[] | null {
  const checks = details?.checks;
  if (!Array.isArray(checks)) return null;
  return (checks as Partial<CheckResult>[]).filter(
    (c): c is CheckResult =>
      !!c &&
      typeof c.code === 'string' &&
      typeof c.message === 'string' &&
      (c.severity === 'OK' || c.severity === 'WARN' || c.severity === 'ERROR'),
  );
}

export function buildStatus(input: {
  now: Date;
  run: DataQualityRunRecord | null;
  successes: Record<string, string | null>;
  commit: string | undefined;
}): StatusBody {
  const { now, run, successes } = input;
  const last: Record<string, string> = {};
  for (const [job, at] of Object.entries(successes)) if (at) last[job] = at;
  const body: StatusBody = {
    status: 'degraded',
    checked_at: now.toISOString(),
    last_successful_ingest: last,
    data_quality: { ran_at: null, counts: EMPTY_COUNTS(), issues: [] },
    version: shortCommit(input.commit),
  };
  const checks = run ? readChecks(run.details) : null;
  if (!run || !checks) {
    body.reason = 'data_quality_not_run';
    return body;
  }
  const counts = EMPTY_COUNTS();
  const issues: StatusIssue[] = [];
  for (const c of checks) {
    counts[c.severity] += 1;
    if (c.severity !== 'OK') issues.push({ code: c.code, severity: c.severity, message: c.message });
  }
  body.data_quality = { ran_at: new Date(run.completed_at).toISOString(), counts, issues };
  if (now.getTime() - Date.parse(run.completed_at) > STATUS_MAX_RUN_AGE_MS) {
    body.status = counts.ERROR > 0 ? 'error' : 'degraded';
    body.reason = 'data_quality_run_stale';
  } else {
    body.status = counts.ERROR > 0 ? 'error' : counts.WARN > 0 ? 'degraded' : 'ok';
  }
  return body;
}

export function errorStatus(now: Date, commit: string | undefined): StatusBody {
  return {
    status: 'error',
    checked_at: now.toISOString(),
    reason: 'status_read_failed',
    last_successful_ingest: {},
    data_quality: { ran_at: null, counts: EMPTY_COUNTS(), issues: [] },
    version: shortCommit(commit),
  };
}

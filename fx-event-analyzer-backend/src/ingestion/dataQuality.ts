/**
 * Release data-quality checks (design: release_data_operations_plan_2026-12-22, section 2).
 *
 * Pure check functions over a snapshot of what the DB holds (fixtures in tests), plus `runDataQualityCheck`, the
 * body of the job `ingest:data-quality-check`. The job is READ-ONLY against the data tables: its only write is its
 * own ingestion_logs row (through runIngestionJob), whose details carry the check results and the totals that the
 * next run compares against (sudden-drop check) and that GET /status summarises.
 * Messages carry counts and indicator codes only: no row ids, no secrets (they are shown by the public /status).
 */
import { expiringTables, TABLE_VALIDITY_WARN_DAYS, type TableValidity } from './mappings/tableValidity.js';
import type { JobCounters } from './runner.js';

export const DATA_QUALITY_JOB = 'ingest:data-quality-check';
export const DATA_QUALITY_LOG_PROVIDER = 'data_quality_check';

export type Severity = 'OK' | 'WARN' | 'ERROR';

export interface CheckResult {
  code: string;
  severity: Severity;
  message: string;
  counts: Record<string, number>;
  /** Short non-secret items (indicator codes, "country/rate"), capped. Empty when OK. */
  items: string[];
}

const DAY_MS = 86_400_000;
const HOUR_MS = 3_600_000;
const MAX_ITEMS = 20;

// ---- Snapshot types (what the reader supplies) ---------------------------------------------------------------

export interface IndicatorInfo {
  code: string;
  country_code: string;
  frequency: string;
  is_active: boolean;
}

/** A SCHEDULED economic_events row (no ids: the checks need only these). */
export interface ScheduledEventInfo {
  indicator_code: string;
  release_datetime: string;
}

export interface PolicyRatePoint {
  country_code: string;
  rate_type: string;
  effective_on: string; // YYYY-MM-DD
  rate_percent: number;
}

export interface JobLogEntry {
  job: string;
  status: 'SUCCESS' | 'FAILURE' | 'PARTIAL';
  started_at: string;
  completed_at: string | null;
}

/** A run that the pre-ingest guard stopped (ingestion_logs.error_message carries INGEST_GUARD_MARKER). */
export interface GuardBlockEntry {
  job: string;
  started_at: string;
}

export interface DataQualityTotals {
  events: number;
  policy_rates: number;
}

export interface DataQualitySnapshot {
  now: Date;
  indicators: readonly IndicatorInfo[];
  /** SCHEDULED events from `now` through the longest horizon. */
  upcomingEvents: readonly ScheduledEventInfo[];
  policyRates: readonly PolicyRatePoint[];
  /** ingestion_logs rows of the last ~14 days (any job, any status). */
  jobLogs: readonly JobLogEntry[];
  totals: DataQualityTotals;
  /** Guard-stopped runs of the last ~14 days. Absent = not read (check reports OK). */
  guardBlocks?: readonly GuardBlockEntry[];
  /** Override of the human-table registry (tests). Default: TABLE_VALIDITIES. */
  tableValidities?: readonly TableValidity[];
  /** Totals recorded by the previous data-quality run, or null (first run / unreadable). */
  previousTotals: DataQualityTotals | null;
}

export interface DataQualityReader {
  listIndicators(): Promise<IndicatorInfo[]>;
  /** status SCHEDULED, release_datetime in [fromIso, toIso). */
  listScheduledEvents(fromIso: string, toIso: string): Promise<ScheduledEventInfo[]>;
  countEvents(): Promise<number>;
  listPolicyRates(): Promise<PolicyRatePoint[]>;
  listJobLogs(sinceIso: string): Promise<JobLogEntry[]>;
  /** Runs stopped by the pre-ingest guard since `sinceIso`. Optional: a reader without it skips the check. */
  listGuardBlocks?(sinceIso: string): Promise<GuardBlockEntry[]>;
  /** details of the latest data-quality run, or null. */
  previousRunDetails(): Promise<Record<string, unknown> | null>;
}

// ---- Expectation tables (human-maintained; see docs/projects/fx-event-analyzer/release-data-operations.md) -----

/** Days ahead in which an indicator must have at least one SCHEDULED event. */
export const HORIZON_WEEKLY_DAYS = 14;
export const HORIZON_MONTHLY_DAYS = 45;
export const HORIZON_QUARTERLY_DAYS = 120;
export const HORIZON_MEETING_DAYS = 120;
export const MAX_HORIZON_DAYS = 120;

const WEEKLY_CODES = new Set(['US_INITIAL_CLAIMS']);
const QUARTERLY_CODES = new Set(['US_GDP', 'JP_GDP', 'EU_GDP', 'AU_WPI_QOQ']);
const MEETING_CODE = /_(FOMC|BOJ_RATE|ECB_RATE|BOE_RATE|RBA_RATE|BOC_RATE)$/;
/** Minutes follow a meeting by ~3 weeks and meetings are ~6 weeks apart. */
const MINUTES_CODES = new Set(['US_FOMC_MINUTES']);

export interface ExpectedHorizon {
  days: number;
  /** true when the code is in the explicit tables (a miss is an ERROR); false when derived from `frequency` (WARN). */
  explicit: boolean;
}

/** null = not checked (IRREGULAR or unknown frequency). */
export function expectedHorizon(ind: IndicatorInfo): ExpectedHorizon | null {
  if (WEEKLY_CODES.has(ind.code)) return { days: HORIZON_WEEKLY_DAYS, explicit: true };
  if (MINUTES_CODES.has(ind.code)) return { days: 60, explicit: true };
  if (MEETING_CODE.test(ind.code)) return { days: HORIZON_MEETING_DAYS, explicit: true };
  if (QUARTERLY_CODES.has(ind.code)) return { days: HORIZON_QUARTERLY_DAYS, explicit: true };
  if (ind.frequency === 'MONTHLY') return { days: HORIZON_MONTHLY_DAYS, explicit: true };
  if (ind.frequency === 'QUARTERLY') return { days: HORIZON_QUARTERLY_DAYS, explicit: false };
  return null; // IRREGULAR and anything else
}

/** Local time zone of the publisher, by indicator country. Unknown country: the time checks are skipped. */
export const COUNTRY_TIME_ZONES: Readonly<Record<string, string>> = {
  US: 'America/New_York',
  JP: 'Asia/Tokyo',
  EU: 'Europe/Brussels',
  GB: 'Europe/London',
  AU: 'Australia/Sydney',
  CA: 'America/Toronto',
};

export const EARLIEST_LOCAL_HOUR = 5;

/** Cadence of the ingest jobs: success older than this is a WARN; older than 3x (or never) an ERROR. */
export const JOB_EXPECTATIONS: readonly { job: string; maxAgeHours: number; optional: boolean }[] = [
  { job: 'ingest:retail-sales-schedule', maxAgeHours: 13, optional: false },
  { job: 'ingest:fomc-schedule', maxAgeHours: 13, optional: false },
  { job: 'ingest:boj-ecb-schedule', maxAgeHours: 13, optional: false },
  { job: 'ingest:jp-cpi-schedule', maxAgeHours: 13, optional: false },
  { job: 'ingest:gb-au-ca-schedules', maxAgeHours: 13, optional: false },
  { job: 'ingest:initial-claims-schedule', maxAgeHours: 13, optional: false },
  { job: 'ingest:us-more-schedules', maxAgeHours: 13, optional: false },
  { job: 'ingest:more-global-schedules', maxAgeHours: 13, optional: false },
  { job: 'ingest:policy-rates', maxAgeHours: 13, optional: false },
  // Not run by the in-process scheduler: checked only once it has run at all within the log window.
  { job: 'ingest:speeches', maxAgeHours: 8, optional: true },
];

export const CONSECUTIVE_FAILURES_ERROR = 3;
export const POLICY_RATE_STALE_DAYS = 120;
export const POLICY_RATE_JUMP_PTS = 2.0;
/** Only steps this recent are reported: policy_rates is append-only, so an old (real) jump would warn forever. */
export const POLICY_RATE_JUMP_LOOKBACK_DAYS = 180;
export const COUNT_DROP_RATIO = 0.2;
export const LOG_LOOKBACK_DAYS = 14;

// ---- helpers --------------------------------------------------------------------------------------------------

function result(
  code: string,
  severity: Severity,
  message: string,
  counts: Record<string, number>,
  items: string[] = [],
): CheckResult {
  return { code, severity, message, counts, items: items.slice(0, MAX_ITEMS) };
}

/** Local calendar parts of an instant in `timeZone`: weekday (0=Sun..6=Sat) and hour. */
export function localParts(iso: string, timeZone: string): { weekday: number; hour: number } | null {
  const ms = Date.parse(iso);
  if (Number.isNaN(ms)) return null;
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    weekday: 'short',
    hour: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(new Date(ms));
  const wd = parts.find((p) => p.type === 'weekday')?.value;
  const hour = Number(parts.find((p) => p.type === 'hour')?.value);
  const weekday = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(wd ?? '');
  if (weekday < 0 || Number.isNaN(hour)) return null;
  return { weekday, hour };
}

// ---- (a) schedule coverage --------------------------------------------------------------------------------

/** Max indicator codes spelled out in the SCHEDULE_COVERAGE message (shown by GET /status; codes are not secrets). */
export const COVERAGE_MESSAGE_MAX_CODES = 10;

function missingCodesMessage(count: number, entries: readonly string[]): string {
  const codes = entries.map((e) => e.replace(/ \(\d+d\)$/, ''));
  const shown = codes.slice(0, COVERAGE_MESSAGE_MAX_CODES).join(', ');
  const more = codes.length > COVERAGE_MESSAGE_MAX_CODES ? ` (+${codes.length - COVERAGE_MESSAGE_MAX_CODES} more)` : '';
  return `${count} indicator(s) have no SCHEDULED event in the expected horizon: ${shown}${more}`;
}

export function checkScheduleCoverage(s: DataQualitySnapshot): CheckResult {
  const code = 'SCHEDULE_COVERAGE';
  const nowMs = s.now.getTime();
  const byIndicator = new Map<string, number[]>();
  for (const e of s.upcomingEvents) {
    const t = Date.parse(e.release_datetime);
    if (Number.isNaN(t) || t < nowMs) continue;
    const list = byIndicator.get(e.indicator_code) ?? [];
    list.push(t);
    byIndicator.set(e.indicator_code, list);
  }
  const errors: string[] = [];
  const warns: string[] = [];
  let checked = 0;
  for (const ind of s.indicators) {
    if (!ind.is_active) continue;
    const horizon = expectedHorizon(ind);
    if (!horizon) continue;
    checked += 1;
    const limit = nowMs + horizon.days * DAY_MS;
    const covered = (byIndicator.get(ind.code) ?? []).some((t) => t <= limit);
    if (!covered) (horizon.explicit ? errors : warns).push(`${ind.code} (${horizon.days}d)`);
  }
  const counts = { checked, missing: errors.length + warns.length };
  if (errors.length > 0)
    return result(code, 'ERROR', missingCodesMessage(errors.length, errors), counts, [...errors, ...warns]);
  if (warns.length > 0) return result(code, 'WARN', missingCodesMessage(warns.length, warns), counts, warns);
  return result(code, 'OK', `all ${checked} checked indicators have upcoming events`, counts);
}

// ---- (b) event shape --------------------------------------------------------------------------------------

export function checkDuplicateEvents(s: DataQualitySnapshot): CheckResult {
  const code = 'EVENT_DUPLICATES';
  const seen = new Set<string>();
  const dup = new Set<string>();
  for (const e of s.upcomingEvents) {
    const t = Date.parse(e.release_datetime);
    const key = `${e.indicator_code}|${Number.isNaN(t) ? e.release_datetime : t}`;
    if (seen.has(key)) dup.add(e.indicator_code);
    seen.add(key);
  }
  if (dup.size === 0) return result(code, 'OK', 'no duplicate events', { duplicates: 0 });
  return result(
    code,
    'ERROR',
    `${dup.size} indicator(s) have duplicate events (same release time)`,
    { duplicates: dup.size },
    [...dup].sort(),
  );
}

function zoneByIndicator(indicators: readonly IndicatorInfo[]): Map<string, string> {
  const map = new Map<string, string>();
  for (const ind of indicators) {
    const zone = COUNTRY_TIME_ZONES[ind.country_code];
    if (zone) map.set(ind.code, zone);
  }
  return map;
}

export function checkWeekendEvents(s: DataQualitySnapshot): CheckResult {
  const code = 'EVENT_WEEKEND';
  const zones = zoneByIndicator(s.indicators);
  const bad = new Set<string>();
  let n = 0;
  for (const e of s.upcomingEvents) {
    const zone = zones.get(e.indicator_code);
    const p = zone ? localParts(e.release_datetime, zone) : null;
    if (p && (p.weekday === 0 || p.weekday === 6)) {
      n += 1;
      bad.add(e.indicator_code);
    }
  }
  if (n === 0) return result(code, 'OK', 'no events on a local weekend', { events: 0 });
  return result(
    code,
    'ERROR',
    `${n} event(s) fall on a local Saturday/Sunday`,
    { events: n, indicators: bad.size },
    [...bad].sort(),
  );
}

export function checkEventHours(s: DataQualitySnapshot): CheckResult {
  const code = 'EVENT_HOURS';
  const zones = zoneByIndicator(s.indicators);
  const bad = new Set<string>();
  let n = 0;
  for (const e of s.upcomingEvents) {
    const zone = zones.get(e.indicator_code);
    const p = zone ? localParts(e.release_datetime, zone) : null;
    if (p && p.hour < EARLIEST_LOCAL_HOUR) {
      n += 1;
      bad.add(e.indicator_code);
    }
  }
  if (n === 0) return result(code, 'OK', `no events before ${EARLIEST_LOCAL_HOUR}:00 local`, { events: 0 });
  return result(
    code,
    'ERROR',
    `${n} event(s) are scheduled before ${EARLIEST_LOCAL_HOUR}:00 local time`,
    { events: n, indicators: bad.size },
    [...bad].sort(),
  );
}

// ---- (c) job freshness and failures -------------------------------------------------------------------

function latestSuccessMs(logs: readonly JobLogEntry[], job: string): number | null {
  let best: number | null = null;
  for (const l of logs) {
    if (l.job !== job || l.status !== 'SUCCESS') continue;
    const t = Date.parse(l.completed_at ?? l.started_at);
    if (!Number.isNaN(t) && (best === null || t > best)) best = t;
  }
  return best;
}

export function checkJobFreshness(s: DataQualitySnapshot): CheckResult {
  const code = 'JOB_FRESHNESS';
  const errors: string[] = [];
  const warns: string[] = [];
  let checked = 0;
  for (const exp of JOB_EXPECTATIONS) {
    const hasAnyLog = s.jobLogs.some((l) => l.job === exp.job);
    if (exp.optional && !hasAnyLog) continue;
    checked += 1;
    const last = latestSuccessMs(s.jobLogs, exp.job);
    if (last === null) {
      errors.push(`${exp.job}: no success in ${LOG_LOOKBACK_DAYS}d`);
      continue;
    }
    const ageH = (s.now.getTime() - last) / HOUR_MS;
    if (ageH > exp.maxAgeHours * 3) errors.push(`${exp.job}: last success ${Math.floor(ageH)}h ago`);
    else if (ageH > exp.maxAgeHours) warns.push(`${exp.job}: last success ${Math.floor(ageH)}h ago`);
  }
  const counts = { checked, stale: errors.length + warns.length };
  if (errors.length > 0)
    return result(code, 'ERROR', `${errors.length} ingest job(s) have no recent success`, counts, [
      ...errors,
      ...warns,
    ]);
  if (warns.length > 0)
    return result(code, 'WARN', `${warns.length} ingest job(s) are later than their cadence`, counts, warns);
  return result(code, 'OK', `all ${checked} ingest jobs succeeded within their cadence`, counts);
}

export function checkJobFailures(s: DataQualitySnapshot): CheckResult {
  const code = 'JOB_FAILURES';
  const failing: string[] = [];
  for (const exp of JOB_EXPECTATIONS) {
    const recent = s.jobLogs
      .filter((l) => l.job === exp.job)
      .sort((a, b) => Date.parse(b.started_at) - Date.parse(a.started_at))
      .slice(0, CONSECUTIVE_FAILURES_ERROR);
    if (recent.length === CONSECUTIVE_FAILURES_ERROR && recent.every((l) => l.status === 'FAILURE'))
      failing.push(exp.job);
  }
  if (failing.length === 0) return result(code, 'OK', 'no job failed 3 times in a row', { failing: 0 });
  return result(
    code,
    'ERROR',
    `${failing.length} job(s) failed ${CONSECUTIVE_FAILURES_ERROR} times in a row`,
    { failing: failing.length },
    failing,
  );
}

// ---- (d) policy rates ---------------------------------------------------------------------------------

function groupSeries(rows: readonly PolicyRatePoint[]): Map<string, PolicyRatePoint[]> {
  const map = new Map<string, PolicyRatePoint[]>();
  for (const r of rows) {
    const key = `${r.country_code}/${r.rate_type}`;
    const list = map.get(key) ?? [];
    list.push(r);
    map.set(key, list);
  }
  for (const list of map.values()) list.sort((a, b) => a.effective_on.localeCompare(b.effective_on));
  return map;
}

export function checkPolicyRatesFresh(s: DataQualitySnapshot): CheckResult {
  const code = 'POLICY_RATE_STALE';
  const series = groupSeries(s.policyRates);
  if (series.size === 0) return result(code, 'ERROR', 'policy_rates has no rows', { series: 0 });
  const lastOk = latestSuccessMs(s.jobLogs, 'ingest:policy-rates');
  const ingestRecentlyOk = lastOk !== null && s.now.getTime() - lastOk <= 24 * HOUR_MS;
  const stale: string[] = [];
  for (const [key, list] of series) {
    const latest = Date.parse(`${list[list.length - 1]!.effective_on}T00:00:00Z`);
    const ageDays = (s.now.getTime() - latest) / DAY_MS;
    // Append-only: no new row simply means "unchanged", fine as long as the loader confirmed it recently.
    if (ageDays > POLICY_RATE_STALE_DAYS && !ingestRecentlyOk) stale.push(key);
  }
  if (stale.length === 0)
    return result(code, 'OK', 'policy rate series are current', { series: series.size, stale: 0 });
  return result(
    code,
    'WARN',
    `${stale.length} policy rate series are older than ${POLICY_RATE_STALE_DAYS} days and the loader has not succeeded in 24h`,
    { series: series.size, stale: stale.length },
    stale.sort(),
  );
}

export function checkPolicyRateJumps(s: DataQualitySnapshot): CheckResult {
  const code = 'POLICY_RATE_JUMP';
  const cutoff = s.now.getTime() - POLICY_RATE_JUMP_LOOKBACK_DAYS * DAY_MS;
  const jumps: string[] = [];
  for (const [key, list] of groupSeries(s.policyRates)) {
    for (let i = 1; i < list.length; i += 1) {
      const cur = list[i]!;
      if (Date.parse(`${cur.effective_on}T00:00:00Z`) < cutoff) continue;
      if (Math.abs(cur.rate_percent - list[i - 1]!.rate_percent) > POLICY_RATE_JUMP_PTS)
        jumps.push(`${key} ${cur.effective_on}`);
    }
  }
  if (jumps.length === 0)
    return result(code, 'OK', `no policy rate step above ${POLICY_RATE_JUMP_PTS} pts`, { jumps: 0 });
  return result(
    code,
    'WARN',
    `${jumps.length} policy rate step(s) above ${POLICY_RATE_JUMP_PTS} pts in the last ${POLICY_RATE_JUMP_LOOKBACK_DAYS} days`,
    { jumps: jumps.length },
    jumps,
  );
}

// ---- (e) sudden count drops ---------------------------------------------------------------------------

function checkDrop(code: string, label: string, current: number, previous: number | null): CheckResult {
  if (previous === null || previous <= 0)
    return result(code, 'OK', `${label}: no previous total to compare (baseline recorded)`, { current });
  const dropped = (previous - current) / previous;
  if (dropped > COUNT_DROP_RATIO) {
    return result(
      code,
      'ERROR',
      `${label} dropped ${Math.round(dropped * 100)}% since the previous run (${previous} -> ${current})`,
      { current, previous },
    );
  }
  return result(code, 'OK', `${label} total is stable`, { current, previous });
}

export function checkCountDrops(s: DataQualitySnapshot): CheckResult[] {
  return [
    checkDrop('COUNT_DROP_EVENTS', 'economic_events', s.totals.events, s.previousTotals?.events ?? null),
    checkDrop('COUNT_DROP_POLICY_RATES', 'policy_rates', s.totals.policy_rates, s.previousTotals?.policy_rates ?? null),
  ];
}

// ---- (f) table validity and the pre-ingest guard -----------------------------------------------------

export function checkTableValidity(s: DataQualitySnapshot): CheckResult {
  const code = 'TABLE_VALIDITY';
  const found = expiringTables(s.now, s.tableValidities);
  if (found.length === 0)
    return result(code, 'OK', `no human-verified schedule table expires within ${TABLE_VALIDITY_WARN_DAYS} days`, {
      expiring: 0,
    });
  const expired = found.filter((f) => f.daysLeft < 0).length;
  const items = found.map((f) => `${f.id} until ${f.validUntil} (${f.daysLeft}d)`);
  const shown = found
    .slice(0, COVERAGE_MESSAGE_MAX_CODES)
    .map((f) => f.id)
    .join(', ');
  const more = found.length > COVERAGE_MESSAGE_MAX_CODES ? ` (+${found.length - COVERAGE_MESSAGE_MAX_CODES} more)` : '';
  return result(
    code,
    'WARN',
    `${found.length} schedule table(s) expire within ${TABLE_VALIDITY_WARN_DAYS} days or already expired (${expired}): ${shown}${more}`,
    { expiring: found.length, expired },
    items,
  );
}

/** A guard-stopped run that no later SUCCESS of the same job has cleared. */
export function checkIngestGuard(s: DataQualitySnapshot): CheckResult {
  const code = 'INGEST_GUARD';
  const open: string[] = [];
  const latestBlock = new Map<string, number>();
  for (const b of s.guardBlocks ?? []) {
    const t = Date.parse(b.started_at);
    if (!Number.isNaN(t) && t > (latestBlock.get(b.job) ?? 0)) latestBlock.set(b.job, t);
  }
  for (const [job, t] of latestBlock) {
    const ok = latestSuccessMs(s.jobLogs, job);
    if (ok === null || ok < t) open.push(job);
  }
  if (open.length === 0) return result(code, 'OK', 'no ingest run was stopped by the change guard', { blocked: 0 });
  return result(
    code,
    'WARN',
    `${open.length} ingest job(s) were stopped: a run would change the event count by more than 20% (not applied; confirm, then re-run with INGEST_GUARD_OVERRIDE=1): ${open.sort().join(', ')}`,
    { blocked: open.length },
    open.sort(),
  );
}

// ---- all checks, summary, job ---------------------------------------------------------------------------

export function runAllChecks(s: DataQualitySnapshot): CheckResult[] {
  return [
    checkScheduleCoverage(s),
    checkDuplicateEvents(s),
    checkWeekendEvents(s),
    checkEventHours(s),
    checkJobFreshness(s),
    checkJobFailures(s),
    checkPolicyRatesFresh(s),
    checkPolicyRateJumps(s),
    ...checkCountDrops(s),
    checkTableValidity(s),
    checkIngestGuard(s),
  ];
}

export function summarizeChecks(checks: readonly CheckResult[]): Record<Severity, number> {
  const out: Record<Severity, number> = { OK: 0, WARN: 0, ERROR: 0 };
  for (const c of checks) out[c.severity] += 1;
  return out;
}

function parseTotals(details: Record<string, unknown> | null): DataQualityTotals | null {
  const t = details?.totals as Record<string, unknown> | undefined;
  if (!t || typeof t.events !== 'number' || typeof t.policy_rates !== 'number') return null;
  return { events: t.events, policy_rates: t.policy_rates };
}

/** Reads the DB through `reader` (read-only) into a snapshot. Throws on a read failure (the job records it). */
export async function collectSnapshot(reader: DataQualityReader, now: Date): Promise<DataQualitySnapshot> {
  const since = new Date(now.getTime() - LOG_LOOKBACK_DAYS * DAY_MS).toISOString();
  const [indicators, upcomingEvents, policyRates, jobLogs, events, previous, guardBlocks] = await Promise.all([
    reader.listIndicators(),
    reader.listScheduledEvents(
      now.toISOString(),
      new Date(now.getTime() + (MAX_HORIZON_DAYS + 1) * DAY_MS).toISOString(),
    ),
    reader.listPolicyRates(),
    reader.listJobLogs(new Date(now.getTime() - LOG_LOOKBACK_DAYS * DAY_MS).toISOString()),
    reader.countEvents(),
    reader.previousRunDetails().catch(() => null),
    reader.listGuardBlocks ? reader.listGuardBlocks(since).catch(() => []) : Promise.resolve([]),
  ]);
  return {
    now,
    indicators,
    upcomingEvents,
    policyRates,
    jobLogs,
    totals: { events, policy_rates: policyRates.length },
    guardBlocks,
    previousTotals: parseTotals(previous),
  };
}

/** Body of the job: records counters (fetched = checks, success = OK/WARN checks, errors = ERROR checks) and details. */
export async function runDataQualityCheck(
  reader: DataQualityReader,
  counters: JobCounters,
  now: () => Date = () => new Date(),
): Promise<CheckResult[]> {
  const at = now();
  const snapshot = await collectSnapshot(reader, at);
  const checks = runAllChecks(snapshot);
  const summary = summarizeChecks(checks);
  counters.fetched = checks.length;
  counters.success = summary.OK + summary.WARN;
  for (const c of checks) if (c.severity === 'ERROR') counters.error(`${c.code}: ${c.message}`);
  counters.details.checks = checks;
  counters.details.summary = summary;
  counters.details.totals = snapshot.totals;
  counters.details.checked_at = at.toISOString();
  return checks;
}

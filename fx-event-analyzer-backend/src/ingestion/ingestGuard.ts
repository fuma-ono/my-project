/**
 * Pre-ingest guard (design: release_data_operations_plan_2026-12-22 §1a): a single run that would change the existing
 * event count of a provider by more than 20% (rows added, or SCHEDULED rows that vanished from the table) is stopped
 * before anything is written, and logged. A deliberate large change (a table extended by a new year) is applied by
 * re-running with INGEST_GUARD_OVERRIDE=1.
 */
export const INGEST_GUARD_RATIO = 0.2;
/** Marker in ingestion_logs.error_message; the data-quality check INGEST_GUARD looks for it. */
export const INGEST_GUARD_MARKER = 'ingest_guard_blocked';

export interface GuardInput {
  /** Rows the provider already has. 0 = first load, always allowed. */
  existing: number;
  /** Rows this run would insert. */
  inserts: number;
  /** Future SCHEDULED rows this run would drop (rows missing from the table). */
  removals: number;
}

export interface GuardVerdict {
  blocked: boolean;
  /** The larger of inserts/existing and removals/existing (0 when existing = 0). */
  ratio: number;
  reason: string | null;
}

export function evaluateIngestGuard(input: GuardInput, ratioLimit = INGEST_GUARD_RATIO): GuardVerdict {
  if (input.existing <= 0) return { blocked: false, ratio: 0, reason: null };
  const increase = input.inserts / input.existing;
  const decrease = input.removals / input.existing;
  const ratio = Math.max(increase, decrease);
  if (ratio <= ratioLimit) return { blocked: false, ratio, reason: null };
  const what = decrease >= increase ? `${input.removals} removed` : `${input.inserts} added`;
  return {
    blocked: true,
    ratio,
    reason: `${INGEST_GUARD_MARKER}: ${what} of ${input.existing} existing (${Math.round(ratio * 100)}% > ${Math.round(ratioLimit * 100)}%)`,
  };
}

export function guardOverrideFromEnv(env: NodeJS.ProcessEnv = process.env): boolean {
  return env.INGEST_GUARD_OVERRIDE === '1';
}

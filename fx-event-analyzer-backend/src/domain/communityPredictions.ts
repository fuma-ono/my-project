/**
 * Community predictions (B4): pure rules only. No DB access, and no price / pips / chart / accuracy value anywhere.
 * A prediction is direction + exact event + pair + window; its status is always UNVERIFIED in phase 1
 * (design_v2_data.txt B.1, A.6). The server clock decides the deadline, never the client's.
 */

export const PREDICTION_DIRECTIONS = ['UP', 'DOWN'] as const;
export type PredictionDirection = (typeof PREDICTION_DIRECTIONS)[number];

/** Evaluation windows in minutes (what the DB CHECK allows). */
export const PREDICTION_WINDOW_MINUTES = [15, 30, 60] as const;
export type PredictionWindowMinutes = (typeof PREDICTION_WINDOW_MINUTES)[number];

export interface PredictionInput {
  direction: PredictionDirection;
  window_minutes: PredictionWindowMinutes;
}

/** The only fields of an event that decide whether it can be predicted. */
export interface PredictionEventFacts {
  release_datetime: string;
  release_datetime_precision: 'EXACT' | 'DATE_ONLY' | 'APPROXIMATE' | 'UNKNOWN';
  status: 'SCHEDULED' | 'RELEASED' | 'CANCELLED';
}

export type PredictionRejection =
  'PREDICTION_EVENT_NOT_EXACT' | 'PREDICTION_EVENT_NOT_AVAILABLE' | 'PREDICTION_DEADLINE_PASSED';

/** The last instant (exclusive) at which a prediction is still accepted: release minus X minutes. */
export function predictionDeadline(releaseDatetime: string, deadlineMinutes: number): Date {
  return new Date(Date.parse(releaseDatetime) - deadlineMinutes * 60_000);
}

/**
 * null = the event can be predicted now. Accepted only while now < release - X, so exactly at the deadline is
 * already rejected. Not EXACT -> the window has no start; CANCELLED / RELEASED -> not available;
 * past the deadline (which includes already released) -> PREDICTION_DEADLINE_PASSED.
 */
export function predictionRejection(
  event: PredictionEventFacts,
  now: Date,
  deadlineMinutes: number,
): PredictionRejection | null {
  if (event.release_datetime_precision !== 'EXACT') return 'PREDICTION_EVENT_NOT_EXACT';
  if (event.status === 'CANCELLED') return 'PREDICTION_EVENT_NOT_AVAILABLE';
  const deadline = predictionDeadline(event.release_datetime, deadlineMinutes).getTime();
  if (Number.isNaN(deadline)) return 'PREDICTION_EVENT_NOT_AVAILABLE';
  if (event.status === 'RELEASED' || now.getTime() >= deadline) return 'PREDICTION_DEADLINE_PASSED';
  return null;
}

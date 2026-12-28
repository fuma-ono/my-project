/**
 * Prediction results (答え合わせ) and the app-side outlook for the comparison: pure functions only.
 * Nothing here reads prices; callers pass stored event reactions (event_price_reactions: pips per window, data_status).
 * Rule: when the data is missing the result is "not gradable" (null) - never a guess.
 *
 * Grading: a prediction is for one event, one pair, one window (15 / 30 / 60 minutes). The stored reaction for that
 * window has signed pips (post-release price minus pre-release price, in pips, of the pair). UP is a HIT when pips > 0,
 * DOWN is a HIT when pips < 0, the opposite is a MISS, and pips = 0 is a DRAW (not counted in the hit rate).
 */
import type { PredictionDirection } from './communityPredictions.js';

export type GradeOutcome = 'HIT' | 'MISS' | 'DRAW';

export interface WindowReaction {
  pips: number | null;
  data_status: string;
}

/** null = cannot be graded (no reaction row, not AVAILABLE, or no pips). */
export function gradePrediction(direction: PredictionDirection, reaction: WindowReaction | null): GradeOutcome | null {
  if (reaction === null || reaction.data_status !== 'AVAILABLE' || reaction.pips === null) return null;
  if (!Number.isFinite(reaction.pips)) return null;
  if (reaction.pips === 0) return 'DRAW';
  const up = reaction.pips > 0;
  return (direction === 'UP') === up ? 'HIT' : 'MISS';
}

/** Minutes after the release at which a window ends (the earliest moment a result can exist). */
export function windowEnd(releaseDatetime: string, windowMinutes: number): Date {
  return new Date(Date.parse(releaseDatetime) + windowMinutes * 60_000);
}

export type PredictionResultStatus =
  /** The event has not happened, or its window is not over yet. */
  | 'PENDING'
  /** Window is over but there is no stored result: price data is not ready (or the feature is off). */
  | 'UNAVAILABLE'
  | GradeOutcome;

export const UNAVAILABLE_MESSAGE = '判定できません(価格データ準備中)';

/** What to show for one prediction. `outcome` = the stored prediction_gradings row, or null when there is none. */
export function predictionResultStatus(input: {
  outcome: GradeOutcome | null;
  releaseDatetime: string | null;
  windowMinutes: number;
  now: Date;
}): PredictionResultStatus {
  if (input.outcome !== null) return input.outcome;
  if (input.releaseDatetime === null) return 'UNAVAILABLE';
  return input.now.getTime() < windowEnd(input.releaseDatetime, input.windowMinutes).getTime()
    ? 'PENDING'
    : 'UNAVAILABLE';
}

// ---------------------------------------------------------------------------
// App-side outlook ("アプリの分析", rule-based; NOT AI)
// ---------------------------------------------------------------------------
export const APP_OUTLOOK_MIN_SAMPLES = 3;
/** Share of the samples that must point the same way for the app to state a direction. */
export const APP_OUTLOOK_MIN_SHARE = 0.6;

export type AppOutlookDirection = 'UP' | 'DOWN';

export interface AppOutlook {
  /** null = the past reactions do not point one way (MIXED) or there are too few samples. */
  direction: AppOutlookDirection | null;
  samples: number;
  up: number;
  down: number;
  flat: number;
  window_minutes: number;
  status: 'READY' | 'MIXED' | 'INSUFFICIENT';
}

/**
 * The app's view for the same pair and the same window: how the pair moved after the last releases of the same
 * indicator (stored reactions only). A direction is stated only with at least APP_OUTLOOK_MIN_SAMPLES usable releases
 * and at least APP_OUTLOOK_MIN_SHARE of them pointing the same way.
 */
export function buildAppOutlook(reactions: readonly WindowReaction[], windowMinutes: number): AppOutlook {
  const usable = reactions.filter((r) => r.data_status === 'AVAILABLE' && r.pips !== null && Number.isFinite(r.pips));
  const up = usable.filter((r) => r.pips! > 0).length;
  const down = usable.filter((r) => r.pips! < 0).length;
  const flat = usable.length - up - down;
  const base = { samples: usable.length, up, down, flat, window_minutes: windowMinutes };
  if (usable.length < APP_OUTLOOK_MIN_SAMPLES) return { ...base, direction: null, status: 'INSUFFICIENT' };
  if (up / usable.length >= APP_OUTLOOK_MIN_SHARE) return { ...base, direction: 'UP', status: 'READY' };
  if (down / usable.length >= APP_OUTLOOK_MIN_SHARE) return { ...base, direction: 'DOWN', status: 'READY' };
  return { ...base, direction: null, status: 'MIXED' };
}

export type ComparisonResult = 'MATCH' | 'DIFFER' | 'UNKNOWN';

export interface ComparisonPoint {
  key: 'fx_pair' | 'event' | 'direction';
  label: string;
  user: string;
  app: string | null;
  result: ComparisonResult;
}

export const DIRECTION_LABEL: Record<PredictionDirection, string> = { UP: '上昇', DOWN: '下落' };

/** Overall agreement: DIFFER if the direction differs, MATCH if it matches, otherwise UNKNOWN. */
export function overallAgreement(directionUser: PredictionDirection, app: AppOutlook): ComparisonResult {
  if (app.direction === null) return 'UNKNOWN';
  return app.direction === directionUser ? 'MATCH' : 'DIFFER';
}

/** One plain sentence on the app's grounds (counts only; no price values). */
export function appGroundsText(app: AppOutlook, indicatorName: string, pairSymbol: string): string {
  const w = app.window_minutes;
  if (app.status === 'INSUFFICIENT') {
    return `${indicatorName}の過去の発表で${pairSymbol}の値動きを比べられた回数が${app.samples}回と少ないため、方向は示していません。`;
  }
  const counts = `上昇${app.up}回・下落${app.down}回・変化なし${app.flat}回`;
  const lead = `${indicatorName}の直近${app.samples}回の発表では、発表の${w}分後に${pairSymbol}は${counts}でした。`;
  if (app.status === 'MIXED') return `${lead}どちらかに偏っていないため、方向は示していません。`;
  return `${lead}${DIRECTION_LABEL[app.direction!]}に偏っています。`;
}

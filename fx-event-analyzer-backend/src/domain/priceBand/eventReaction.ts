/**
 * Price movement around a release (価格帯分析 「発表前後の値動き」): from 5 hours before to 5 hours after the release.
 *
 * Deterministic, no LLM, computed from the same stored 15m bars the band estimator reads (no extra provider call).
 *  - pre price  = close of the last bar that closed at or before the release (bar open + 15m <= release), taken only
 *                 from the 5h before the release.
 *  - post high / low = max high / min low of the bars opened in [release, release + 5h) and not later than `asOfMs`.
 *  - range = post high - post low (price units); range_pips uses 0.01 for JPY pairs, else 0.0001.
 * Missing input is reported as reason codes (never 0-filled, never invented):
 *  NO_PRE_BARS, NO_POST_BARS, POST_WINDOW_INCOMPLETE (window still running at asOf), HAS_GAPS (bars missing inside the
 *  part of the window that has elapsed).
 */
import type { CanonicalBar } from '../technical/barSource.js';
import type { ReleaseEvent } from './estimateBands.js';

export const REACTION_HOUR_MS = 3_600_000;
export const REACTION_WINDOW_BEFORE_MS = 5 * REACTION_HOUR_MS;
export const REACTION_WINDOW_AFTER_MS = 5 * REACTION_HOUR_MS;
const BAR_MS = 15 * 60_000;
export const REACTION_MAX_EVENTS = 10;

export type ReactionMissingReason = 'NO_PRE_BARS' | 'NO_POST_BARS' | 'POST_WINDOW_INCOMPLETE' | 'HAS_GAPS';

export interface EventReaction {
  eventId: string;
  releaseAt: number;
  windowFrom: number;
  windowTo: number;
  prePrice: number | null;
  postHigh: number | null;
  postLow: number | null;
  range: number | null;
  rangePips: number | null;
  /** Post high / low relative to the pre price, in pips (null when either is missing). */
  postHighPips: number | null;
  postLowPips: number | null;
  postBarCount: number;
  missing: ReactionMissingReason[];
}

export function pipSizeFor(symbol: string): number {
  return symbol.replace('/', '').toUpperCase().includes('JPY') ? 0.01 : 0.0001;
}

const round = (x: number, d: number): number => Math.round(x * 10 ** d) / 10 ** d;

/** Newest releases first, at most `maxEvents`. Events later than `asOfMs` are ignored. */
export function eventReactions(
  bars: readonly CanonicalBar[],
  events: readonly ReleaseEvent[],
  symbol: string,
  asOfMs: number,
  maxEvents: number = REACTION_MAX_EVENTS,
): EventReaction[] {
  const pip = pipSizeFor(symbol);
  const recent = events
    .filter((e) => e.t <= asOfMs)
    .slice()
    .sort((a, b) => b.t - a.t || a.id.localeCompare(b.id))
    .slice(0, maxEvents);

  return recent.map((e): EventReaction => {
    const from = e.t - REACTION_WINDOW_BEFORE_MS;
    const to = e.t + REACTION_WINDOW_AFTER_MS;
    const missing: ReactionMissingReason[] = [];

    let pre: CanonicalBar | null = null;
    for (const b of bars) {
      if (b.t >= from && b.t + BAR_MS <= e.t) pre = b;
    }
    if (!pre) missing.push('NO_PRE_BARS');

    const post = bars.filter((b) => b.t >= e.t && b.t < to && b.t < asOfMs);
    if (post.length === 0) missing.push('NO_POST_BARS');
    if (asOfMs < to) missing.push('POST_WINDOW_INCOMPLETE');
    // Bars that should exist in the elapsed part of the window (weekend closures inside it show up as gaps too).
    const expected = Math.floor((Math.min(asOfMs, to) - e.t) / BAR_MS);
    if (post.length > 0 && post.length < expected) missing.push('HAS_GAPS');

    const postHigh = post.length > 0 ? Math.max(...post.map((b) => b.h)) : null;
    const postLow = post.length > 0 ? Math.min(...post.map((b) => b.l)) : null;
    const prePrice = pre ? pre.c : null;
    const range = postHigh != null && postLow != null ? postHigh - postLow : null;
    return {
      eventId: e.id,
      releaseAt: e.t,
      windowFrom: from,
      windowTo: to,
      prePrice,
      postHigh,
      postLow,
      range: range != null ? round(range, 6) : null,
      rangePips: range != null ? round(range / pip, 1) : null,
      postHighPips: prePrice != null && postHigh != null ? round((postHigh - prePrice) / pip, 1) : null,
      postLowPips: prePrice != null && postLow != null ? round((postLow - prePrice) / pip, 1) : null,
      postBarCount: post.length,
      missing,
    };
  });
}

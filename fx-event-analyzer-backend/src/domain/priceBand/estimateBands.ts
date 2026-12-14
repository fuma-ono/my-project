/**
 * Deterministic, explainable price-band estimation around economic releases (no LLM, no randomness, no volume).
 *
 * Inputs: stored 15-minute bars (ascending, gaps allowed and never filled) and past release instants.
 *
 * Method `swing_cluster_event_weighted_v1`:
 *  1. Swing points: Williams fractals on the 15m bars (fractalSpan 2 = 5-bar fractal), reusing the engine's
 *     findSwings (same definition as GET /fx-pairs/{id}/technical key zones).
 *  2. Event windows: for every release at time T the window is [T - 2h, T + 2h). A swing whose bar opens inside
 *     any window is an "event swing".
 *  3. Tolerance = toleranceAtrMult * ATR(atrPeriod) at the last bar. Swing prices are clustered greedily in
 *     ascending order (a swing joins the current cluster while |price - cluster mean| <= tolerance).
 *  4. Band = [min, max] of the cluster's swing prices. touches = swings in the cluster, eventTouches = event
 *     swings among them, barTouches = number of separate episodes in which consecutive bars' [low, high] ranges
 *     overlap the band (volume-less touch count; consecutive overlapping bars count once).
 *  5. score = touches + eventWeight * eventTouches. Clusters with touches < minSwings are dropped. Bands are
 *     ordered by score desc, most recent last swing first, center asc, and capped at maxBands.
 *  6. kind: support if the band is entirely at/below the last close, resistance if entirely above, else at_price.
 *
 * Everything needed to explain a band is returned with it (the counts above plus first/last swing times).
 * Missing inputs are reported as reason codes instead of being papered over (never 0-filled, never invented).
 * Parameters are starting values, NOT validated on real data (owner review pending).
 */
import { atr } from '../technical/indicators.js';
import { findSwings } from '../technical/keyZones.js';
import type { CanonicalBar } from '../technical/barSource.js';
import type { Bar } from '../technical/types.js';

export const METHOD_ID = 'swing_cluster_event_weighted_v1';
export const HOUR_MS = 3_600_000;

export type Importance = 'HIGH' | 'MEDIUM' | 'LOW';

export interface ReleaseEvent {
  id: string;
  /** Release instant, epoch ms UTC. */
  t: number;
  importance: Importance;
  name: string | null;
  currency: string | null;
}

export interface EstimateOptions {
  fractalSpan: number;
  atrPeriod: number;
  toleranceAtrMult: number;
  minSwings: number;
  eventWeight: number;
  maxBands: number;
  minBars: number;
  windowBeforeMs: number;
  windowAfterMs: number;
}

export const DEFAULT_ESTIMATE_OPTIONS: EstimateOptions = {
  fractalSpan: 2,
  atrPeriod: 14,
  toleranceAtrMult: 0.5,
  minSwings: 2,
  eventWeight: 2,
  maxBands: 8,
  minBars: 60,
  windowBeforeMs: 2 * HOUR_MS,
  windowAfterMs: 2 * HOUR_MS,
};

export type MissingReason =
  | 'NO_BARS'
  | 'TOO_FEW_BARS'
  | 'ATR_UNAVAILABLE'
  | 'NO_EVENTS_IN_RANGE'
  | 'NO_BARS_IN_EVENT_WINDOWS'
  | 'NO_SWING_CLUSTERS';

export interface EventWindow {
  eventId: string;
  from: number;
  to: number;
  barCount: number;
}

export interface EstimatedBand {
  kind: 'support' | 'resistance' | 'at_price';
  lower: number;
  upper: number;
  center: number;
  touches: number;
  highTouches: number;
  lowTouches: number;
  eventTouches: number;
  barTouches: number;
  score: number;
  firstT: number;
  lastT: number;
}

export interface EstimateResult {
  bands: EstimatedBand[];
  windows: EventWindow[];
  missing: MissingReason[];
  /** Tolerance used for clustering (price units); null when it could not be computed. */
  tolerance: number | null;
  swingCount: number;
  eventSwingCount: number;
}

const round6 = (x: number): number => Math.round(x * 1e6) / 1e6;

export function eventWindows(
  bars: readonly CanonicalBar[],
  events: readonly ReleaseEvent[],
  options: Pick<EstimateOptions, 'windowBeforeMs' | 'windowAfterMs'> = DEFAULT_ESTIMATE_OPTIONS,
): EventWindow[] {
  return events.map((e) => {
    const from = e.t - options.windowBeforeMs;
    const to = e.t + options.windowAfterMs;
    return { eventId: e.id, from, to, barCount: bars.filter((b) => b.t >= from && b.t < to).length };
  });
}

interface Cluster {
  swings: { index: number; price: number; kind: 'high' | 'low'; inEvent: boolean }[];
}

export function estimateBands(
  bars: readonly CanonicalBar[],
  events: readonly ReleaseEvent[],
  overrides: Partial<EstimateOptions> = {},
): EstimateResult {
  const opt: EstimateOptions = { ...DEFAULT_ESTIMATE_OPTIONS, ...overrides };
  const missing: MissingReason[] = [];
  const windows = eventWindows(bars, events, opt);
  const empty = (tolerance: number | null = null, swingCount = 0, eventSwingCount = 0): EstimateResult => ({
    bands: [],
    windows,
    missing,
    tolerance,
    swingCount,
    eventSwingCount,
  });

  if (events.length === 0) missing.push('NO_EVENTS_IN_RANGE');
  else if (windows.every((w) => w.barCount === 0)) missing.push('NO_BARS_IN_EVENT_WINDOWS');

  if (bars.length === 0) {
    missing.unshift('NO_BARS');
    return empty();
  }
  if (bars.length < opt.minBars) {
    missing.unshift('TOO_FEW_BARS');
    return empty();
  }

  const engineBars: Bar[] = bars.map((b) => ({ t: b.t, o: b.o, h: b.h, l: b.l, c: b.c }));
  const lastAtr = atr(engineBars, opt.atrPeriod)[bars.length - 1];
  if (lastAtr == null || !(lastAtr > 0)) {
    missing.push('ATR_UNAVAILABLE');
    return empty();
  }
  const tolerance = opt.toleranceAtrMult * lastAtr;

  const inEvent = (t: number): boolean => windows.some((w) => t >= w.from && t < w.to);
  const swings = findSwings(engineBars, opt.fractalSpan)
    .map((s) => ({ ...s, inEvent: inEvent(bars[s.index]!.t) }))
    .sort((a, b) => a.price - b.price || a.index - b.index);
  const eventSwingCount = swings.filter((s) => s.inEvent).length;

  const clusters: Cluster[] = [];
  let sum = 0;
  for (const s of swings) {
    const cur = clusters[clusters.length - 1];
    if (cur && Math.abs(s.price - sum / cur.swings.length) <= tolerance) {
      cur.swings.push(s);
      sum += s.price;
    } else {
      clusters.push({ swings: [s] });
      sum = s.price;
    }
  }

  const lastClose = bars[bars.length - 1]!.c;
  const bands: EstimatedBand[] = [];
  for (const c of clusters) {
    if (c.swings.length < opt.minSwings) continue;
    const prices = c.swings.map((s) => s.price);
    const indices = c.swings.map((s) => s.index);
    const lower = Math.min(...prices);
    const upper = Math.max(...prices);
    const eventTouches = c.swings.filter((s) => s.inEvent).length;
    bands.push({
      kind: upper <= lastClose ? 'support' : lower >= lastClose ? 'resistance' : 'at_price',
      lower: round6(lower),
      upper: round6(upper),
      center: round6(prices.reduce((x, y) => x + y, 0) / prices.length),
      touches: c.swings.length,
      highTouches: c.swings.filter((s) => s.kind === 'high').length,
      lowTouches: c.swings.filter((s) => s.kind === 'low').length,
      eventTouches,
      barTouches: countTouchEpisodes(bars, lower, upper),
      score: c.swings.length + opt.eventWeight * eventTouches,
      firstT: bars[Math.min(...indices)]!.t,
      lastT: bars[Math.max(...indices)]!.t,
    });
  }
  bands.sort((a, b) => b.score - a.score || b.lastT - a.lastT || a.center - b.center);
  if (bands.length === 0) missing.push('NO_SWING_CLUSTERS');
  return {
    bands: bands.slice(0, opt.maxBands),
    windows,
    missing,
    tolerance: round6(tolerance),
    swingCount: swings.length,
    eventSwingCount,
  };
}

/** Separate episodes in which consecutive bars' [low, high] overlaps [lower, upper] (volume-less touch count). */
export function countTouchEpisodes(bars: readonly CanonicalBar[], lower: number, upper: number): number {
  let episodes = 0;
  let touching = false;
  for (const b of bars) {
    const hit = b.h >= lower && b.l <= upper;
    if (hit && !touching) episodes++;
    touching = hit;
  }
  return episodes;
}

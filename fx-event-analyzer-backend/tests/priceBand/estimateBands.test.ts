import { describe, expect, it } from 'vitest';
import type { CanonicalBar } from '../../src/domain/technical/barSource.js';
import {
  countTouchEpisodes,
  estimateBands,
  HOUR_MS,
  type ReleaseEvent,
} from '../../src/domain/priceBand/estimateBands.js';

const STEP = 900_000;
const T0 = Date.parse('2026-11-02T00:00:00Z');

/** Deterministic zig-zag: highs repeatedly reach ~151.0, lows ~149.0 (period 16 bars), slight drift-free. */
function zigzag(n: number): CanonicalBar[] {
  const bars: CanonicalBar[] = [];
  for (let i = 0; i < n; i++) {
    const phase = i % 16;
    const mid = 150 + (phase < 8 ? phase / 8 : (16 - phase) / 8) * 1.8 - 0.9; // 149.1 .. 150.9
    bars.push({ t: T0 + i * STEP, o: mid, c: mid, h: mid + 0.1, l: mid - 0.1 });
  }
  return bars;
}

const event = (id: string, t: number): ReleaseEvent => ({ id, t, importance: 'HIGH', name: 'NFP', currency: 'USD' });

describe('estimateBands', () => {
  it('reports NO_BARS / TOO_FEW_BARS instead of inventing bands', () => {
    expect(estimateBands([], []).missing).toEqual(['NO_BARS', 'NO_EVENTS_IN_RANGE']);
    const few = estimateBands(zigzag(20), []);
    expect(few.bands).toEqual([]);
    expect(few.missing[0]).toBe('TOO_FEW_BARS');
  });

  it('finds repeated swing highs and lows as one resistance and one support band', () => {
    const bars = zigzag(200);
    const r = estimateBands(bars, []);
    expect(r.missing).toEqual(['NO_EVENTS_IN_RANGE']);
    const kinds = r.bands.map((b) => b.kind).sort();
    expect(kinds).toContain('resistance');
    expect(kinds).toContain('support');
    const top = r.bands.find((b) => b.kind === 'resistance')!;
    expect(top.lower).toBeGreaterThan(150.9);
    expect(top.touches).toBeGreaterThanOrEqual(10);
    expect(top.highTouches).toBe(top.touches);
    expect(top.eventTouches).toBe(0);
    expect(top.barTouches).toBeGreaterThanOrEqual(10);
    expect(top.score).toBe(top.touches);
    expect(r.bands.every((b) => b.lower <= b.upper)).toBe(true);
  });

  it('is deterministic', () => {
    const bars = zigzag(200);
    const ev = [event('e1', T0 + 50 * STEP)];
    expect(estimateBands(bars, ev)).toEqual(estimateBands(bars, ev));
  });

  it('counts swings inside the +-2h window as event touches and weights the score', () => {
    const bars = zigzag(200);
    const release = T0 + 100 * STEP;
    const r = estimateBands(bars, [event('e1', release)]);
    const w = r.windows[0]!;
    expect(w.from).toBe(release - 2 * HOUR_MS);
    expect(w.to).toBe(release + 2 * HOUR_MS);
    expect(w.barCount).toBe(16); // 4h of 15m bars
    expect(r.eventSwingCount).toBeGreaterThan(0);
    const withEvent = r.bands.filter((b) => b.eventTouches > 0);
    expect(withEvent.length).toBeGreaterThan(0);
    for (const b of r.bands) expect(b.score).toBe(b.touches + 2 * b.eventTouches);
    expect(r.missing).toEqual([]);
  });

  it('window bounds are half-open [T-2h, T+2h)', () => {
    const bars = zigzag(200);
    const release = T0 + 100 * STEP;
    const w = estimateBands(bars, [event('e1', release)]).windows[0]!;
    const inWindow = bars.filter((b) => b.t >= release - 2 * HOUR_MS && b.t < release + 2 * HOUR_MS);
    expect(w.barCount).toBe(inWindow.length);
  });

  it('flags NO_BARS_IN_EVENT_WINDOWS when events exist but have no bars', () => {
    const r = estimateBands(zigzag(100), [event('far', T0 + 400 * 86_400_000)]);
    expect(r.missing).toContain('NO_BARS_IN_EVENT_WINDOWS');
    expect(r.eventSwingCount).toBe(0);
  });

  it('flags ATR_UNAVAILABLE for flat bars and NO_SWING_CLUSTERS when no swing repeats', () => {
    const flat: CanonicalBar[] = Array.from({ length: 80 }, (_, i) => ({ t: T0 + i * STEP, o: 1, h: 1, l: 1, c: 1 }));
    expect(estimateBands(flat, []).missing).toContain('ATR_UNAVAILABLE');
    const ramp: CanonicalBar[] = Array.from({ length: 80 }, (_, i) => ({
      t: T0 + i * STEP,
      o: 100 + i,
      h: 100.5 + i,
      l: 99.5 + i,
      c: 100 + i,
    }));
    const r = estimateBands(ramp, []);
    expect(r.bands).toEqual([]);
    expect(r.missing).toContain('NO_SWING_CLUSTERS');
  });

  it('caps the number of bands and orders by score', () => {
    const r = estimateBands(zigzag(400), [], { maxBands: 1 });
    expect(r.bands).toHaveLength(1);
    const all = estimateBands(zigzag(400), []);
    expect(all.bands[0]!.score).toBeGreaterThanOrEqual(all.bands[all.bands.length - 1]!.score);
  });
});

describe('countTouchEpisodes', () => {
  it('counts consecutive overlapping bars once', () => {
    const mk = (h: number, l: number, i: number): CanonicalBar => ({ t: i, o: l, c: h, h, l });
    const bars = [mk(10, 9, 0), mk(10.2, 9.9, 1), mk(8, 7, 2), mk(10.1, 9.5, 3)];
    expect(countTouchEpisodes(bars, 10, 10.1)).toBe(2);
  });
});

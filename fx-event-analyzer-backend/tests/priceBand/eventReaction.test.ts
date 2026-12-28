import { describe, expect, it } from 'vitest';
import type { CanonicalBar } from '../../src/domain/technical/barSource.js';
import { eventReactions, pipSizeFor } from '../../src/domain/priceBand/eventReaction.js';
import { HOUR_MS, type ReleaseEvent } from '../../src/domain/priceBand/estimateBands.js';

const STEP = 900_000;
const REL = Date.parse('2026-11-04T13:30:00Z');
const ev = (id: string, t: number): ReleaseEvent => ({ id, t, importance: 'HIGH', name: 'NFP', currency: 'USD' });

/** Flat 150.00 bars from REL-6h to REL+6h; one spike bar after the release and one dip. */
function bars(skip: (t: number) => boolean = () => false): CanonicalBar[] {
  const out: CanonicalBar[] = [];
  for (let t = REL - 6 * HOUR_MS; t < REL + 6 * HOUR_MS; t += STEP) {
    if (skip(t)) continue;
    out.push({ t, o: 150, h: 150.05, l: 149.95, c: 150 });
  }
  const spike = out.find((b) => b.t === REL + STEP);
  if (spike) spike.h = 150.45;
  const dip = out.find((b) => b.t === REL + 3 * HOUR_MS);
  if (dip) dip.l = 149.7;
  return out;
}

describe('eventReactions', () => {
  it('computes pre price, post high/low and range (pips) over -5h..+5h', () => {
    const [r] = eventReactions(bars(), [ev('e1', REL)], 'USDJPY', REL + 12 * HOUR_MS);
    expect(r!.prePrice).toBe(150);
    expect(r!.postHigh).toBe(150.45);
    expect(r!.postLow).toBe(149.7);
    expect(r!.range).toBe(0.75);
    expect(r!.rangePips).toBe(75);
    expect(r!.postHighPips).toBe(45);
    expect(r!.postLowPips).toBe(-30);
    expect(r!.postBarCount).toBe(20);
    expect(r!.missing).toEqual([]);
    expect(r!.windowTo - r!.windowFrom).toBe(10 * HOUR_MS);
  });

  it('ignores bars outside the window (a spike at +6h is not counted)', () => {
    const b = bars();
    b.push({ t: REL + 5 * HOUR_MS + STEP, o: 150, h: 160, l: 140, c: 150 });
    const [r] = eventReactions(b, [ev('e1', REL)], 'USDJPY', REL + 12 * HOUR_MS);
    expect(r!.postHigh).toBe(150.45);
  });

  it('uses 0.0001 pip size for non-JPY pairs', () => {
    expect(pipSizeFor('EURUSD')).toBe(0.0001);
    expect(pipSizeFor('EUR/JPY')).toBe(0.01);
  });

  it('reports NO_PRE_BARS / NO_POST_BARS instead of inventing values', () => {
    const noPre = bars((t) => t < REL);
    const [a] = eventReactions(noPre, [ev('e1', REL)], 'USDJPY', REL + 12 * HOUR_MS);
    expect(a!.prePrice).toBeNull();
    expect(a!.postHighPips).toBeNull();
    expect(a!.missing).toEqual(['NO_PRE_BARS']);
    expect(a!.rangePips).not.toBeNull();

    const noPost = bars((t) => t >= REL);
    const [b] = eventReactions(noPost, [ev('e1', REL)], 'USDJPY', REL + 12 * HOUR_MS);
    expect(b!.range).toBeNull();
    expect(b!.rangePips).toBeNull();
    expect(b!.missing).toEqual(['NO_POST_BARS']);
  });

  it('marks a still-running window and gaps', () => {
    const [r] = eventReactions(bars(), [ev('e1', REL)], 'USDJPY', REL + 2 * HOUR_MS);
    expect(r!.missing).toEqual(['POST_WINDOW_INCOMPLETE']);
    expect(r!.postBarCount).toBe(8);
    const gappy = bars((t) => t === REL + 2 * HOUR_MS);
    const [g] = eventReactions(gappy, [ev('e1', REL)], 'USDJPY', REL + 12 * HOUR_MS);
    expect(g!.missing).toEqual(['HAS_GAPS']);
  });

  it('orders newest first, caps the count and skips future releases', () => {
    const events = [ev('a', REL), ev('b', REL + HOUR_MS), ev('c', REL + 30 * HOUR_MS)];
    const r = eventReactions(bars(), events, 'USDJPY', REL + 2 * HOUR_MS, 1);
    expect(r.map((x) => x.eventId)).toEqual(['b']);
  });
});

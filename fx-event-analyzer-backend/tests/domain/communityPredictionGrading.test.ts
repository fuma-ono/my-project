import { describe, expect, it } from 'vitest';
import {
  APP_OUTLOOK_MIN_SAMPLES,
  appGroundsText,
  buildAppOutlook,
  gradePrediction,
  overallAgreement,
  predictionResultStatus,
} from '../../src/domain/communityPredictionGrading.js';

const avail = (pips: number | null) => ({ pips, data_status: 'AVAILABLE' });

describe('gradePrediction', () => {
  it('UP is a hit on positive pips and a miss on negative', () => {
    expect(gradePrediction('UP', avail(3.2))).toBe('HIT');
    expect(gradePrediction('UP', avail(-0.1))).toBe('MISS');
  });
  it('DOWN is a hit on negative pips and a miss on positive', () => {
    expect(gradePrediction('DOWN', avail(-8))).toBe('HIT');
    expect(gradePrediction('DOWN', avail(8))).toBe('MISS');
  });
  it('zero pips is a draw for either direction', () => {
    expect(gradePrediction('UP', avail(0))).toBe('DRAW');
    expect(gradePrediction('DOWN', avail(0))).toBe('DRAW');
  });
  it('never guesses: missing row, non-AVAILABLE or null pips is not gradable', () => {
    expect(gradePrediction('UP', null)).toBeNull();
    expect(gradePrediction('UP', { pips: 5, data_status: 'PENDING' })).toBeNull();
    expect(gradePrediction('UP', { pips: 5, data_status: 'UNAVAILABLE' })).toBeNull();
    expect(gradePrediction('UP', avail(null))).toBeNull();
    expect(gradePrediction('UP', avail(Number.NaN))).toBeNull();
  });
});

describe('predictionResultStatus', () => {
  const release = '2026-12-05T13:30:00Z';
  it('a stored outcome wins', () => {
    expect(
      predictionResultStatus({
        outcome: 'HIT',
        releaseDatetime: release,
        windowMinutes: 15,
        now: new Date('2026-12-01T00:00:00Z'),
      }),
    ).toBe('HIT');
  });
  it('PENDING until the window ends, UNAVAILABLE (price data not ready) afterwards', () => {
    const at = (iso: string) =>
      predictionResultStatus({ outcome: null, releaseDatetime: release, windowMinutes: 15, now: new Date(iso) });
    expect(at('2026-12-05T13:44:59Z')).toBe('PENDING');
    expect(at('2026-12-05T13:45:00Z')).toBe('UNAVAILABLE');
    expect(
      predictionResultStatus({ outcome: null, releaseDatetime: null, windowMinutes: 15, now: new Date(release) }),
    ).toBe('UNAVAILABLE');
  });
});

describe('buildAppOutlook', () => {
  it('needs the minimum number of usable releases', () => {
    const r = buildAppOutlook([avail(5), avail(4)], 15);
    expect(r).toMatchObject({ status: 'INSUFFICIENT', direction: null, samples: 2 });
    expect(APP_OUTLOOK_MIN_SAMPLES).toBe(3);
  });
  it('states UP / DOWN only when at least 60% point the same way', () => {
    expect(buildAppOutlook([avail(5), avail(3), avail(-1), avail(2), avail(1)], 15)).toMatchObject({
      status: 'READY',
      direction: 'UP',
      up: 4,
      down: 1,
    });
    expect(buildAppOutlook([avail(-5), avail(-3), avail(-1)], 30)).toMatchObject({
      direction: 'DOWN',
      window_minutes: 30,
    });
    expect(buildAppOutlook([avail(5), avail(-3), avail(-1), avail(2)], 15)).toMatchObject({
      status: 'MIXED',
      direction: null,
    });
  });
  it('ignores rows that are not AVAILABLE or have no pips', () => {
    const r = buildAppOutlook([avail(5), { pips: 9, data_status: 'PENDING' }, avail(null), avail(2), avail(1)], 15);
    expect(r.samples).toBe(3);
    expect(r.direction).toBe('UP');
  });
});

describe('comparison helpers', () => {
  const up = buildAppOutlook([avail(5), avail(3), avail(1)], 15);
  const mixed = buildAppOutlook([avail(5), avail(-3), avail(-1), avail(1)], 15);
  it('agreement', () => {
    expect(overallAgreement('UP', up)).toBe('MATCH');
    expect(overallAgreement('DOWN', up)).toBe('DIFFER');
    expect(overallAgreement('UP', mixed)).toBe('UNKNOWN');
  });
  it('grounds text states counts, never prices, and never says AI', () => {
    const text = appGroundsText(up, '米雇用統計', 'USDJPY');
    expect(text).toContain('直近3回');
    expect(text).toContain('上昇3回');
    expect(text).not.toMatch(/AI|買い|売り|推奨/);
    expect(appGroundsText(mixed, '米雇用統計', 'USDJPY')).toContain('方向は示していません');
  });
});

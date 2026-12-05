import { describe, expect, it } from 'vitest';
import {
  DEFAULT_PREDICTION_DEADLINE_MINUTES,
  parseCommunityPredictionsEnabled,
  parsePredictionDeadlineMinutes,
} from '../../src/config/communityPredictions.js';
import { loadEnv } from '../../src/config/env.js';
import {
  predictionDeadline,
  predictionRejection,
  type PredictionEventFacts,
} from '../../src/domain/communityPredictions.js';

const RELEASE = '2026-12-05T13:30:00+00:00';
const event = (overrides: Partial<PredictionEventFacts> = {}): PredictionEventFacts => ({
  release_datetime: RELEASE,
  release_datetime_precision: 'EXACT',
  status: 'SCHEDULED',
  ...overrides,
});
const at = (iso: string) => new Date(iso);

describe('predictionRejection (deadline = release - X minutes, server clock)', () => {
  it('computes the deadline as release minus X', () => {
    expect(predictionDeadline(RELEASE, 15).toISOString()).toBe('2026-12-05T13:15:00.000Z');
    expect(predictionDeadline(RELEASE, 30).toISOString()).toBe('2026-12-05T13:00:00.000Z');
  });

  it('accepts well before the deadline and one millisecond before it', () => {
    expect(predictionRejection(event(), at('2026-12-05T09:00:00Z'), 15)).toBeNull();
    expect(predictionRejection(event(), at('2026-12-05T13:14:59.999Z'), 15)).toBeNull();
  });

  it('rejects exactly at the deadline (X minutes before the release) and after it', () => {
    expect(predictionRejection(event(), at('2026-12-05T13:15:00.000Z'), 15)).toBe('PREDICTION_DEADLINE_PASSED');
    expect(predictionRejection(event(), at('2026-12-05T13:15:00.001Z'), 15)).toBe('PREDICTION_DEADLINE_PASSED');
    expect(predictionRejection(event(), at('2026-12-05T13:29:59Z'), 15)).toBe('PREDICTION_DEADLINE_PASSED');
  });

  it('rejects an event that is already released (by time and by status)', () => {
    expect(predictionRejection(event(), at('2026-12-05T13:30:00Z'), 15)).toBe('PREDICTION_DEADLINE_PASSED');
    expect(predictionRejection(event(), at('2026-12-06T00:00:00Z'), 15)).toBe('PREDICTION_DEADLINE_PASSED');
    expect(predictionRejection(event({ status: 'RELEASED' }), at('2026-12-01T00:00:00Z'), 15)).toBe(
      'PREDICTION_DEADLINE_PASSED',
    );
  });

  it.each(['DATE_ONLY', 'APPROXIMATE', 'UNKNOWN'] as const)('rejects a non-EXACT event (%s)', (precision) => {
    expect(predictionRejection(event({ release_datetime_precision: precision }), at('2026-12-01T00:00:00Z'), 15)).toBe(
      'PREDICTION_EVENT_NOT_EXACT',
    );
  });

  it('rejects a cancelled event and an unreadable release time', () => {
    expect(predictionRejection(event({ status: 'CANCELLED' }), at('2026-12-01T00:00:00Z'), 15)).toBe(
      'PREDICTION_EVENT_NOT_AVAILABLE',
    );
    expect(predictionRejection(event({ release_datetime: 'not a date' }), at('2026-12-01T00:00:00Z'), 15)).toBe(
      'PREDICTION_EVENT_NOT_AVAILABLE',
    );
  });

  it('uses the configured X', () => {
    expect(predictionRejection(event(), at('2026-12-05T13:10:00Z'), 15)).toBeNull();
    expect(predictionRejection(event(), at('2026-12-05T13:10:00Z'), 30)).toBe('PREDICTION_DEADLINE_PASSED');
  });
});

describe('prediction settings', () => {
  it('is disabled unless COMMUNITY_PREDICTIONS_ENABLED is exactly "true"', () => {
    expect(parseCommunityPredictionsEnabled(undefined)).toBe(false);
    expect(parseCommunityPredictionsEnabled('')).toBe(false);
    expect(parseCommunityPredictionsEnabled('TRUE')).toBe(false);
    expect(parseCommunityPredictionsEnabled('false')).toBe(false);
    expect(parseCommunityPredictionsEnabled('true')).toBe(true);
  });

  it('parses the deadline minutes and falls back to 15 for anything else', () => {
    expect(parsePredictionDeadlineMinutes('30')).toBe(30);
    for (const bad of [undefined, '', '0', '-5', '1.5', 'abc', '99999']) {
      expect(parsePredictionDeadlineMinutes(bad)).toBe(DEFAULT_PREDICTION_DEADLINE_MINUTES);
    }
  });

  it('loadEnv defaults to disabled with a 15 minute deadline and reads overrides', () => {
    const base = { SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'k' };
    expect(loadEnv(base)).toMatchObject({
      COMMUNITY_PREDICTIONS_ENABLED: false,
      COMMUNITY_PREDICTION_DEADLINE_MINUTES: 15,
    });
    expect(
      loadEnv({ ...base, COMMUNITY_PREDICTIONS_ENABLED: 'true', COMMUNITY_PREDICTION_DEADLINE_MINUTES: '20' }),
    ).toMatchObject({ COMMUNITY_PREDICTIONS_ENABLED: true, COMMUNITY_PREDICTION_DEADLINE_MINUTES: 20 });
  });
});

import { describe, expect, it } from 'vitest';
import { PREDICTION_DEADLINE_MINUTES, PREDICTION_WINDOW_MINUTES } from '../../src/config/communityPrediction.js';
import { eventDateOnly, isPredictable, predictionDeadline } from '../../src/domain/communityFilters.js';

const RELEASE = '2030-01-10T13:30:00Z';
const exact = { release_datetime: RELEASE, release_datetime_precision: 'EXACT', status: 'SCHEDULED' };
const at = (iso: string) => new Date(iso);

describe('community prediction settings', () => {
  it('uses the K3 defaults: 15-minute deadline, windows 15/30/60', () => {
    expect(PREDICTION_DEADLINE_MINUTES).toBe(15);
    expect(PREDICTION_WINDOW_MINUTES).toEqual([15, 30, 60]);
  });
});

describe('isPredictable (deadline = release - 15 min)', () => {
  it('the deadline instant is release - 15 minutes', () => {
    expect(predictionDeadline(RELEASE).toISOString()).toBe('2030-01-10T13:15:00.000Z');
  });

  it('is true well before the deadline and 1 second before it', () => {
    expect(isPredictable(exact, at('2030-01-09T00:00:00Z'))).toBe(true);
    expect(isPredictable(exact, at('2030-01-10T13:14:59Z'))).toBe(true);
  });

  it('is false exactly at the deadline, after it, and after the release', () => {
    expect(isPredictable(exact, at('2030-01-10T13:15:00Z'))).toBe(false);
    expect(isPredictable(exact, at('2030-01-10T13:15:01Z'))).toBe(false);
    expect(isPredictable(exact, at('2030-01-10T13:31:00Z'))).toBe(false);
  });

  it.each(['APPROXIMATE', 'DATE_ONLY', 'UNKNOWN'])('is false when the precision is %s', (precision) => {
    expect(isPredictable({ ...exact, release_datetime_precision: precision }, at('2030-01-01T00:00:00Z'))).toBe(false);
  });

  it.each(['RELEASED', 'CANCELLED'])('is false when the status is %s', (status) => {
    expect(isPredictable({ ...exact, status }, at('2030-01-01T00:00:00Z'))).toBe(false);
  });

  it('follows a different deadline value (config)', () => {
    expect(isPredictable(exact, at('2030-01-10T13:20:00Z'), 5)).toBe(true);
    expect(isPredictable(exact, at('2030-01-10T13:20:00Z'), 15)).toBe(false);
  });
});

describe('eventDateOnly (date only, no time)', () => {
  it('EXACT is converted to the display time zone', () => {
    expect(eventDateOnly('2030-01-10T20:00:00Z', 'EXACT', 'Asia/Tokyo')).toBe('2030-01-11');
    expect(eventDateOnly('2030-01-10T20:00:00Z', 'EXACT', 'America/New_York')).toBe('2030-01-10');
  });

  it.each(['DATE_ONLY', 'UNKNOWN', 'APPROXIMATE'])(
    '%s keeps the stored UTC calendar day in every zone',
    (precision) => {
      expect(eventDateOnly('2030-01-10T00:00:00Z', precision, 'Asia/Tokyo')).toBe('2030-01-10');
      expect(eventDateOnly('2030-01-10T00:00:00Z', precision, 'America/New_York')).toBe('2030-01-10');
    },
  );

  it('returns YYYY-MM-DD only', () => {
    expect(eventDateOnly(RELEASE, 'EXACT', 'UTC')).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });
});

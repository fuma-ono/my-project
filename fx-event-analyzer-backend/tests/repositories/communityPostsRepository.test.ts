import { describe, expect, it } from 'vitest';
import { ApiError } from '../../src/errors/ApiError.js';
import { normalizePostRow, throwMappedCommunityError } from '../../src/repositories/communityPostsRepository.js';
import { postRow } from '../helpers/communityFixtures.js';

function mapped(error: { code?: string; hint?: string | null }): unknown {
  try {
    throwMappedCommunityError(error);
  } catch (thrown) {
    return thrown;
  }
  return undefined;
}

describe('throwMappedCommunityError', () => {
  it('maps P0429 to 429 RATE_LIMITED with the SQL hint as the reason', () => {
    const error = mapped({ code: 'P0429', hint: 'COOLDOWN' }) as ApiError;
    expect(error).toBeInstanceOf(ApiError);
    expect(error.statusCode).toBe(429);
    expect(error.details).toEqual({ reason: 'COOLDOWN' });
  });

  it('maps P0404 to 404 and P0403 to 403 with the hint', () => {
    expect((mapped({ code: 'P0404' }) as ApiError).statusCode).toBe(404);
    const forbidden = mapped({ code: 'P0403', hint: 'EDIT_WINDOW_EXPIRED' }) as ApiError;
    expect(forbidden.statusCode).toBe(403);
    expect(forbidden.details).toEqual({ reason: 'EDIT_WINDOW_EXPIRED' });
  });

  it('rethrows anything else unchanged (becomes a 500)', () => {
    const original = { code: '42501', message: 'denied' };
    expect(mapped(original)).toBe(original);
  });
});

describe('normalizePostRow', () => {
  it('accepts the prediction embed as an object, an array, or null', () => {
    const prediction = { direction: 'UP', window_minutes: 15 };
    expect(normalizePostRow({ ...postRow(), prediction }).prediction).toEqual(prediction);
    expect(normalizePostRow({ ...postRow(), prediction: [prediction] }).prediction).toEqual(prediction);
    expect(normalizePostRow({ ...postRow(), prediction: [] }).prediction).toBeNull();
    expect(normalizePostRow({ ...postRow(), prediction: null }).prediction).toBeNull();
  });
});

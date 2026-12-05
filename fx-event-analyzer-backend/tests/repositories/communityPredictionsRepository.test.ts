import { describe, expect, it } from 'vitest';
import { ApiError } from '../../src/errors/ApiError.js';
import { insertPost, throwMappedCommunityError } from '../../src/repositories/communityPostsRepository.js';
import type { SupabaseClient } from '@supabase/supabase-js';

function mapped(error: { code?: string; hint?: string | null; message?: string; details?: string | null }): unknown {
  try {
    throwMappedCommunityError(error);
  } catch (thrown) {
    return thrown;
  }
  return undefined;
}

describe('prediction unique violation', () => {
  it('maps the (author, event, pair, window) unique violation to 409 PREDICTION_ALREADY_EXISTS', () => {
    const error = mapped({
      code: '23505',
      message: 'duplicate key value violates unique constraint "post_predictions_author_event_pair_window_key"',
    }) as ApiError;
    expect(error).toBeInstanceOf(ApiError);
    expect(error.statusCode).toBe(409);
    expect(error.details).toEqual({ reason: 'PREDICTION_ALREADY_EXISTS' });
  });

  it('does not turn another unique violation into a 409', () => {
    const original = { code: '23505', message: 'duplicate key value violates unique constraint "other_key"' };
    expect(mapped(original)).toBe(original);
  });

  it('maps P0429 PREDICTION_DAILY_LIMIT to 429 with that reason', () => {
    const error = mapped({ code: 'P0429', hint: 'PREDICTION_DAILY_LIMIT' }) as ApiError;
    expect(error.statusCode).toBe(429);
    expect(error.details).toEqual({ reason: 'PREDICTION_DAILY_LIMIT' });
  });
});

describe('insertPost', () => {
  function fakeSupabase(calls: { fn: string; args: Record<string, unknown> }[]): SupabaseClient {
    return {
      rpc: (fn: string, args: Record<string, unknown>) => {
        calls.push({ fn, args });
        return { single: () => Promise.resolve({ data: { id: 'new-id' }, error: null }) };
      },
    } as unknown as SupabaseClient;
  }
  const base = { authorId: 'a', title: 't', body: 'b', fxPairId: 'p', eventId: 'e' };

  it('sends kind PREDICTION with direction and window to the one SQL function (one transaction)', async () => {
    const calls: { fn: string; args: Record<string, unknown> }[] = [];
    await insertPost(fakeSupabase(calls), { ...base, prediction: { direction: 'DOWN', window_minutes: 60 } });
    expect(calls).toHaveLength(1);
    expect(calls[0]!.fn).toBe('community_insert_post');
    expect(calls[0]!.args).toMatchObject({
      p_kind: 'PREDICTION',
      p_prediction_direction: 'DOWN',
      p_prediction_window_minutes: 60,
      p_max_predictions_per_day: 3,
    });
    expect(Object.keys(calls[0]!.args).filter((key) => /price|pips|result/.test(key))).toEqual([]);
  });

  it('sends kind ANALYSIS with null prediction fields when there is no prediction', async () => {
    const calls: { fn: string; args: Record<string, unknown> }[] = [];
    await insertPost(fakeSupabase(calls), base);
    expect(calls[0]!.args).toMatchObject({
      p_kind: 'ANALYSIS',
      p_prediction_direction: null,
      p_prediction_window_minutes: null,
    });
  });
});

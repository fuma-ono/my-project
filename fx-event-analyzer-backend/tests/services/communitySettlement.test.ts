import type { SupabaseClient } from '@supabase/supabase-js';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import * as gradingRepo from '../../src/repositories/communityGradingRepository.js';
import { settlePredictions, skipReason } from '../../src/services/communitySettlement.js';
import { startSettlementScheduler } from '../../src/services/communitySettlementScheduler.js';

vi.mock('../../src/repositories/communityGradingRepository.js');

const supabase = {} as SupabaseClient;
const ALL_ON = { predictionsEnabled: true, gradingEnabled: true, priceFeaturesEnabled: true };
const NOW = new Date('2026-12-30T00:00:00Z');

const pred = (post_id: string, direction: 'UP' | 'DOWN', window_minutes = 15, event_id = 'e1', fx_pair_id = 'p1') => ({
  post_id,
  author_id: 'a1',
  event_id,
  fx_pair_id,
  window_minutes,
  direction,
  release_datetime: '2026-12-05T13:30:00Z',
});
const reaction = (timeframe: string, pips: number | null, data_status = 'AVAILABLE', event_id = 'e1') => ({
  event_id,
  fx_pair_id: 'p1',
  timeframe,
  pips,
  data_status,
});

beforeEach(() => {
  vi.resetAllMocks();
});

describe('settlePredictions switches', () => {
  it('reports SKIPPED and reads nothing while any switch is off', async () => {
    for (const [switches, reason] of [
      [{ ...ALL_ON, predictionsEnabled: false }, 'predictions_disabled'],
      [{ ...ALL_ON, gradingEnabled: false }, 'grading_disabled'],
      [{ ...ALL_ON, priceFeaturesEnabled: false }, 'price_features_disabled'],
    ] as const) {
      const result = await settlePredictions(supabase, switches, NOW);
      expect(result).toMatchObject({ status: 'SKIPPED', reason, graded: 0 });
      expect(skipReason(switches)).toBe(reason);
    }
    expect(gradingRepo.listUngradedPredictions).not.toHaveBeenCalled();
    expect(gradingRepo.insertGrading).not.toHaveBeenCalled();
  });
});

describe('settlePredictions', () => {
  it('grades each prediction with the stored reaction of its own window', async () => {
    vi.mocked(gradingRepo.listUngradedPredictions).mockResolvedValue([
      pred('post-hit', 'UP', 15),
      pred('post-miss', 'DOWN', 15),
      pred('post-draw', 'UP', 30),
      pred('post-60', 'DOWN', 60),
    ]);
    vi.mocked(gradingRepo.listWindowReactions).mockResolvedValue([
      reaction('15m', 4.5),
      reaction('30m', 0),
      reaction('60m', -12),
    ]);
    vi.mocked(gradingRepo.insertGrading).mockResolvedValue(true);

    const result = await settlePredictions(supabase, ALL_ON, NOW);

    expect(result).toMatchObject({
      status: 'OK',
      examined: 4,
      graded: 4,
      hit: 2,
      miss: 1,
      draw: 1,
      price_data_missing: 0,
    });
    expect(vi.mocked(gradingRepo.insertGrading).mock.calls.map((c) => [c[1], c[2]])).toEqual([
      ['post-hit', 'HIT'],
      ['post-miss', 'MISS'],
      ['post-draw', 'DRAW'],
      ['post-60', 'HIT'],
    ]);
  });

  it('never guesses: missing / not AVAILABLE reactions write nothing', async () => {
    vi.mocked(gradingRepo.listUngradedPredictions).mockResolvedValue([
      pred('no-row', 'UP', 15),
      pred('pending', 'UP', 30),
      pred('null-pips', 'DOWN', 60),
    ]);
    vi.mocked(gradingRepo.listWindowReactions).mockResolvedValue([
      reaction('30m', 5, 'PENDING'),
      reaction('60m', null),
    ]);

    const result = await settlePredictions(supabase, ALL_ON, NOW);

    expect(result).toMatchObject({ status: 'OK', examined: 3, graded: 0, price_data_missing: 3 });
    expect(gradingRepo.insertGrading).not.toHaveBeenCalled();
  });

  it('is idempotent: a result that already exists is counted, not changed', async () => {
    vi.mocked(gradingRepo.listUngradedPredictions).mockResolvedValue([pred('p', 'UP')]);
    vi.mocked(gradingRepo.listWindowReactions).mockResolvedValue([reaction('15m', 2)]);
    vi.mocked(gradingRepo.insertGrading).mockResolvedValue(false);

    const result = await settlePredictions(supabase, ALL_ON, NOW);

    expect(result).toMatchObject({ graded: 0, already_graded: 1 });
  });

  it('does nothing when there is nothing to settle (no reaction read)', async () => {
    vi.mocked(gradingRepo.listUngradedPredictions).mockResolvedValue([]);
    const result = await settlePredictions(supabase, ALL_ON, NOW);
    expect(result).toMatchObject({ status: 'OK', examined: 0 });
    expect(gradingRepo.listWindowReactions).not.toHaveBeenCalled();
  });
});

describe('settlement scheduler guards', () => {
  const REF = 'abcdefghijklmnopqrst';
  function jwt(ref: string): string {
    const part = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
    return `${part({ alg: 'HS256' })}.${part({ ref })}.sig`;
  }
  const devEnv = {
    COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED: 'true',
    DEV_PROJECT_REF: REF,
    SUPABASE_URL: `https://${REF}.supabase.co`,
    SUPABASE_SERVICE_ROLE_KEY: jwt(REF),
  };
  const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };
  const base = { supabase, switches: ALL_ON, logger };

  it('is never started by default (flag unset or not exactly "true")', () => {
    expect(
      startSettlementScheduler({ ...base, env: { ...devEnv, COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED: undefined } }),
    ).toBeNull();
    expect(
      startSettlementScheduler({ ...base, env: { ...devEnv, COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED: 'TRUE' } }),
    ).toBeNull();
  });

  it('refuses a database that is not the DEV project, even when enabled', () => {
    const other = { ...devEnv, SUPABASE_URL: 'https://zzzzzzzzzzzzzzzzzzzz.supabase.co' };
    expect(startSettlementScheduler({ ...base, env: other })).toBeNull();
    expect(logger.error).toHaveBeenCalledWith(
      expect.objectContaining({ event: 'community_settlement_refused' }),
      expect.any(String),
    );
    expect(startSettlementScheduler({ ...base, env: { COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED: 'true' } })).toBeNull();
  });

  it('on DEV it runs one cycle at a time and survives a failing run', async () => {
    let release: (() => void) | undefined;
    const run = vi
      .fn()
      .mockImplementationOnce(() => new Promise((resolve) => (release = () => resolve({ status: 'OK' }))))
      .mockRejectedValueOnce(new Error('boom'));
    const scheduler = startSettlementScheduler({ ...base, env: devEnv, run, firstRunDelayMs: 3_600_000 })!;
    expect(scheduler).not.toBeNull();
    const first = scheduler.runCycle();
    expect(await scheduler.runCycle()).toBe(false); // lock: second cycle skipped while the first runs
    release!();
    expect(await first).toBe(true);
    expect(await scheduler.runCycle()).toBe(true); // a throw is logged, not rethrown
    expect(logger.error).toHaveBeenCalledWith(
      expect.objectContaining({ event: 'community_settlement_failed' }),
      expect.any(String),
    );
    scheduler.stop();
  });
});

import type { SupabaseClient } from '@supabase/supabase-js';
import { gradePrediction, type GradeOutcome } from '../domain/communityPredictionGrading.js';
import {
  insertGrading,
  listUngradedPredictions,
  listWindowReactions,
  type StoredWindowReaction,
} from '../repositories/communityGradingRepository.js';

/**
 * Settlement of community predictions (答え合わせ): for every prediction whose evaluation window is over and that has no
 * result yet, compare the direction with the stored reaction of that window (event_price_reactions) and write the result.
 *
 * - Idempotent: prediction_grade_insert does nothing for a prediction that already has a result, and a prediction is only
 *   read when it has none. Running twice (or concurrently) never changes or duplicates a result; results are never updated.
 * - Never guesses: no stored reaction / not AVAILABLE / no pips -> nothing is written (counted as price_data_missing), so
 *   the app keeps showing 「判定できません(価格データ準備中)」 for it and a later run can settle it.
 * - Reads stored reactions only. It does not ingest or fetch any price (price ingestion is gated by PRICE_FEATURES_ENABLED / rights L17).
 * - Switches: needs COMMUNITY_PREDICTIONS_ENABLED, COMMUNITY_GRADING_ENABLED and PRICE_FEATURES_ENABLED all true; otherwise it
 *   reports SKIPPED and touches nothing. Never auto-enabled: the in-process timer additionally needs
 *   COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED=true and the DEV database (communitySettlementScheduler.ts).
 */
export const SETTLEMENT_BATCH_SIZE = 200;

export interface SettlementSwitches {
  predictionsEnabled: boolean;
  gradingEnabled: boolean;
  priceFeaturesEnabled: boolean;
}

export interface SettlementResult {
  status: 'OK' | 'SKIPPED';
  reason?: 'predictions_disabled' | 'grading_disabled' | 'price_features_disabled';
  examined: number;
  graded: number;
  hit: number;
  miss: number;
  draw: number;
  price_data_missing: number;
  already_graded: number;
}

const EMPTY: Omit<SettlementResult, 'status'> = {
  examined: 0,
  graded: 0,
  hit: 0,
  miss: 0,
  draw: 0,
  price_data_missing: 0,
  already_graded: 0,
};

export function skipReason(switches: SettlementSwitches): NonNullable<SettlementResult['reason']> | null {
  if (!switches.predictionsEnabled) return 'predictions_disabled';
  if (!switches.gradingEnabled) return 'grading_disabled';
  if (!switches.priceFeaturesEnabled) return 'price_features_disabled';
  return null;
}

const reactionKey = (eventId: string, fxPairId: string, timeframe: string) => `${eventId}|${fxPairId}|${timeframe}`;

export async function settlePredictions(
  supabase: SupabaseClient,
  switches: SettlementSwitches,
  now: Date = new Date(),
  batchSize: number = SETTLEMENT_BATCH_SIZE,
): Promise<SettlementResult> {
  const reason = skipReason(switches);
  if (reason !== null) return { status: 'SKIPPED', reason, ...EMPTY };

  const result: SettlementResult = { status: 'OK', ...EMPTY };
  const pending = await listUngradedPredictions(supabase, now, batchSize);
  result.examined = pending.length;
  if (pending.length === 0) return result;

  const reactions = await listWindowReactions(
    supabase,
    [...new Set(pending.map((p) => p.event_id))],
    [...new Set(pending.map((p) => p.fx_pair_id))],
  );
  const byKey = new Map<string, StoredWindowReaction>(
    reactions.map((r) => [reactionKey(r.event_id, r.fx_pair_id, r.timeframe), r]),
  );

  for (const prediction of pending) {
    const reaction =
      byKey.get(reactionKey(prediction.event_id, prediction.fx_pair_id, `${prediction.window_minutes}m`)) ?? null;
    const outcome: GradeOutcome | null = gradePrediction(prediction.direction, reaction);
    if (outcome === null) {
      result.price_data_missing++;
      continue;
    }
    if (await insertGrading(supabase, prediction.post_id, outcome)) {
      result.graded++;
      if (outcome === 'HIT') result.hit++;
      else if (outcome === 'MISS') result.miss++;
      else result.draw++;
    } else {
      result.already_graded++;
    }
  }
  return result;
}

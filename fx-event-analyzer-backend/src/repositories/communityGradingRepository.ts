import type { SupabaseClient } from '@supabase/supabase-js';
import type { GradeOutcome } from '../domain/communityPredictionGrading.js';

/** Reads and writes for the settlement job (service_role). The write goes through prediction_grade_insert (idempotent). */

export interface UngradedPrediction {
  post_id: string;
  author_id: string;
  event_id: string;
  fx_pair_id: string;
  window_minutes: number;
  direction: 'UP' | 'DOWN';
  release_datetime: string;
}

export async function listUngradedPredictions(
  supabase: SupabaseClient,
  now: Date,
  limit: number,
): Promise<UngradedPrediction[]> {
  const { data, error } = await supabase.rpc('prediction_ungraded', { p_now: now.toISOString(), p_limit: limit });
  if (error) throw error;
  return (data ?? []) as UngradedPrediction[];
}

export interface StoredWindowReaction {
  event_id: string;
  fx_pair_id: string;
  timeframe: string;
  pips: number | null;
  data_status: string;
}

/** Stored reactions (event_price_reactions) for the given events and pairs, windows 15m / 30m / 60m. Read-only. */
export async function listWindowReactions(
  supabase: SupabaseClient,
  eventIds: readonly string[],
  fxPairIds: readonly string[],
): Promise<StoredWindowReaction[]> {
  if (eventIds.length === 0 || fxPairIds.length === 0) return [];
  const { data, error } = await supabase
    .from('event_price_reactions')
    .select('event_id, fx_pair_id, timeframe, pips, data_status')
    .in('event_id', [...eventIds])
    .in('fx_pair_id', [...fxPairIds])
    .in('timeframe', ['15m', '30m', '60m']);
  if (error) throw error;
  return (
    (data ?? []) as {
      event_id: string;
      fx_pair_id: string;
      timeframe: string;
      pips: number | string | null;
      data_status: string;
    }[]
  ).map((r) => ({ ...r, pips: r.pips === null ? null : Number(r.pips) }));
}

/** true = a new result row was written; false = the prediction already had one (nothing changed). */
export async function insertGrading(supabase: SupabaseClient, postId: string, outcome: GradeOutcome): Promise<boolean> {
  const { data, error } = await supabase.rpc('prediction_grade_insert', { p_post_id: postId, p_outcome: outcome });
  if (error) throw error;
  return data === true;
}

/**
 * Settings for community predictions (B4). Both values are configuration, not code constants, so the owner's
 * decision on the deadline X (design_v2_data.txt B.1; default 15 minutes) changes without a release.
 *
 * COMMUNITY_PREDICTIONS_ENABLED: only the string 'true' enables predictions; unset or anything else is OFF (fail-safe: public predictions are the legal C-3
 * question, the rollout setting is the owner's decision). When off, a request that carries a prediction is answered
 * 422 PREDICTIONS_DISABLED; analysis posts are unaffected.
 * COMMUNITY_PREDICTION_DEADLINE_MINUTES: a prediction is accepted only while now < release - X minutes.
 */
export const DEFAULT_PREDICTION_DEADLINE_MINUTES = 15;

export function parseCommunityPredictionsEnabled(value: string | undefined): boolean {
  return value === 'true';
}

/** A positive integer number of minutes; anything else (unset, empty, 0, negative, 1.5, text) is the default. */
export function parsePredictionDeadlineMinutes(value: string | undefined): number {
  if (value === undefined || !/^\d+$/.test(value.trim())) return DEFAULT_PREDICTION_DEADLINE_MINUTES;
  const minutes = Number(value.trim());
  return minutes > 0 && minutes <= 24 * 60 ? minutes : DEFAULT_PREDICTION_DEADLINE_MINUTES;
}

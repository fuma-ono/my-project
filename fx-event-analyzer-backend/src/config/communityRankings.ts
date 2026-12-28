/**
 * Server switches for the community rankings, the app/user comparison and the prediction results (答え合わせ).
 * All of them are plain environment values (no release is needed to change them), each with its own safe default:
 *
 * - COMMUNITY_RANKINGS_ENABLED          default ON  ('false' turns it OFF)  popularity / streak rankings, author strengths
 * - COMMUNITY_COMPARISON_ENABLED        default ON  ('false' turns it OFF)  GET /community/posts/:id/comparison
 * - COMMUNITY_GRADING_ENABLED           default OFF (only 'true' turns it ON) results (HIT / MISS) + the accuracy ranking.
 *                                       Needs COMMUNITY_PREDICTIONS_ENABLED=true as well (no predictions = nothing to grade).
 * - COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED default OFF (only 'true') in-process settlement job; DEV database only
 *                                       (read from the process environment in server.ts, like INGEST_SCHEDULER_ENABLED).
 *
 * Reading price data (the app-side outlook, the settlement) additionally needs PRICE_FEATURES_ENABLED (rights L17).
 */

/** Default ON: only the string 'false' (trimmed, case-insensitive) turns it OFF. */
export function parseCommunityRankingsEnabled(value: string | undefined): boolean {
  return value === undefined ? true : value.trim().toLowerCase() !== 'false';
}

/** Default ON: only the string 'false' turns it OFF. */
export function parseCommunityComparisonEnabled(value: string | undefined): boolean {
  return value === undefined ? true : value.trim().toLowerCase() !== 'false';
}

/** Default OFF: only the string 'true' enables. */
export function parseCommunityGradingEnabled(value: string | undefined): boolean {
  return value === 'true';
}

/** Default OFF: only the string 'true' enables. */
export function parseCommunitySettlementSchedulerEnabled(env: Readonly<Record<string, string | undefined>>): boolean {
  return env.COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED === 'true';
}

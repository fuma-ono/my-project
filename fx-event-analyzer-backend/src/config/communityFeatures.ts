/**
 * Community feature flags returned to the app (GET /community/me/access -> `features`). Environment-driven, so the owner
 * can switch each feature individually without a release. Each flag has its own safe default for an unset/garbage value:
 *
 * - predictions_enabled      COMMUNITY_PREDICTIONS_ENABLED       only 'true' enables (default OFF; same value that makes the
 *                                                                 server answer 422 PREDICTIONS_DISABLED, see communityPredictions.ts)
 * - polls_enabled            COMMUNITY_POLLS_ENABLED             only 'false' disables (default ON; polls are shipped and read-safe)
 * - withdrawal_entry_enabled COMMUNITY_WITHDRAWAL_ENTRY_ENABLED  only 'true' enables (default OFF)
 * - follow_enabled           COMMUNITY_FOLLOW_ENABLED            only 'false' disables (default ON). Server-enforced: OFF = PUT follow 403
 *                                                                 FOLLOW_DISABLED, feed=following 422, no follow fields in responses
 *                                                                 (unfollow stays possible)
 * - recommended_enabled      COMMUNITY_RECOMMENDED_ENABLED       only 'false' disables (default ON). Server-enforced: OFF = feed=recommended 422
 * - comment_likes_enabled    COMMUNITY_COMMENT_LIKES_ENABLED     only 'false' disables (default ON). Server-enforced: OFF = PUT / DELETE
 *                                                                 /community/comments/:id/like 403 COMMENT_LIKES_DISABLED, sort=popular 422,
 *                                                                 no like_count / liked_by_me on comments
 *
 * These flags control what the app SHOWS. The server-side enforcement that exists is for predictions (422), the write-mode kill
 * switch, follow_enabled and recommended_enabled; polls_enabled and withdrawal_entry_enabled do not block API calls.
 */
export interface CommunityFeatures {
  predictions_enabled: boolean;
  polls_enabled: boolean;
  withdrawal_entry_enabled: boolean;
  follow_enabled: boolean;
  recommended_enabled: boolean;
  comment_likes_enabled: boolean;
}

/** Default ON: only the string 'false' (trimmed, case-insensitive) turns it OFF. */
export function parseCommunityPollsEnabled(value: string | undefined): boolean {
  return value === undefined ? true : value.trim().toLowerCase() !== 'false';
}

/** Default ON: only the string 'false' (trimmed, case-insensitive) turns it OFF. Used by follow, recommended and comment likes. */
export function parseCommunityDefaultOnFlag(value: string | undefined): boolean {
  return parseCommunityPollsEnabled(value);
}

/** Default OFF: only the string 'true' enables. */
export function parseCommunityWithdrawalEntryEnabled(value: string | undefined): boolean {
  return value === 'true';
}

export function communityFeaturesFrom(env: {
  COMMUNITY_PREDICTIONS_ENABLED: boolean;
  COMMUNITY_POLLS_ENABLED: boolean;
  COMMUNITY_WITHDRAWAL_ENTRY_ENABLED: boolean;
  COMMUNITY_FOLLOW_ENABLED: boolean;
  COMMUNITY_RECOMMENDED_ENABLED: boolean;
  COMMUNITY_COMMENT_LIKES_ENABLED: boolean;
}): CommunityFeatures {
  return {
    predictions_enabled: env.COMMUNITY_PREDICTIONS_ENABLED,
    polls_enabled: env.COMMUNITY_POLLS_ENABLED,
    withdrawal_entry_enabled: env.COMMUNITY_WITHDRAWAL_ENTRY_ENABLED,
    follow_enabled: env.COMMUNITY_FOLLOW_ENABLED,
    recommended_enabled: env.COMMUNITY_RECOMMENDED_ENABLED,
    comment_likes_enabled: env.COMMUNITY_COMMENT_LIKES_ENABLED,
  };
}

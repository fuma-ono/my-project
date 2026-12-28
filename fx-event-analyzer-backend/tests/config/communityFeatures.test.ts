import { describe, expect, it } from 'vitest';
import {
  communityFeaturesFrom,
  parseCommunityDefaultOnFlag,
  parseCommunityPollsEnabled,
  parseCommunityWithdrawalEntryEnabled,
} from '../../src/config/communityFeatures.js';

describe('community feature flag parsing', () => {
  it('polls: default ON, only "false" turns OFF', () => {
    expect(parseCommunityPollsEnabled(undefined)).toBe(true);
    expect(parseCommunityPollsEnabled('')).toBe(true);
    expect(parseCommunityPollsEnabled('true')).toBe(true);
    expect(parseCommunityPollsEnabled('garbage')).toBe(true);
    expect(parseCommunityPollsEnabled('false')).toBe(false);
    expect(parseCommunityPollsEnabled(' FALSE ')).toBe(false);
  });

  it('withdrawal entry: default OFF, only "true" turns ON', () => {
    expect(parseCommunityWithdrawalEntryEnabled(undefined)).toBe(false);
    expect(parseCommunityWithdrawalEntryEnabled('1')).toBe(false);
    expect(parseCommunityWithdrawalEntryEnabled('TRUE')).toBe(false);
    expect(parseCommunityWithdrawalEntryEnabled('true')).toBe(true);
  });

  it('builds the response object', () => {
    expect(
      communityFeaturesFrom({
        COMMUNITY_PREDICTIONS_ENABLED: true,
        COMMUNITY_POLLS_ENABLED: false,
        COMMUNITY_WITHDRAWAL_ENTRY_ENABLED: false,
        COMMUNITY_FOLLOW_ENABLED: true,
        COMMUNITY_RECOMMENDED_ENABLED: false,
        COMMUNITY_COMMENT_LIKES_ENABLED: true,
      }),
    ).toEqual({
      predictions_enabled: true,
      polls_enabled: false,
      withdrawal_entry_enabled: false,
      follow_enabled: true,
      recommended_enabled: false,
      comment_likes_enabled: true,
    });
  });

  it('follow / recommended: default ON, only "false" turns OFF', () => {
    expect(parseCommunityDefaultOnFlag(undefined)).toBe(true);
    expect(parseCommunityDefaultOnFlag('')).toBe(true);
    expect(parseCommunityDefaultOnFlag('garbage')).toBe(true);
    expect(parseCommunityDefaultOnFlag('0')).toBe(true);
    expect(parseCommunityDefaultOnFlag(' False ')).toBe(false);
  });
});

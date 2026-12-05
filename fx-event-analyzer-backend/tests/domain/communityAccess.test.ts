import { describe, expect, it } from 'vitest';
import {
  canPerformWrite,
  evaluateCommunityAccess,
  requiresMembershipLookup,
  type CommunityWriteOperation,
} from '../../src/domain/communityAccess.js';
import {
  COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS,
  communityAllowlistMode,
  parseCommunityBetaAllowlistEnabled,
} from '../../src/config/communityAccess.js';

const ops = (...names: CommunityWriteOperation[]) => new Set<CommunityWriteOperation>(names);
const BOTH = ops('post.create', 'post.edit', 'comment.create');

describe('shipped config (B10b)', () => {
  it('controls exactly post.create, post.edit and comment.create', () => {
    expect([...COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS].sort()).toEqual([
      'comment.create',
      'post.create',
      'post.edit',
    ]);
  });

  it('flag: only the exact string true enables; the mode follows (default open)', () => {
    for (const value of [undefined, '', '1', 'TRUE', 'yes', 'false', ' true']) {
      expect(parseCommunityBetaAllowlistEnabled(value)).toBe(false);
    }
    expect(parseCommunityBetaAllowlistEnabled('true')).toBe(true);
    expect(communityAllowlistMode(false)).toBe('open');
    expect(communityAllowlistMode(true)).toBe('invite_only');
  });
});

describe('evaluateCommunityAccess', () => {
  it.each([true, false])('empty controlled set allows everyone (member=%s), in any mode', (isMember) => {
    for (const mode of [null, 'open', 'invite_only'] as const) {
      expect(evaluateCommunityAccess({ mode, controlledOperations: ops(), isMember })).toEqual({
        can_post: true,
        can_comment: true,
        reason: null,
      });
    }
  });

  it('invite_only + controlled: member allowed, non-member gets NOT_INVITED', () => {
    expect(evaluateCommunityAccess({ mode: 'invite_only', controlledOperations: BOTH, isMember: true })).toEqual({
      can_post: true,
      can_comment: true,
      reason: null,
    });
    expect(evaluateCommunityAccess({ mode: 'invite_only', controlledOperations: BOTH, isMember: false })).toEqual({
      can_post: false,
      can_comment: false,
      reason: 'NOT_INVITED',
    });
  });

  it('mode open or undecided allows non-members even when operations are controlled', () => {
    for (const mode of ['open', null] as const) {
      expect(evaluateCommunityAccess({ mode, controlledOperations: BOTH, isMember: false })).toEqual({
        can_post: true,
        can_comment: true,
        reason: null,
      });
    }
  });

  it('only the controlled operation is blocked', () => {
    expect(
      evaluateCommunityAccess({ mode: 'invite_only', controlledOperations: ops('comment.create'), isMember: false }),
    ).toEqual({ can_post: true, can_comment: false, reason: 'NOT_INVITED' });
  });
});

describe('canPerformWrite / requiresMembershipLookup', () => {
  it('post.edit follows the controlled set', () => {
    const input = { mode: 'invite_only', controlledOperations: ops('post.edit'), isMember: false } as const;
    expect(canPerformWrite('post.edit', input)).toBe(false);
    expect(canPerformWrite('post.create', input)).toBe(true);
  });

  it('needs a membership read only for invite_only with a non-empty set', () => {
    expect(requiresMembershipLookup('invite_only', BOTH)).toBe(true);
    expect(requiresMembershipLookup('invite_only', ops())).toBe(false);
    expect(requiresMembershipLookup('open', BOTH)).toBe(false);
    expect(requiresMembershipLookup(null, BOTH)).toBe(false);
  });
});

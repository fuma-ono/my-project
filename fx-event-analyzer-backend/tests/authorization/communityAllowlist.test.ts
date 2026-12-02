import type { SupabaseClient } from '@supabase/supabase-js';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerCommunityWriteHook, requireCommunityWriter } from '../../src/authorization/community.js';
import { createCommunityAllowlistHook } from '../../src/authorization/communityAllowlist.js';
import { COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS } from '../../src/config/communityAccess.js';
import type { CommunityWriteOperation } from '../../src/domain/communityAccess.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, COMMUNITY_USER_ID } from '../helpers/communityFixtures.js';

vi.mock('../../src/repositories/communityPostsRepository.js');

const supabase = {} as unknown as SupabaseClient;
const m = vi.mocked(repo);
const cleanups: (() => void)[] = [];
const OPS: CommunityWriteOperation[] = ['post.create', 'post.edit', 'comment.create'];

beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
});
afterEach(() => {
  for (const cleanup of cleanups.splice(0)) cleanup();
});

function allowlist(isMember: () => Promise<boolean>, mode: 'invite_only' | 'open' | null = 'invite_only') {
  return createCommunityAllowlistHook({
    mode,
    controlledOperations: COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS,
    isMember,
  });
}

/** Stand-in for B5's kill switch: an independent hook that denies with 503 WRITES_PAUSED when paused. */
function killSwitch(paused: boolean) {
  return () => {
    if (paused) throw new ApiError('SERVICE_UNAVAILABLE', 'Writes are paused.', { reason: 'WRITES_PAUSED' });
  };
}

async function outcome(operation: CommunityWriteOperation): Promise<string> {
  try {
    await requireCommunityWriter(supabase, COMMUNITY_USER_ID, operation);
    return 'allowed';
  } catch (error) {
    const e = error as ApiError;
    return `${e.statusCode}:${(e.details?.reason as string | undefined) ?? e.code}`;
  }
}

describe('allow-list hook', () => {
  it.each(OPS)('non-member is denied %s with 403 NOT_INVITED', async (operation) => {
    cleanups.push(registerCommunityWriteHook(allowlist(() => Promise.resolve(false))));
    expect(await outcome(operation)).toBe('403:NOT_INVITED');
  });

  it.each(OPS)('member is allowed %s', async (operation) => {
    cleanups.push(registerCommunityWriteHook(allowlist(() => Promise.resolve(true))));
    expect(await outcome(operation)).toBe('allowed');
  });

  it.each(['open', null] as const)('mode %s: allows non-members and never reads the list', async (mode) => {
    const lookup = vi.fn(() => Promise.resolve(false));
    cleanups.push(registerCommunityWriteHook(allowlist(lookup, mode)));
    expect(await outcome('post.create')).toBe('allowed');
    expect(lookup).not.toHaveBeenCalled();
  });

  it('a lookup failure denies (fail-closed): never allowed, 500', async () => {
    cleanups.push(registerCommunityWriteHook(allowlist(() => Promise.reject(new Error('db down')))));
    for (const operation of OPS) expect(await outcome(operation)).toBe('500:INTERNAL_ERROR');
  });

  it('an operation outside the controlled set is not checked', async () => {
    const lookup = vi.fn(() => Promise.resolve(false));
    const hook = createCommunityAllowlistHook({
      mode: 'invite_only',
      controlledOperations: new Set<CommunityWriteOperation>(['post.create']),
      isMember: lookup,
    });
    cleanups.push(registerCommunityWriteHook(hook));
    expect(await outcome('comment.create')).toBe('allowed');
    expect(lookup).not.toHaveBeenCalled();
  });
});

describe('coexistence with the kill-switch hook (ordering contract in authorization/communityAllowlist.ts)', () => {
  it.each([
    ['allow-list first', true],
    ['kill switch first', false],
  ])('%s: allowed only if both allow', async (_name, allowlistFirst) => {
    const register = (paused: boolean, member: boolean) => {
      const a = allowlist(() => Promise.resolve(member));
      const k = killSwitch(paused);
      for (const hook of allowlistFirst ? [a, k] : [k, a]) cleanups.push(registerCommunityWriteHook(hook));
    };
    const reset = () => {
      for (const cleanup of cleanups.splice(0)) cleanup();
    };

    register(false, true);
    expect(await outcome('post.create')).toBe('allowed');
    reset();

    register(true, true);
    expect(await outcome('post.create')).toBe('503:WRITES_PAUSED');
    reset();

    register(false, false);
    expect(await outcome('comment.create')).toBe('403:NOT_INVITED');
    reset();

    // Both deny: the first-registered hook's error is reported (callers must not depend on which).
    register(true, false);
    expect(await outcome('post.edit')).toBe(allowlistFirst ? '403:NOT_INVITED' : '503:WRITES_PAUSED');
  });

  it('removing one hook leaves the other in force', async () => {
    const removeKill = registerCommunityWriteHook(killSwitch(true));
    cleanups.push(registerCommunityWriteHook(allowlist(() => Promise.resolve(false))));
    removeKill();
    expect(await outcome('post.create')).toBe('403:NOT_INVITED');
  });
});

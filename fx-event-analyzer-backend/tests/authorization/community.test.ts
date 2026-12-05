import type { SupabaseClient } from '@supabase/supabase-js';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  communityWriteHookCount,
  registerCommunityWriteHook,
  requireCommunityWriter,
} from '../../src/authorization/community.js';
import { ApiError } from '../../src/errors/ApiError.js';
import * as repo from '../../src/repositories/communityPostsRepository.js';
import { authorRow, COMMUNITY_USER_ID } from '../helpers/communityFixtures.js';

vi.mock('../../src/repositories/communityPostsRepository.js');

const supabase = {} as unknown as SupabaseClient;
const m = vi.mocked(repo);
const cleanups: (() => void)[] = [];

beforeEach(() => {
  vi.resetAllMocks();
  m.getAuthorByUserId.mockResolvedValue(authorRow());
  m.getLatestTermsVersion.mockResolvedValue(null);
});
afterEach(() => {
  for (const cleanup of cleanups.splice(0)) cleanup();
});

async function reasonOf(promise: Promise<unknown>): Promise<unknown> {
  try {
    await promise;
  } catch (error) {
    return (error as ApiError).details?.reason;
  }
  return undefined;
}

describe('requireCommunityWriter', () => {
  it('has no hooks at shipment and allows an active, consenting author', async () => {
    expect(communityWriteHookCount()).toBe(0);
    await expect(requireCommunityWriter(supabase, COMMUNITY_USER_ID, 'post.create')).resolves.toMatchObject({
      id: authorRow().id,
    });
  });

  it('terms and status are checked before any hook runs', async () => {
    const hook = vi.fn();
    cleanups.push(registerCommunityWriteHook(hook));
    m.getAuthorByUserId.mockResolvedValue(authorRow({ terms_version: null, terms_accepted_at: null }));
    expect(await reasonOf(requireCommunityWriter(supabase, COMMUNITY_USER_ID, 'comment.create'))).toBe(
      'TERMS_NOT_ACCEPTED',
    );
    m.getAuthorByUserId.mockResolvedValue(authorRow({ status: 'banned' }));
    expect(await reasonOf(requireCommunityWriter(supabase, COMMUNITY_USER_ID, 'comment.create'))).toBe(
      'ACCOUNT_RESTRICTED',
    );
    expect(hook).not.toHaveBeenCalled();
  });

  it('requires re-consent only when a newer terms version exists', async () => {
    m.getLatestTermsVersion.mockResolvedValue(1);
    await expect(requireCommunityWriter(supabase, COMMUNITY_USER_ID, 'post.edit')).resolves.toBeDefined();
    m.getLatestTermsVersion.mockResolvedValue(2);
    expect(await reasonOf(requireCommunityWriter(supabase, COMMUNITY_USER_ID, 'post.edit'))).toBe('TERMS_NOT_ACCEPTED');
  });

  it('runs hooks in registration order with the operation, stops at the first denial, and unregisters', async () => {
    const order: string[] = [];
    cleanups.push(registerCommunityWriteHook((c) => void order.push(`first:${c.operation}`)));
    const removeSecond = registerCommunityWriteHook(() => {
      order.push('second');
      throw new ApiError('SERVICE_UNAVAILABLE', 'paused', { reason: 'WRITES_PAUSED' });
    });
    cleanups.push(registerCommunityWriteHook(() => void order.push('third')));
    expect(await reasonOf(requireCommunityWriter(supabase, COMMUNITY_USER_ID, 'post.create'))).toBe('WRITES_PAUSED');
    expect(order).toEqual(['first:post.create', 'second']);
    removeSecond();
    order.length = 0;
    await requireCommunityWriter(supabase, COMMUNITY_USER_ID, 'post.create');
    expect(order).toEqual(['first:post.create', 'third']);
  });
});

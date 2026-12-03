import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it } from 'vitest';
import {
  addBetaMember,
  isBetaMember,
  listBetaMembers,
  removeBetaMember,
} from '../../src/repositories/communityAllowlistRepository.js';
import { fakeSupabaseClient } from '../helpers/fakeSupabaseClient.js';

const A = '11111111-1111-1111-1111-111111111111';
const B = '22222222-2222-2222-2222-222222222222';
const rows = [
  { user_id: B, added_by: 'ops', note: null, created_at: '2026-12-02T00:00:00Z' },
  { user_id: A, added_by: null, note: 'x', created_at: '2026-12-01T00:00:00Z' },
];

describe('communityAllowlistRepository (reads)', () => {
  it('isBetaMember matches by user id only', async () => {
    const client = fakeSupabaseClient({ community_beta_members: rows });
    expect(await isBetaMember(client, A)).toBe(true);
    expect(await isBetaMember(client, '33333333-3333-3333-3333-333333333333')).toBe(false);
  });

  it('listBetaMembers is ordered by created_at ascending', async () => {
    const list = await listBetaMembers(fakeSupabaseClient({ community_beta_members: rows }));
    expect(list.map((r) => r.user_id)).toEqual([A, B]);
  });
});

describe('communityAllowlistRepository (writes, via SQL functions)', () => {
  function rpcClient(result: { data?: unknown; error?: unknown }) {
    const calls: unknown[] = [];
    const client = {
      rpc: (...args: unknown[]) => {
        calls.push(args);
        return Promise.resolve({ data: result.data ?? null, error: result.error ?? null });
      },
    } as unknown as SupabaseClient;
    return { client, calls };
  }

  it('addBetaMember calls community_allowlist_add (profile, insert and the moderation_actions audit row are one SQL transaction)', async () => {
    const { client, calls } = rpcClient({ data: true });
    expect(await addBetaMember(client, { user_id: A, added_by: 'owner', note: 'n' })).toBe(true);
    expect(calls).toEqual([
      ['community_allowlist_add', { p_user_id: A, p_actor: 'owner', p_note: 'n', p_request_id: null }],
    ]);
  });

  it('addBetaMember passes the actor (owner / delegate:<id>) and the request id for the audit row', async () => {
    const { client, calls } = rpcClient({ data: true });
    await addBetaMember(client, { user_id: A, added_by: `delegate:${B}`, request_id: 'req-1' });
    expect(calls).toEqual([
      ['community_allowlist_add', { p_user_id: A, p_actor: `delegate:${B}`, p_note: null, p_request_id: 'req-1' }],
    ]);
  });

  it('addBetaMember is idempotent: false when already a member', async () => {
    const { client } = rpcClient({ data: false });
    expect(await addBetaMember(client, { user_id: A, added_by: 'owner' })).toBe(false);
  });

  it('a missing auth user (P0404) is 404, not a 500 FK failure', async () => {
    const { client } = rpcClient({ error: { code: 'P0404', message: 'user not found' } });
    await expect(addBetaMember(client, { user_id: A, added_by: 'owner' })).rejects.toMatchObject({
      code: 'NOT_FOUND',
    });
  });

  it('removeBetaMember calls community_allowlist_remove and reports whether a row was removed', async () => {
    const hit = rpcClient({ data: true });
    expect(await removeBetaMember(hit.client, A, 'owner')).toBe(true);
    expect(hit.calls).toEqual([['community_allowlist_remove', { p_user_id: A, p_actor: 'owner', p_request_id: null }]]);
    await removeBetaMember(hit.client, A, `delegate:${B}`, 'req-2');
    expect(hit.calls[1]).toEqual([
      'community_allowlist_remove',
      { p_user_id: A, p_actor: `delegate:${B}`, p_request_id: 'req-2' },
    ]);
    expect(await removeBetaMember(rpcClient({ data: false }).client, A, 'owner')).toBe(false);
  });

  it('other write errors surface as INTERNAL', async () => {
    const { client } = rpcClient({ error: { code: 'XX000', message: 'boom' } });
    await expect(addBetaMember(client, { user_id: A, added_by: 'owner' })).rejects.toMatchObject({
      code: 'INTERNAL_ERROR',
    });
    await expect(removeBetaMember(client, A, 'owner')).rejects.toMatchObject({ code: 'INTERNAL_ERROR' });
  });
});

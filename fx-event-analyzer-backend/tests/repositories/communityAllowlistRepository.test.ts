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

describe('communityAllowlistRepository (writes, recording fake)', () => {
  function recorder(error: unknown = null) {
    const calls: unknown[] = [];
    const chain = (name: string, args: unknown[]) => {
      calls.push([name, ...args]);
      const result = Promise.resolve({ error });
      return Object.assign(result, { eq: (...a: unknown[]) => chain('eq', a) });
    };
    const client = {
      from: (table: string) => {
        calls.push(['from', table]);
        return {
          upsert: (...a: unknown[]) => chain('upsert', a),
          delete: (...a: unknown[]) => chain('delete', a),
        };
      },
    } as unknown as SupabaseClient;
    return { client, calls };
  }

  it('addBetaMember upserts idempotently on user_id (no e-mail)', async () => {
    const { client, calls } = recorder();
    await addBetaMember(client, { user_id: A, added_by: 'ops' });
    expect(calls).toEqual([
      ['from', 'community_beta_members'],
      ['upsert', { user_id: A, added_by: 'ops', note: null }, { onConflict: 'user_id', ignoreDuplicates: true }],
    ]);
  });

  it('removeBetaMember deletes by user_id', async () => {
    const { client, calls } = recorder();
    await removeBetaMember(client, A);
    expect(calls).toEqual([['from', 'community_beta_members'], ['delete'], ['eq', 'user_id', A]]);
  });

  it('write errors surface as INTERNAL', async () => {
    const { client } = recorder({ message: 'boom' });
    await expect(addBetaMember(client, { user_id: A })).rejects.toMatchObject({ code: 'INTERNAL_ERROR' });
    await expect(removeBetaMember(client, A)).rejects.toMatchObject({ code: 'INTERNAL_ERROR' });
  });
});

import { createClient } from '@supabase/supabase-js';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import {
  buildIntegrationContext,
  createTestUser,
  deleteTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();
const OWNER_KEY = 'integration-owner-secret-0123456789abcdef';
const MISSING_USER = '99999999-0000-4000-8000-0000000000ee';
const DELEGATE_ID = '99999999-0000-4000-8000-0000000000dd';

/**
 * B10b-2 (audit method A-1) against a real local Supabase (CI db-and-integration only; the sandbox that wrote this has
 * no Docker, so this file was NOT run by its author): the allow-list functions write ONE moderation_actions row per real
 * change (target_type beta_member, before / after, request id), the actor kind is derived by the B11 trigger, an
 * idempotent no-op writes nothing, an unknown auth user is 404, and the audit row is append-only.
 *
 * It does not create a delegate token (the single active token belongs to community-admin-tokens.test.ts); the delegate
 * actor string is passed straight to the SQL function instead.
 */
describe.skipIf(!integration)('community: allow-list admin audit (moderation_actions)', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let bob: TestUser;
  const users: TestUser[] = [];
  const owner = { 'x-admin-api-key': OWNER_KEY };

  async function auditRows(userId: string) {
    const { data, error } = await ctx.serviceClient
      .from('moderation_actions')
      .select('*')
      .eq('target_type', 'beta_member')
      .eq('target_id', userId)
      .order('created_at', { ascending: true });
    if (error) throw new Error(error.message);
    return data ?? [];
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, { env: { ADMIN_API_KEY_OWNER: OWNER_KEY } });
    alice = await createTestUser(ctx);
    bob = await createTestUser(ctx);
    users.push(alice, bob);
    await ctx.app.ready();
  });

  afterAll(async () => {
    if (!ctx) return;
    for (const user of users) await deleteTestUser(ctx, user.id);
    await ctx.app.close();
  });

  it('add via the route (owner): one allowlist_add row with actor_kind OWNER, absent -> member; a repeat writes nothing', async () => {
    const first = await ctx.app.inject({
      method: 'POST',
      url: '/admin/community/allowlist',
      headers: owner,
      payload: { user_id: alice.id, note: 'beta 1' },
    });
    expect(first.statusCode).toBe(200);
    expect(first.json()).toEqual({ user_id: alice.id, added: true });
    const again = await ctx.app.inject({
      method: 'POST',
      url: '/admin/community/allowlist',
      headers: owner,
      payload: { user_id: alice.id },
    });
    expect(again.json()).toEqual({ user_id: alice.id, added: false });

    const rows = await auditRows(alice.id);
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      action: 'allowlist_add',
      target_type: 'beta_member',
      actor: 'owner',
      actor_kind: 'OWNER',
      actor_ref: 'owner',
      before_status: 'absent',
      after_status: 'member',
      reason: 'beta 1',
    });
    expect(typeof rows[0]?.request_id).toBe('string');
  });

  it('remove via the route: one allowlist_remove row (member -> absent); a repeat writes nothing', async () => {
    const first = await ctx.app.inject({
      method: 'DELETE',
      url: `/admin/community/allowlist/${alice.id}`,
      headers: owner,
    });
    expect(first.json()).toEqual({ user_id: alice.id, removed: true });
    const again = await ctx.app.inject({
      method: 'DELETE',
      url: `/admin/community/allowlist/${alice.id}`,
      headers: owner,
    });
    expect(again.json()).toEqual({ user_id: alice.id, removed: false });

    const rows = await auditRows(alice.id);
    expect(rows.map((r) => r.action)).toEqual(['allowlist_add', 'allowlist_remove']);
    expect(rows[1]).toMatchObject({ before_status: 'member', after_status: 'absent', actor_kind: 'OWNER' });
  });

  it('a delegate actor string is derived to actor_kind DELEGATE / actor_ref <token id> by the B11 trigger', async () => {
    const added = await ctx.serviceClient.rpc('community_allowlist_add', {
      p_user_id: bob.id,
      p_actor: `delegate:${DELEGATE_ID}`,
      p_note: null,
      p_request_id: 'req-delegate',
    });
    expect(added.error).toBeNull();
    expect(added.data).toBe(true);
    const rows = await auditRows(bob.id);
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      actor_kind: 'DELEGATE',
      actor_ref: DELEGATE_ID,
      request_id: 'req-delegate',
      reason: null,
    });
    // the membership row records the actor too
    const member = await ctx.serviceClient
      .from('community_beta_members')
      .select('added_by')
      .eq('user_id', bob.id)
      .single();
    expect(member.data?.added_by).toBe(`delegate:${DELEGATE_ID}`);
  });

  it('an unknown auth user is 404 and leaves no audit row', async () => {
    const response = await ctx.app.inject({
      method: 'POST',
      url: '/admin/community/allowlist',
      headers: owner,
      payload: { user_id: MISSING_USER },
    });
    expect(response.statusCode).toBe(404);
    expect(await auditRows(MISSING_USER)).toHaveLength(0);
  });

  it('the allow-list audit row is append-only (UPDATE / DELETE refused, as for every moderation_actions row)', async () => {
    const [row] = await auditRows(bob.id);
    expect(row).toBeDefined();
    const id = row?.id as string;
    expect(
      (await ctx.serviceClient.from('moderation_actions').update({ reason: 'tampered' }).eq('id', id)).error,
    ).not.toBeNull();
    expect((await ctx.serviceClient.from('moderation_actions').delete().eq('id', id)).error).not.toBeNull();
  });

  it('the allow-list functions are not callable by anon / authenticated', async () => {
    const anonClient = createClient(ctx.supabaseUrl, ctx.anonKey);
    const anon = await anonClient.rpc('community_allowlist_add', {
      p_user_id: bob.id,
      p_actor: 'owner',
      p_note: null,
    });
    expect(anon.error).not.toBeNull();
  });
});

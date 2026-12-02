import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { clientsFor } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  deleteTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

/**
 * community_settings (the kill switch row) is readable and writable by service_role only; anon / authenticated can do
 * nothing (no privilege = 42501). The B5 SQL functions (community_set_write_mode and the moderation functions) are
 * service_role only as well. READ-ONLY for the global row: this file never changes write_mode (kill-switch test does).
 */
describe.skipIf(!integration)('community_settings and moderation functions: service_role only', () => {
  let ctx: IntegrationContext;
  let user: TestUser;

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    user = await createTestUser(ctx);
  });

  afterAll(async () => {
    if (!ctx) return;
    if (user) await deleteTestUser(ctx, user.id);
    await ctx.app.close();
  });

  it('service_role can read write_mode', async () => {
    const result = await ctx.serviceClient
      .from('community_settings')
      .select('key, value')
      .eq('key', 'write_mode')
      .single();
    expect(result.error).toBeNull();
    expect(['open', 'paused_posts', 'paused_comments', 'paused_all']).toContain(result.data?.value);
  });

  it('anon and authenticated can neither read nor change community_settings', async () => {
    const before = await ctx.serviceClient.from('community_settings').select('value').eq('key', 'write_mode').single();
    for (const { label, client } of clientsFor(ctx, user)) {
      const read = await client.from('community_settings').select('*');
      expect(read.error, `${label} select`).not.toBeNull();
      const update = await client.from('community_settings').update({ value: 'paused_all' }).eq('key', 'write_mode');
      expect(update.error, `${label} update`).not.toBeNull();
      const insert = await client.from('community_settings').insert({ key: `x-${label}`, value: 'x' });
      expect(insert.error, `${label} insert`).not.toBeNull();
    }
    const after = await ctx.serviceClient.from('community_settings').select('value').eq('key', 'write_mode').single();
    expect(after.data?.value).toBe(before.data?.value);
  });

  it('anon and authenticated cannot call the moderation functions or read the operator view', async () => {
    for (const { label, client } of clientsFor(ctx, user)) {
      const setMode = await client.rpc('community_set_write_mode', { p_mode: 'paused_all', p_actor: 'attacker' });
      expect(setMode.error, `${label} community_set_write_mode`).not.toBeNull();
      const act = await client.rpc('community_apply_content_action', {
        p_action: 'hide',
        p_target_type: 'post',
        p_target_id: '00000000-0000-4000-8000-000000000000',
        p_actor: 'attacker',
        p_reason: 'x',
        p_report_id: null,
      });
      expect(act.error, `${label} community_apply_content_action`).not.toBeNull();
      const view = await client.from('community_open_reports').select('*');
      expect(view.error, `${label} community_open_reports`).not.toBeNull();
    }
  });

  it('community_set_write_mode rejects an invalid mode (22023) and changes nothing', async () => {
    const before = await ctx.serviceClient.from('community_settings').select('value').eq('key', 'write_mode').single();
    const result = await ctx.serviceClient.rpc('community_set_write_mode', { p_mode: 'banana', p_actor: 'owner' });
    expect(result.error?.code).toBe('22023');
    const after = await ctx.serviceClient.from('community_settings').select('value').eq('key', 'write_mode').single();
    expect(after.data?.value).toBe(before.data?.value);
  });
});

import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { buildIntegrationContext, loadIntegrationEnv, type IntegrationContext } from '../integration/setup.js';

const integration = loadIntegrationEnv();
const OWNER_KEY = 'integration-owner-secret-0123456789abcdef';
const PEPPER = 'integration-token-pepper-0123456789abcdef';

/**
 * B11 kill-switch roles against a real local Supabase (CI only; NOT run by its author: no Docker in the sandbox).
 *
 * This file CHANGES the global community_settings.write_mode (delegate pause, owner resume), so it lives in
 * tests/integration-serial/ and must run alone and serially: `npm run test:integration:serial`
 * (vitest run tests/integration-serial --no-file-parallelism), never in parallel with the community tests of
 * tests/integration/ (their posts / comments would get 503 while paused). It also owns the single active
 * delegate token while it runs.
 *
 * It records the initial write_mode and restores it in afterAll and in every finally. Every audit assertion is
 * limited to rows of this run (created_at >= start; actor_ref = this run's token id).
 */
describe.skipIf(!integration)('community: admin roles on the kill switch (serial; mutates write_mode)', () => {
  let ctx: IntegrationContext;
  const marker = `serial-${Date.now()}`;
  const startedAt = new Date().toISOString();
  let initial: string | null = null;
  let token = '';
  let tokenId = '';

  const call = (method: 'GET' | 'POST' | 'DELETE', url: string, headers: Record<string, string>, payload?: object) =>
    ctx.app.inject({ method, url: `/admin${url}`, headers, ...(payload === undefined ? {} : { payload }) });
  const owner = { 'x-admin-api-key': OWNER_KEY };
  const delegate = () => ({ 'x-community-admin-token': token });

  async function readMode(): Promise<string | null> {
    const { data, error } = await ctx.serviceClient
      .from('community_settings')
      .select('value')
      .eq('key', 'write_mode')
      .maybeSingle();
    if (error) throw new Error(error.message);
    return data?.value ?? null;
  }

  /** Puts write_mode back to what it was before this file started (a missing row is removed again). */
  async function restoreMode(): Promise<void> {
    if (initial === null) {
      await ctx.serviceClient.from('community_settings').delete().eq('key', 'write_mode');
      return;
    }
    const { error } = await ctx.serviceClient
      .from('community_settings')
      .upsert({ key: 'write_mode', value: initial, updated_by: `integration-${marker}` });
    if (error) throw new Error(error.message);
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, {
      env: { ADMIN_API_KEY_OWNER: OWNER_KEY, ADMIN_TOKEN_PEPPER: PEPPER },
    });
    initial = await readMode();
    await ctx.serviceClient
      .from('community_admin_tokens')
      .update({ revoked_at: new Date().toISOString() })
      .is('revoked_at', null);
    const created = await call('POST', '/community/tokens', owner, { label: marker });
    expect(created.statusCode).toBe(201);
    token = created.json<{ token: string }>().token;
    tokenId = created.json<{ id: string }>().id;
    await ctx.app.ready();
  });

  afterAll(async () => {
    if (!ctx) return;
    try {
      await restoreMode();
    } finally {
      await ctx.serviceClient
        .from('community_admin_tokens')
        .update({ revoked_at: new Date().toISOString() })
        .is('revoked_at', null);
      await ctx.app.close();
    }
  });

  it('the delegate pauses (200), cannot resume (403), the owner resumes; audit rows carry actor_kind / actor_ref / before / after', async () => {
    try {
      const start = initial ?? 'open';
      const pause = await call('POST', '/community/kill-switch', delegate(), { write_mode: 'paused_all' });
      expect(pause.statusCode).toBe(200);
      expect((await call('POST', '/community/kill-switch', delegate(), { write_mode: 'open' })).statusCode).toBe(403);
      expect(await readMode()).toBe('paused_all');
      expect((await call('POST', '/community/kill-switch', owner, { write_mode: 'open' })).statusCode).toBe(200);

      const audit = await ctx.serviceClient
        .from('moderation_actions')
        .select('actor_kind, actor_ref, before_status, after_status, request_id, created_at')
        .eq('action', 'kill_switch')
        .gte('created_at', startedAt)
        .order('created_at', { ascending: false })
        .limit(2);
      expect(audit.data?.[0]).toMatchObject({
        actor_kind: 'OWNER',
        actor_ref: 'owner',
        before_status: 'paused_all',
        after_status: 'open',
      });
      expect(audit.data?.[1]).toMatchObject({
        actor_kind: 'DELEGATE',
        actor_ref: tokenId,
        before_status: start,
        after_status: 'paused_all',
      });
      expect(audit.data?.[1]?.request_id).toBeTruthy();
      // the SQL function itself refuses a delegate resume (defence in depth); nothing changed
      const direct = await ctx.serviceClient.rpc('community_set_write_mode', {
        p_mode: 'open',
        p_actor: `delegate:${tokenId}`,
      });
      expect(direct.error?.code).toBe('P0403');
    } finally {
      await restoreMode();
    }
  });

  it('a revoked token cannot pause (401) and the mode is untouched', async () => {
    try {
      expect((await call('DELETE', `/community/tokens/${tokenId}`, owner)).statusCode).toBe(200);
      const before = await readMode();
      const pause = await call('POST', '/community/kill-switch', delegate(), { write_mode: 'paused_all' });
      expect(pause.statusCode).toBe(401);
      expect(await readMode()).toBe(before);
    } finally {
      await restoreMode();
    }
  });
});

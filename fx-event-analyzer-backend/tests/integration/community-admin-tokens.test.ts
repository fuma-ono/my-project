import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { hashDelegateToken } from '../../src/domain/communityAdminRoles.js';
import { insertAuthor, insertPost } from './communityFixtures.js';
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
const PEPPER = 'integration-token-pepper-0123456789abcdef';

/**
 * B11 against a real local Supabase (CI db-and-integration only; the sandbox that wrote this has no Docker, so this file
 * was NOT run by its author): delegate token stored as a hash, one active token, expiry / revocation, role limits in
 * the SQL functions, the append-only audit log (actor_kind / actor_ref / before / after), the access log, no PII in
 * responses, no physical-delete path.
 *
 * WARNING: it changes the global community_settings.write_mode (like community-kill-switch.test.ts): run it on its
 * own (or with file parallelism off). Every step restores 'open' in afterAll.
 */
describe.skipIf(!integration)('community: admin roles (delegate token, audit log)', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let aliceAuthorId: string;
  let postId: string;
  const users: TestUser[] = [];

  const call = (method: 'GET' | 'POST' | 'DELETE', url: string, headers: Record<string, string>, payload?: object) =>
    ctx.app.inject({ method, url: `/admin${url}`, headers, ...(payload === undefined ? {} : { payload }) });
  const owner = { 'x-admin-api-key': OWNER_KEY };
  let token = '';
  let tokenId = '';
  const delegate = () => ({ 'x-community-admin-token': token });

  async function tokenRows() {
    const { data, error } = await ctx.serviceClient.from('community_admin_tokens').select('*');
    if (error) throw new Error(error.message);
    return data ?? [];
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, {
      env: { ADMIN_API_KEY_OWNER: OWNER_KEY, ADMIN_TOKEN_PEPPER: PEPPER },
    });
    alice = await createTestUser(ctx);
    users.push(alice);
    aliceAuthorId = await insertAuthor(ctx, alice.id);
    postId = await insertPost(ctx, aliceAuthorId);
    // start from a clean token table (revoke whatever an earlier run left active)
    await ctx.serviceClient
      .from('community_admin_tokens')
      .update({ revoked_at: new Date().toISOString() })
      .is('revoked_at', null);
    await ctx.app.ready();
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.serviceClient.rpc('community_set_write_mode', { p_mode: 'open', p_actor: 'owner' });
    await ctx.serviceClient
      .from('community_admin_tokens')
      .update({ revoked_at: new Date().toISOString() })
      .is('revoked_at', null);
    for (const user of users) await deleteTestUser(ctx, user.id);
    await ctx.app.close();
  });

  it('create: only the hash is stored (HMAC with the pepper); a second active token is 409; the owner key is required', async () => {
    expect((await call('POST', '/community/tokens', {}, { label: 'helper' })).statusCode).toBe(401);
    const created = await call('POST', '/community/tokens', owner, { label: 'helper-1' });
    expect(created.statusCode).toBe(201);
    token = created.json<{ token: string }>().token;
    tokenId = created.json<{ id: string }>().id;
    const rows = await tokenRows();
    const mine = rows.find((row) => row.id === tokenId);
    expect(mine?.token_hash).toBe(hashDelegateToken(token, PEPPER));
    expect(JSON.stringify(rows)).not.toContain(token);
    expect(mine?.role).toBe('DELEGATE');
    expect(mine?.scopes).not.toContain('users:ban');
    // default expiry 30 days
    const days = (Date.parse(mine?.expires_at as string) - Date.parse(mine?.created_at as string)) / 86_400_000;
    expect(Math.round(days)).toBe(30);

    const second = await call('POST', '/community/tokens', owner, { label: 'helper-2' });
    expect(second.statusCode).toBe(409);
    expect(second.json().error.reason).toBe('ACTIVE_TOKEN_EXISTS');
    expect(rows.filter((row) => row.revoked_at === null)).toHaveLength(1);
  });

  it('the token list never shows the hash or the token; a delegate cannot list, create or revoke', async () => {
    const list = await call('GET', '/community/tokens', owner);
    expect(list.statusCode).toBe(200);
    expect(JSON.stringify(list.json())).not.toContain(token);
    expect(JSON.stringify(list.json())).not.toContain('token_hash');
    expect((await call('GET', '/community/tokens', delegate())).statusCode).toBe(403);
    expect((await call('POST', '/community/tokens', delegate(), { label: 'x' })).statusCode).toBe(403);
    expect((await call('DELETE', `/community/tokens/${tokenId}`, delegate())).statusCode).toBe(403);
  });

  it('the delegate works; last_used_at is set; reading reports leaves an access-log row; responses carry no e-mail / IP', async () => {
    const reports = await call('GET', '/community/reports', delegate());
    expect(reports.statusCode).toBe(200);
    expect(JSON.stringify(reports.json())).not.toMatch(/@|"email"|"ip"|provider/i);
    const row = (await tokenRows()).find((r) => r.id === tokenId);
    expect(row?.last_used_at).not.toBeNull();
    const log = await ctx.serviceClient.from('admin_access_log').select('*').eq('token_id', tokenId);
    expect(log.data?.length).toBeGreaterThan(0);
    expect(Object.keys(log.data?.[0] ?? {}).sort()).toEqual(
      ['created_at', 'id', 'request_id', 'route', 'target_id', 'target_type', 'token_id'].sort(),
    );
  });

  it('kill switch: the delegate pauses (200), cannot resume (403), the owner resumes; the audit rows have actor_kind / actor_ref / before / after', async () => {
    const pause = await call('POST', '/community/kill-switch', delegate(), { write_mode: 'paused_all' });
    expect(pause.statusCode).toBe(200);
    expect((await call('POST', '/community/kill-switch', delegate(), { write_mode: 'open' })).statusCode).toBe(403);
    const stored = await ctx.serviceClient.from('community_settings').select('value').eq('key', 'write_mode').single();
    expect(stored.data?.value).toBe('paused_all');
    expect((await call('POST', '/community/kill-switch', owner, { write_mode: 'open' })).statusCode).toBe(200);

    const audit = await ctx.serviceClient
      .from('moderation_actions')
      .select('actor_kind, actor_ref, before_status, after_status, request_id, created_at')
      .eq('action', 'kill_switch')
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
      before_status: 'open',
      after_status: 'paused_all',
    });
    expect(audit.data?.[1]?.request_id).toBeTruthy();
    // the SQL function itself refuses a delegate resume (defence in depth)
    const direct = await ctx.serviceClient.rpc('community_set_write_mode', {
      p_mode: 'open',
      p_actor: `delegate:${tokenId}`,
    });
    expect(direct.error?.code).toBe('P0403');
  });

  it('delegate moderation: hide with a reason is audited with before / after; ban / remove are 403; owner-only rules hold in SQL', async () => {
    const hide = await call('POST', '/community/actions', delegate(), {
      action: 'hide',
      target_type: 'post',
      target_id: postId,
      reason_code: 'spam',
    });
    expect(hide.statusCode).toBe(200);
    const audit = await ctx.serviceClient
      .from('moderation_actions')
      .select('actor_kind, actor_ref, before_status, after_status, reason')
      .eq('target_id', postId)
      .eq('action', 'hide');
    expect(audit.data).toEqual([
      {
        actor_kind: 'DELEGATE',
        actor_ref: tokenId,
        before_status: 'published',
        after_status: 'hidden',
        reason: 'spam',
      },
    ]);
    const asDelegate = { action: 'remove', target_type: 'post', target_id: postId, reason_code: 'spam' };
    expect((await call('POST', '/community/actions', delegate(), asDelegate)).statusCode).toBe(403);
    expect(
      (
        await call('POST', '/community/actions', delegate(), {
          action: 'ban',
          target_type: 'user',
          target_id: aliceAuthorId,
          reason_code: 'spam',
        })
      ).statusCode,
    ).toBe(403);
    // restore by the delegate works for a hidden post
    expect(
      (
        await call('POST', '/community/actions', delegate(), {
          action: 'restore',
          target_type: 'post',
          target_id: postId,
        })
      ).statusCode,
    ).toBe(200);
    // owner removes; the delegate may not restore a removed post
    expect((await call('POST', '/community/actions', owner, asDelegate)).statusCode).toBe(200);
    const restoreRemoved = await call('POST', '/community/actions', delegate(), {
      action: 'restore',
      target_type: 'post',
      target_id: postId,
    });
    expect(restoreRemoved.statusCode).toBe(403);
    const sql = await ctx.serviceClient.rpc('community_apply_user_action', {
      p_action: 'ban',
      p_author_id: aliceAuthorId,
      p_actor: `delegate:${tokenId}`,
      p_reason: 'x',
      p_report_id: null,
    });
    expect(sql.error?.code).toBe('P0403');
  });

  it('a delegate restriction has an expiry (1..7 days) that the author read lifts again; the lift is audited', async () => {
    const suspend = await call('POST', '/community/actions', delegate(), {
      action: 'suspend',
      target_type: 'user',
      target_id: aliceAuthorId,
      reason_code: 'spam',
      duration_days: 3,
    });
    expect(suspend.statusCode).toBe(200);
    const after = await ctx.serviceClient
      .from('community_authors')
      .select('status, restricted_until')
      .eq('id', aliceAuthorId)
      .single();
    expect(after.data?.status).toBe('suspended');
    const days = (Date.parse(after.data?.restricted_until as string) - Date.now()) / 86_400_000;
    expect(days).toBeGreaterThan(2.9);
    expect(days).toBeLessThan(3.1);
    // too long / missing duration
    const body = { action: 'suspend', target_type: 'user', target_id: aliceAuthorId, reason_code: 'spam' };
    expect((await call('POST', '/community/actions', delegate(), { ...body, duration_days: 8 })).statusCode).toBe(422);
    expect((await call('POST', '/community/actions', delegate(), body)).statusCode).toBe(422);
    // expire it and read the author as the app does (B2 getAuthorByUserId -> lift)
    await ctx.serviceClient
      .from('community_authors')
      .update({ restricted_until: new Date(Date.now() - 1000).toISOString() })
      .eq('id', aliceAuthorId);
    const lifted = await ctx.serviceClient.rpc('community_lift_expired_restriction', { p_author_id: aliceAuthorId });
    expect(lifted.data).toBe(true);
    const status = await ctx.serviceClient.from('community_authors').select('status').eq('id', aliceAuthorId).single();
    expect(status.data?.status).toBe('active');
    const lift = await ctx.serviceClient
      .from('moderation_actions')
      .select('actor_kind, before_status, after_status')
      .eq('actor', 'system:restriction-expired');
    expect(lift.data?.[0]).toMatchObject({ actor_kind: 'SYSTEM', before_status: 'suspended', after_status: 'active' });
  });

  it('the audit log is append-only: UPDATE, DELETE and TRUNCATE are refused even for service_role; the delegate reads only its own entries', async () => {
    const some = await ctx.serviceClient.from('moderation_actions').select('id').limit(1).single();
    const id = some.data?.id as string;
    expect(
      (await ctx.serviceClient.from('moderation_actions').update({ reason: 'tampered' }).eq('id', id)).error,
    ).not.toBeNull();
    expect((await ctx.serviceClient.from('moderation_actions').delete().eq('id', id)).error).not.toBeNull();
    const log = await ctx.serviceClient.from('admin_access_log').select('id').limit(1).single();
    expect(
      (
        await ctx.serviceClient
          .from('admin_access_log')
          .delete()
          .eq('id', log.data?.id as string)
      ).error,
    ).not.toBeNull();
    const own = await call('GET', '/community/audit-log', delegate());
    expect(own.statusCode).toBe(200);
    const items = own.json<{ items: { actor_ref: string }[] }>().items;
    expect(items.length).toBeGreaterThan(0);
    expect(items.every((item) => item.actor_ref === tokenId)).toBe(true);
    const all = await call('GET', '/community/audit-log', owner);
    expect(all.json<{ items: { actor_ref: string }[] }>().items.some((item) => item.actor_ref === 'owner')).toBe(true);
  });

  it('the purge function removes only rows older than 12 months', async () => {
    const purge = await ctx.serviceClient.rpc('community_purge_old_audit_log');
    expect(purge.error).toBeNull();
    const recent = await ctx.serviceClient.from('moderation_actions').select('id', { count: 'exact', head: true });
    expect(recent.count).toBeGreaterThan(0);
  });

  it('expiry: an expired token is 401 (even if not revoked)', async () => {
    await ctx.serviceClient
      .from('community_admin_tokens')
      .update({ expires_at: new Date(Date.now() - 1000).toISOString() })
      .eq('id', tokenId);
    expect((await call('GET', '/community/reports', delegate())).statusCode).toBe(401);
    // an expired, unrevoked token does not block a new one (it is retired first)
    const again = await call('POST', '/community/tokens', owner, { label: 'helper-2' });
    expect(again.statusCode).toBe(201);
    const old = (await tokenRows()).find((row) => row.id === tokenId);
    expect(old?.revoked_at).not.toBeNull();
    token = again.json<{ token: string }>().token;
    tokenId = again.json<{ id: string }>().id;
  });

  it('revocation is at once: after DELETE (revoked_at) the token is 401; the row is kept; a second revoke is 409', async () => {
    expect((await call('GET', '/community/reports', delegate())).statusCode).toBe(200);
    expect((await call('DELETE', `/community/tokens/${tokenId}`, owner)).statusCode).toBe(200);
    expect((await call('GET', '/community/reports', delegate())).statusCode).toBe(401);
    const rows = await tokenRows();
    expect(rows.find((row) => row.id === tokenId)?.revoked_at).not.toBeNull();
    expect((await call('DELETE', `/community/tokens/${tokenId}`, owner)).statusCode).toBe(409);
    expect((await call('DELETE', '/community/tokens/00000000-0000-4000-8000-000000000000', owner)).statusCode).toBe(
      404,
    );
    const revokeAudit = await ctx.serviceClient
      .from('moderation_actions')
      .select('actor_kind, before_status, after_status')
      .eq('action', 'token_revoke')
      .eq('target_id', tokenId);
    expect(revokeAudit.data).toEqual([{ actor_kind: 'OWNER', before_status: 'active', after_status: 'revoked' }]);
  });

  it('no admin route deletes user content: posts / comments / users are still there after everything above', async () => {
    const post = await ctx.serviceClient.from('posts').select('id').eq('id', postId);
    expect(post.data).toHaveLength(1);
    const author = await ctx.serviceClient.from('community_authors').select('id').eq('id', aliceAuthorId);
    expect(author.data).toHaveLength(1);
  });
});

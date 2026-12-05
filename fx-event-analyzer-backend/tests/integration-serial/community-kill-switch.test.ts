import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { insertAuthor, insertPost } from '../integration/communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from '../integration/setup.js';

const integration = loadIntegrationEnv();
const MARKER = `ks-${randomUUID().slice(0, 8)}`;
const OWNER_KEY = 'integration-owner-secret-0123456789abcdef';

/**
 * Kill switch against a real local Supabase (CI db-and-integration only).
 * K-4 (admin works while paused), K-5 (the stopped state survives a new app instance: it is in the DB),
 * K-6 (an unreadable / missing / invalid setting stops ONLY post.create / post.edit / comment.create), K-9 (the change is recorded).
 *
 * SERIAL ONLY. community_settings.write_mode is one global row: while this file runs, community writes of OTHER
 * integration files would get 503. So this file lives OUTSIDE tests/integration/ (the general glob never sees it) and
 * must run in its own CI step, after the general integration step:
 *   general:      npx vitest run tests/integration --testTimeout=30000 --hookTimeout=60000        (unchanged)
 *   kill switch:  npm run test:integration:serial     (= vitest run tests/integration-serial --no-file-parallelism ...)
 * Both steps need the same SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY / SUPABASE_ANON_KEY env. Without them the file is skipped.
 * The value found at the start is restored in afterAll and in every test's finally, also when a test fails.
 * MARKER (unique per run) tags the posts and the updated_by value this file writes.
 */
describe.skipIf(!integration)('community: kill switch (write_mode in community_settings)', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let aliceAuthorId: string;
  let postId: string;
  let originalValue: string | null = null;

  const buildContext = () => buildIntegrationContext(integration!, { env: { ADMIN_API_KEY_OWNER: OWNER_KEY } });

  const user = (
    c: IntegrationContext,
    method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
    url: string,
    payload?: object,
  ) =>
    c.app.inject({
      method,
      url: `/api/v1${url}`,
      headers: { authorization: `Bearer ${alice.accessToken}` },
      ...(payload === undefined ? {} : { payload }),
    });

  const admin = (c: IntegrationContext, method: 'GET' | 'POST', url: string, payload?: object) =>
    c.app.inject({
      method,
      url: `/admin${url}`,
      headers: { 'x-admin-api-key': OWNER_KEY },
      ...(payload === undefined ? {} : { payload }),
    });

  async function setStored(value: string | null): Promise<void> {
    if (value === null) {
      const { error } = await ctx.serviceClient.from('community_settings').delete().eq('key', 'write_mode');
      if (error) throw new Error(error.message);
      return;
    }
    const { error } = await ctx.serviceClient
      .from('community_settings')
      .upsert({ key: 'write_mode', value, updated_by: MARKER });
    if (error) throw new Error(error.message);
  }

  const newPostBody = () => ({ title: `${MARKER} ${Date.now()}`, body: '本文' });

  beforeAll(async () => {
    ctx = buildContext();
    alice = await createTestUser(ctx);
    expect((await user(ctx, 'POST', '/community/terms/accept', { version: 1 })).statusCode).toBe(200);
    aliceAuthorId = (await user(ctx, 'GET', '/community/me')).json<{ id: string }>().id;
    const before = await ctx.serviceClient
      .from('community_settings')
      .select('value')
      .eq('key', 'write_mode')
      .maybeSingle();
    originalValue = before.data?.value ?? null;
    await setStored('open');
    // a post to react / comment on, inserted directly. It belongs to ANOTHER author: the cooldown (60 s) and the daily
    // limit are computed from the posts table, so a post inserted directly for alice would make alice's first API post
    // (the 'writes work' test) fail with 429 COOLDOWN (seen in CI on W4b).
    const other = await createTestUser(ctx);
    postId = await insertPost(ctx, await insertAuthor(ctx, other.id));
    await ctx.app.ready();
  });

  afterAll(async () => {
    if (!ctx) return;
    await setStored(originalValue ?? 'open');
    await ctx.app.close();
  });

  it('starts open (B1 initial row) and writes work', async () => {
    const response = await user(ctx, 'POST', '/community/posts', newPostBody());
    expect(response.statusCode).toBe(201);
  });

  it('K-4 / K-9: the owner stops writes through /admin; the change is recorded; reading and other writes still work', async () => {
    try {
      const stop = await admin(ctx, 'POST', '/community/kill-switch', { write_mode: 'paused_all' });
      expect(stop.statusCode).toBe(200);
      expect(stop.json()).toMatchObject({ write_mode: 'paused_all', previous_write_mode: 'open' });

      const blocked = await user(ctx, 'POST', '/community/posts', newPostBody());
      expect(blocked.statusCode).toBe(503);
      expect(blocked.json().error).toMatchObject({ reason: 'WRITES_PAUSED', write_mode: 'paused_all' });

      // never stopped
      expect((await user(ctx, 'GET', '/community/posts')).statusCode).toBe(200);
      expect((await user(ctx, 'PUT', `/community/posts/${postId}/like`)).statusCode).toBe(200);
      expect((await user(ctx, 'PUT', `/community/posts/${postId}/save`)).statusCode).toBe(200);
      expect((await user(ctx, 'GET', '/community/me/access')).json()).toMatchObject({
        can_post: false,
        can_comment: false,
        reason: 'WRITES_PAUSED',
        write_mode: 'paused_all',
      });
      // admin works while paused (K-4)
      expect((await admin(ctx, 'GET', '/community/reports')).statusCode).toBe(200);

      const { data, error } = await ctx.serviceClient
        .from('moderation_actions')
        .select('action, target_type, target_id, reason, actor')
        .eq('action', 'kill_switch')
        .order('created_at', { ascending: false })
        .limit(1);
      expect(error).toBeNull();
      expect(data?.[0]).toMatchObject({
        action: 'kill_switch',
        target_type: 'setting',
        target_id: null,
        reason: 'write_mode: open -> paused_all',
        actor: 'owner',
      });
      const row = await ctx.serviceClient
        .from('community_settings')
        .select('value, updated_by')
        .eq('key', 'write_mode')
        .single();
      expect(row.data).toMatchObject({ value: 'paused_all', updated_by: 'owner' });

      // delete my own post while paused: allowed
      const own = await insertPost(ctx, aliceAuthorId);
      expect((await user(ctx, 'DELETE', `/community/posts/${own}`)).statusCode).toBe(204);
    } finally {
      await setStored(originalValue ?? 'open');
    }
  });

  it('K-5: a brand new app instance (restart / redeploy) still sees the stopped state', async () => {
    try {
      expect((await admin(ctx, 'POST', '/community/kill-switch', { write_mode: 'paused_posts' })).statusCode).toBe(200);
      const restarted = buildContext();
      await restarted.app.ready();
      try {
        const post = await user(restarted, 'POST', '/community/posts', newPostBody());
        expect(post.statusCode).toBe(503);
        expect(post.json().error.reason).toBe('WRITES_PAUSED');
        expect((await admin(restarted, 'GET', '/community/kill-switch')).json()).toMatchObject({
          state: 'ok',
          write_mode: 'paused_posts',
        });
      } finally {
        await restarted.app.close();
      }
    } finally {
      await setStored(originalValue ?? 'open');
    }
  });

  it('K-6: a missing row / an invalid value stops only the three operations; the operator can repair it', async () => {
    try {
      for (const stored of [null, 'banana']) {
        await setStored(stored);
        const fresh = buildContext(); // no cache
        await fresh.app.ready();
        try {
          const post = await user(fresh, 'POST', '/community/posts', newPostBody());
          expect(post.statusCode, String(stored)).toBe(503);
          expect(post.json().error.reason).toBe('WRITE_MODE_UNAVAILABLE');
          expect((await user(fresh, 'PATCH', `/community/posts/${postId}`, { body: 'x' })).statusCode).toBe(503);
          expect((await user(fresh, 'POST', `/community/posts/${postId}/comments`, { body: 'c' })).statusCode).toBe(
            503,
          );
          expect((await user(fresh, 'GET', '/community/posts')).statusCode).toBe(200);
          expect((await user(fresh, 'PUT', `/community/posts/${postId}/like`)).statusCode).toBe(200);
          expect((await admin(fresh, 'GET', '/community/kill-switch')).json().state).toBe('unavailable');
          // repair through the operator route (creates the row when missing)
          expect((await admin(fresh, 'POST', '/community/kill-switch', { write_mode: 'open' })).statusCode).toBe(200);
          expect((await user(fresh, 'GET', '/community/me/access')).json()).toMatchObject({ can_post: true });
        } finally {
          await fresh.app.close();
        }
      }
    } finally {
      await setStored(originalValue ?? 'open');
    }
  });

  it('K-8: open again, writes pass at once on the instance that handled the resume', async () => {
    await admin(ctx, 'POST', '/community/kill-switch', { write_mode: 'paused_all' });
    expect((await user(ctx, 'POST', `/community/posts/${postId}/comments`, { body: 'c' })).statusCode).toBe(503);
    await admin(ctx, 'POST', '/community/kill-switch', { write_mode: 'open' });
    expect((await user(ctx, 'POST', `/community/posts/${postId}/comments`, { body: 'c' })).statusCode).toBe(201);
  });
});

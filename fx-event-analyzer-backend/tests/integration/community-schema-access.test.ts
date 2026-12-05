import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { COMMUNITY_TABLES, clientsFor, insertAuthor, insertPost } from './communityFixtures.js';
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
 * コミュニティの 18 テーブルの直接参照の禁止 (migration 20261202000001_community_core.sql、B1):
 * anon / authenticated は Supabase に直接つないで読み書きできない(権限が無い = 42501)。
 * service_role(Backend)は読み書きできる。speech-events-access.test.ts と同じ型。
 */
describe.skipIf(!integration)('community tables: no client access, service_role works', () => {
  let ctx: IntegrationContext;
  let user: TestUser;
  let authorId: string;
  let postId: string;

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    user = await createTestUser(ctx);
    authorId = await insertAuthor(ctx, user.id);
    postId = await insertPost(ctx, authorId);
  });

  afterAll(async () => {
    if (!ctx) return;
    if (user) await deleteTestUser(ctx, user.id);
    await ctx.app.close();
  });

  it('has exactly the 18 tables and no mutes table', async () => {
    expect(COMMUNITY_TABLES).toHaveLength(18);
    for (const table of COMMUNITY_TABLES) {
      // HEAD ではなく GET で確認する(postgrest-js は HEAD の失敗を error: null として返すため、表が無くても通ってしまう)。
      const result = await ctx.serviceClient.from(table).select('*').limit(1);
      expect(result.error, table).toBeNull();
      expect(Array.isArray(result.data), table).toBe(true);
    }
    // 存在しないテーブルの確認は、HEAD ではなく GET で行う。postgrest-js は HEAD の失敗を error: null
    // (status 204) として返すため、head: true だと「テーブルが無い」ことを検出できない。
    const mutes = await ctx.serviceClient.from('mutes').select('*').limit(1);
    expect(mutes.error).not.toBeNull();
    expect(mutes.data).toBeNull();
  });

  it('service_role reads and writes (select / update)', async () => {
    const read = await ctx.serviceClient.from('posts').select('id, title').eq('id', postId).single();
    expect(read.error).toBeNull();
    expect(read.data?.id).toBe(postId);
    const update = await ctx.serviceClient.from('posts').update({ title: '更新' }).eq('id', postId);
    expect(update.error).toBeNull();
  });

  it('community_settings has the initial write_mode = open row', async () => {
    const result = await ctx.serviceClient.from('community_settings').select('value').eq('key', 'write_mode').single();
    expect(result.error).toBeNull();
    expect(result.data?.value).toBe('open');
  });

  it('anon / authenticated get a permission error (42501) on SELECT for every table, never rows', async () => {
    for (const table of COMMUNITY_TABLES) {
      for (const { label, client } of clientsFor(ctx, user)) {
        const result = await client.from(table).select('*').limit(1);
        const detail = `${table} / ${label}: ${JSON.stringify(result)}`;
        expect(result.error?.code, detail).toBe('42501');
        expect(result.data, detail).toBeNull();
      }
    }
  });

  it('anon / authenticated cannot INSERT, UPDATE or DELETE', async () => {
    for (const { label, client } of clientsFor(ctx, user)) {
      const insert = await client
        .from('posts')
        .insert({ author_id: authorId, kind: 'ANALYSIS', title: 'x', body: 'x' });
      expect(insert.error?.code, `insert ${label}`).toBe('42501');
      const update = await client.from('posts').update({ title: 'x' }).eq('id', postId);
      expect(update.error?.code, `update ${label}`).toBe('42501');
      const del = await client.from('posts').delete().eq('id', postId);
      expect(del.error?.code, `delete ${label}`).toBe('42501');
    }
  });

  it('anon / authenticated cannot call the community functions (42501)', async () => {
    for (const { label, client } of clientsFor(ctx, user)) {
      const like = await client.rpc('community_like_post', { p_post_id: postId, p_user_id: user.id });
      expect(like.error?.code, `like ${label}`).toBe('42501');
    }
  });
});

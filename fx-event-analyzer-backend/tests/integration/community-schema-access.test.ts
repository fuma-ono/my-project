import { spawnSync } from 'node:child_process';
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

/**
 * 0006 の trigger 関数 3 つ(g2_dev_migration_plan 12 章の B 案)と、全 community_ 関数の EXECUTE 権限。
 * has_function_privilege はカタログの検査なので rpc より確実。接続方式は community-erase-b11-coexistence.test.ts と同じ
 * (psql + COMMUNITY_TEST_DB_URL、未設定で SUPABASE_URL が localhost のときは supabase start の既定)。条件が欠けると skip
 * (CI では skip 検出が必須ファイルの skip を失敗にする)。作成時は DB が無く実行していない。
 */
function resolveDbUrl(): string | null {
  if (process.env.COMMUNITY_TEST_DB_URL) return process.env.COMMUNITY_TEST_DB_URL;
  const url = process.env.SUPABASE_URL ?? '';
  if (/^https?:\/\/(127\.0\.0\.1|localhost)[:/]/.test(url)) {
    return 'postgresql://postgres:postgres@127.0.0.1:54322/postgres';
  }
  return null;
}
const dbUrl = resolveDbUrl();
const hasPsql = spawnSync('psql', ['--version']).status === 0;
const privEnabled = integration !== null && dbUrl !== null && hasPsql;

function psql(sql: string): { ok: boolean; out: string; err: string } {
  const r = spawnSync('psql', [dbUrl!, '-v', 'ON_ERROR_STOP=1', '-X', '-At', '-c', sql], { encoding: 'utf8' });
  return { ok: r.status === 0, out: r.stdout.trim(), err: r.stderr };
}

const TRIGGER_FUNCTIONS_0006 = [
  'community_moderation_actor_defaults',
  'community_moderation_actions_append_only',
  'community_admin_access_log_append_only',
] as const;

describe.skipIf(!privEnabled)(
  'community functions: EXECUTE is closed to anon / authenticated (0006 trigger functions too)',
  () => {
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

    it('the three 0006 trigger functions exist, return trigger, and anon / authenticated have no EXECUTE', () => {
      const list = TRIGGER_FUNCTIONS_0006.map((n) => `'${n}'`).join(', ');
      const r = psql(
        `select p.proname, p.prorettype::regtype::text, has_function_privilege('anon', p.oid, 'EXECUTE'), ` +
          `has_function_privilege('authenticated', p.oid, 'EXECUTE') from pg_proc p ` +
          `where p.pronamespace = 'public'::regnamespace and p.proname in (${list}) order by p.proname`,
      );
      expect(r.ok, r.err).toBe(true);
      const rows = r.out.split(String.fromCharCode(10)).filter((l) => l.trim() !== '');
      expect(rows).toHaveLength(3);
      for (const row of rows) {
        const [name, ret, anon, auth] = row.split('|');
        expect(ret, name).toBe('trigger');
        expect(anon, `${name} anon`).toBe('f');
        expect(auth, `${name} authenticated`).toBe('f');
      }
    });

    it('no community_ function in public is executable by anon or authenticated (includes the erase / guard functions)', () => {
      const r = psql(
        `select p.oid::regprocedure::text from pg_proc p where p.pronamespace = 'public'::regnamespace ` +
          `and p.proname like 'community_%' and (has_function_privilege('anon', p.oid, 'EXECUTE') ` +
          `or has_function_privilege('authenticated', p.oid, 'EXECUTE')) order by 1`,
      );
      expect(r.ok, r.err).toBe(true);
      expect(r.out, 'community_ functions executable by anon / authenticated').toBe('');
      const total = psql(
        `select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'community_%'`,
      );
      expect(Number(total.out)).toBeGreaterThanOrEqual(20);
      const erase = psql(
        `select has_function_privilege('service_role', 'community_erase_user(uuid, text)', 'EXECUTE')`,
      );
      expect(erase.out).toBe('f');
    });

    it('anon / authenticated cannot call the three trigger functions through rpc (never succeeds)', async () => {
      for (const { label, client } of clientsFor(ctx, user)) {
        for (const name of TRIGGER_FUNCTIONS_0006) {
          const result = await client.rpc(name);
          const detail = `${name} / ${label}: ${JSON.stringify(result)}`;
          expect(result.error, detail).not.toBeNull();
          // 42501(権限なし)が期待。PostgREST が trigger 関数を公開しない場合は PGRST202 などになりうるので、成功しないことを確認する。
          expect(result.status, detail).toBeGreaterThanOrEqual(400);
          console.log(`rpc ${name} ${label}: status=${result.status} code=${result.error?.code}`);
        }
      }
    });
  },
);

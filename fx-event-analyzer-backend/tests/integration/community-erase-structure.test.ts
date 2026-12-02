import { spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { USDJPY_FX_PAIR_ID, insertAuthor, insertEvent, insertPost } from './communityFixtures.js';
import { buildIntegrationContext, createTestUser, loadIntegrationEnv, type IntegrationContext } from './setup.js';

/**
 * B7a(構造だけ): community_erase_user の 3 モードの行の変化・trigger の例外の限定・EXECUTE が誰にもないこと。
 * 関数は誰にも EXECUTE を付与していないので、権限のあるロール(owner = postgres)で psql から直接呼ぶ。
 * 実行の条件(どれか欠けると skip。ローカルでは skip): Supabase の環境変数 + psql + owner の接続文字列。
 *   COMMUNITY_TEST_DB_URL(未設定で SUPABASE_URL が localhost のときは supabase start の既定の postgres 接続を使う)
 * テスト用の利用者・作者・投稿は削除しない(CI の使い捨ての DB 前提。連鎖削除は B7b の範囲)。
 */
const integration = loadIntegrationEnv();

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
const enabled = integration !== null && dbUrl !== null && hasPsql;

const TOMBSTONE = '00000000-0000-4000-8000-000000000b7a';
const RESTRICT_VIOLATION_MESSAGE = 'append-only';

interface PsqlResult {
  ok: boolean;
  out: string;
  err: string;
}
function psql(sql: string): PsqlResult {
  const r = spawnSync('psql', [dbUrl!, '-v', 'ON_ERROR_STOP=1', '-X', '-At', '-c', sql], { encoding: 'utf8' });
  return { ok: r.status === 0, out: r.stdout.trim(), err: r.stderr };
}
function erase(userId: string, mode: string): PsqlResult {
  return psql(`select community_erase_user('${userId}', '${mode}')`);
}

describe.skipIf(!enabled)('community: erase function structure (B7a)', () => {
  let ctx: IntegrationContext;
  let eventId: string;

  interface Scenario {
    userId: string;
    authorId: string;
    postId: string;
    commentId: string;
    otherPostId: string;
    voteId: string;
  }

  async function ok<T extends { error: { message: string } | null }>(promise: PromiseLike<T>): Promise<T> {
    const result = await promise;
    if (result.error) throw new Error(result.error.message);
    return result;
  }

  /** 利用者 A(予想つきの投稿・他人の投稿へのコメント・いいね・保存・ブロック・投票)と、他の利用者 B の投稿。 */
  async function scenario(): Promise<Scenario> {
    const a = await createTestUser(ctx);
    const b = await createTestUser(ctx);
    const authorId = await insertAuthor(ctx, a.id);
    const otherAuthorId = await insertAuthor(ctx, b.id);
    const sharedEvent = await insertEvent(ctx);
    const postId = await insertPost(ctx, authorId, {
      kind: 'PREDICTION',
      title: 'タイトル A',
      body: '本文 A',
      fx_pair_id: USDJPY_FX_PAIR_ID,
      event_id: sharedEvent,
    });
    await ok(
      ctx.serviceClient.from('post_predictions').insert({
        post_id: postId,
        author_id: authorId,
        event_id: sharedEvent,
        fx_pair_id: USDJPY_FX_PAIR_ID,
        window_minutes: 30,
        direction: 'UP',
      }),
    );
    await ok(ctx.serviceClient.from('post_revisions').insert({ post_id: postId, title: '旧タイトル', body: '旧本文' }));
    const otherPostId = await insertPost(ctx, otherAuthorId, { title: 'タイトル B', body: '本文 B' });
    const comment = await ok(
      ctx.serviceClient
        .from('comments')
        .insert({ post_id: otherPostId, author_id: authorId, body: 'コメント A' })
        .select('id')
        .single(),
    );
    await ok(ctx.serviceClient.rpc('community_adjust_comment_count', { p_post_id: otherPostId, p_delta: 1 }));
    await ok(ctx.serviceClient.rpc('community_like_post', { p_post_id: otherPostId, p_user_id: a.id }));
    await ok(ctx.serviceClient.rpc('community_save_post', { p_post_id: otherPostId, p_user_id: a.id }));
    await ok(ctx.serviceClient.from('blocks').insert({ blocker_id: a.id, blocked_id: b.id }));

    const pollId = randomUUID();
    const optionId = randomUUID();
    const voteId = randomUUID();
    await ok(
      ctx.serviceClient.from('polls').insert({
        id: pollId,
        question: '次の発表後は?',
        status: 'open',
        opens_at: '2099-01-01T00:00:00Z',
        closes_at: '2099-01-02T00:00:00Z',
      }),
    );
    await ok(ctx.serviceClient.from('poll_options').insert({ id: optionId, poll_id: pollId, label: 'A', position: 0 }));
    await ok(
      ctx.serviceClient
        .from('poll_votes')
        .insert({ id: voteId, poll_id: pollId, voter_id: authorId, option_id: optionId }),
    );
    return {
      userId: a.id,
      authorId,
      postId,
      commentId: (comment.data as { id: string }).id,
      otherPostId,
      voteId,
    };
  }

  async function count(table: string, column: string, value: string): Promise<number> {
    const r = await ctx.serviceClient.from(table).select('*', { count: 'exact', head: true }).eq(column, value);
    if (r.error) throw new Error(r.error.message);
    return r.count ?? 0;
  }

  async function oldIdentityGone(s: Scenario): Promise<void> {
    expect(await count('community_authors', 'user_id', s.userId)).toBe(0);
    expect(await count('community_authors', 'id', s.authorId)).toBe(0);
    expect(await count('likes', 'user_id', s.userId)).toBe(0);
    expect(await count('saves', 'user_id', s.userId)).toBe(0);
    expect(await count('blocks', 'blocker_id', s.userId)).toBe(0);
    const other = await ctx.serviceClient
      .from('posts')
      .select('like_count, save_count, comment_count')
      .eq('id', s.otherPostId)
      .single();
    expect(other.data).toMatchObject({ like_count: 0, save_count: 0 });
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    eventId = await insertEvent(ctx);
    expect(eventId).toBeTruthy();
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('has the tombstone row and grants EXECUTE to no role (service_role and anon get 42501)', async () => {
    const tomb = await ctx.serviceClient
      .from('community_authors')
      .select('id, user_id, handle')
      .eq('id', TOMBSTONE)
      .single();
    expect(tomb.data).toEqual({ id: TOMBSTONE, user_id: null, handle: null });
    const viaService = await ctx.serviceClient.rpc('community_erase_user', {
      p_user_id: randomUUID(),
      p_mode: 'DELETE_ALL',
    });
    expect(viaService.error?.code).toBe('42501');
    const priv = psql(
      `select has_function_privilege('service_role', 'community_erase_user(uuid, text)', 'execute'), has_function_privilege('anon', 'community_erase_user(uuid, text)', 'execute'), has_function_privilege('authenticated', 'community_erase_user(uuid, text)', 'execute')`,
    );
    expect(priv.out).toBe('f|f|f');
  });

  it('rejects a missing or unknown mode (there is no default)', () => {
    expect(erase(randomUUID(), 'NOT_A_MODE').err).toContain('unknown erase mode');
    expect(psql(`select community_erase_user('${randomUUID()}', null)`).err).toContain('unknown erase mode');
  });

  it('DELETE_ALL removes posts, predictions, comments, votes and the author row; counters are recomputed', async () => {
    const s = await scenario();
    const r = erase(s.userId, 'DELETE_ALL');
    expect(r.ok, r.err).toBe(true);
    expect(await count('posts', 'id', s.postId)).toBe(0);
    expect(await count('post_predictions', 'post_id', s.postId)).toBe(0);
    expect(await count('post_revisions', 'post_id', s.postId)).toBe(0);
    expect(await count('comments', 'id', s.commentId)).toBe(0);
    expect(await count('poll_votes', 'id', s.voteId)).toBe(0);
    await oldIdentityGone(s);
    const other = await ctx.serviceClient.from('posts').select('comment_count').eq('id', s.otherPostId).single();
    expect(other.data).toEqual({ comment_count: 0 });
    expect(erase(s.userId, 'DELETE_ALL').ok).toBe(true); // 冪等
  });

  it('KEEP_ANONYMOUS keeps text and prediction under the tombstone and detaches the voter', async () => {
    const s = await scenario();
    const r = erase(s.userId, 'KEEP_ANONYMOUS');
    expect(r.ok, r.err).toBe(true);
    const post = await ctx.serviceClient
      .from('posts')
      .select('author_id, title, body, status')
      .eq('id', s.postId)
      .single();
    expect(post.data).toEqual({ author_id: TOMBSTONE, title: 'タイトル A', body: '本文 A', status: 'published' });
    const prediction = await ctx.serviceClient
      .from('post_predictions')
      .select('author_id, direction, window_minutes')
      .eq('post_id', s.postId)
      .single();
    expect(prediction.data).toEqual({ author_id: TOMBSTONE, direction: 'UP', window_minutes: 30 });
    const comment = await ctx.serviceClient.from('comments').select('author_id, body').eq('id', s.commentId).single();
    expect(comment.data).toEqual({ author_id: TOMBSTONE, body: 'コメント A' });
    const vote = await ctx.serviceClient.from('poll_votes').select('voter_id').eq('id', s.voteId).single();
    expect(vote.data).toEqual({ voter_id: null });
    expect(await count('post_revisions', 'post_id', s.postId)).toBe(1);
    await oldIdentityGone(s);
  });

  it('DELETE_BODY_KEEP_PREDICTION blanks text, deletes revisions, keeps the prediction under the tombstone', async () => {
    const s = await scenario();
    const r = erase(s.userId, 'DELETE_BODY_KEEP_PREDICTION');
    expect(r.ok, r.err).toBe(true);
    const post = await ctx.serviceClient
      .from('posts')
      .select('author_id, title, body, status')
      .eq('id', s.postId)
      .single();
    expect(post.data).toEqual({ author_id: TOMBSTONE, title: '', body: '', status: 'deleted_by_author' });
    const prediction = await ctx.serviceClient
      .from('post_predictions')
      .select('author_id, direction')
      .eq('post_id', s.postId)
      .single();
    expect(prediction.data).toEqual({ author_id: TOMBSTONE, direction: 'UP' });
    const comment = await ctx.serviceClient
      .from('comments')
      .select('author_id, body, status')
      .eq('id', s.commentId)
      .single();
    expect(comment.data).toEqual({ author_id: TOMBSTONE, body: '', status: 'deleted_by_author' });
    expect(await count('post_revisions', 'post_id', s.postId)).toBe(0);
    const vote = await ctx.serviceClient.from('poll_votes').select('voter_id').eq('id', s.voteId).single();
    expect(vote.data).toEqual({ voter_id: null });
    await oldIdentityGone(s);
  });

  it('lets several erased users keep the same prediction key under the tombstone (partial unique index)', async () => {
    const sharedEvent = await insertEvent(ctx);
    for (let i = 0; i < 2; i += 1) {
      const user = await createTestUser(ctx);
      const authorId = await insertAuthor(ctx, user.id);
      const postId = await insertPost(ctx, authorId, {
        kind: 'PREDICTION',
        fx_pair_id: USDJPY_FX_PAIR_ID,
        event_id: sharedEvent,
      });
      await ok(
        ctx.serviceClient.from('post_predictions').insert({
          post_id: postId,
          author_id: authorId,
          event_id: sharedEvent,
          fx_pair_id: USDJPY_FX_PAIR_ID,
          window_minutes: 15,
          direction: 'DOWN',
        }),
      );
      const r = erase(user.id, 'KEEP_ANONYMOUS');
      expect(r.ok, r.err).toBe(true);
    }
    expect(await count('post_predictions', 'event_id', sharedEvent)).toBe(2);
  });

  it('limits the trigger exception: the flag alone allows nothing outside the erase function', async () => {
    const s = await scenario();
    // フラグなし: どの操作も従来どおり拒否。
    expect(psql(`delete from post_predictions where post_id = '${s.postId}'`).err).toContain(
      RESTRICT_VIOLATION_MESSAGE,
    );
    expect(psql(`update post_predictions set author_id = '${TOMBSTONE}' where post_id = '${s.postId}'`).err).toContain(
      RESTRICT_VIOLATION_MESSAGE,
    );
    // フラグあり: 墓標への付け替え以外の UPDATE(他の列の変更・別の作者への変更)は拒否。
    const flagged = (stmt: string): PsqlResult =>
      psql(`begin; select set_config('community.erasure', 'on', true); ${stmt}; rollback`);
    expect(flagged(`update post_predictions set direction = 'DOWN' where post_id = '${s.postId}'`).err).toContain(
      RESTRICT_VIOLATION_MESSAGE,
    );
    expect(
      flagged(
        `update post_predictions set author_id = '${TOMBSTONE}', window_minutes = 60 where post_id = '${s.postId}'`,
      ).err,
    ).toContain(RESTRICT_VIOLATION_MESSAGE);
    expect(
      flagged(`update poll_votes set option_id = option_id, voter_id = '${s.authorId}' where id = '${s.voteId}'`).err,
    ).toContain(RESTRICT_VIOLATION_MESSAGE);
    // フラグの値が 'on' 以外なら拒否。
    expect(
      psql(
        `begin; select set_config('community.erasure', 'off', true); delete from post_predictions where post_id = '${s.postId}'; rollback`,
      ).err,
    ).toContain(RESTRICT_VIOLATION_MESSAGE);
    // erase 関数が終わった後はフラグが残らない(同じトランザクション内でも拒否)。
    const after = psql(
      `begin; select community_erase_user('${randomUUID()}', 'DELETE_ALL'); delete from post_predictions where post_id = '${s.postId}'; rollback`,
    );
    expect(after.err).toContain(RESTRICT_VIOLATION_MESSAGE);
    expect(await count('post_predictions', 'post_id', s.postId)).toBe(1);
  });
});

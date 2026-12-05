import { spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { USDJPY_FX_PAIR_ID, insertAuthor, insertEvent, insertPost } from './communityFixtures.js';
import { buildIntegrationContext, createTestUser, loadIntegrationEnv, type IntegrationContext } from './setup.js';

/**
 * B7a(community_erase_user・community.erasure)と B11(moderation_actions / admin_access_log の追記専用 trigger・
 * community.audit_purge・監査の関数)の共存。計画は b7a_b11_trigger_coexistence_plan.txt(ケース A1〜A8)。
 *
 * 実行の条件(どれか欠けると skip。ローカルでは skip): Supabase の環境変数 + psql + owner の接続文字列。
 * B7a の community-erase-structure.test.ts と同じ接続方式: COMMUNITY_TEST_DB_URL(未設定で SUPABASE_URL が localhost のときは
 * supabase start の既定の postgres 接続)。erase 関数は誰にも EXECUTE を付与していないので、owner の psql から直接呼ぶ。
 *
 * このファイルは作成時に実行されていない(作成した環境に DB が無い)。CI の db-and-integration でだけ実行できる。
 * 使い捨ての DB 前提: テスト用の利用者・投稿は削除しない(A6 は profiles を直接削除する)。A5 は 12 か月超の監査行をすべて消す purge を呼ぶ。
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
const APPEND_ONLY = 'append-only';
const MODES = ['DELETE_ALL', 'KEEP_ANONYMOUS', 'DELETE_BODY_KEEP_PREDICTION'] as const;
const DAY_MS = 24 * 60 * 60 * 1000;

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

describe.skipIf(!enabled)('community: B7a erase x B11 append-only triggers coexist', () => {
  let ctx: IntegrationContext;
  let eventId: string;

  interface Scenario {
    userId: string;
    otherUserId: string;
    authorId: string;
    postId: string;
    commentId: string;
    otherPostId: string;
    voteId: string;
    reportByUserId: string; // 利用者 A が B の投稿を通報
    reportAboutUserId: string; // 利用者 B が A の投稿を通報
    actionOnPostId: string;
    actionOnUserId: string;
    actionOnCommentId: string;
    actionByReportId: string; // report_id が reportByUserId の行
    noticeId: string;
  }

  async function ok<T extends { error: { message: string } | null }>(promise: PromiseLike<T>): Promise<T> {
    const result = await promise;
    if (result.error) throw new Error(result.error.message);
    return result;
  }

  async function insertId(table: string, row: Record<string, unknown>): Promise<string> {
    const r = await ok(ctx.serviceClient.from(table).insert(row).select('id').single());
    return (r.data as { id: string }).id;
  }

  /** 利用者 A(予想つき投稿・B の投稿へのコメント・投票)と B の投稿。A に関わる通報・監査行・通知を足す。 */
  async function scenario(): Promise<Scenario> {
    const a = await createTestUser(ctx);
    const b = await createTestUser(ctx);
    const authorId = await insertAuthor(ctx, a.id);
    const otherAuthorId = await insertAuthor(ctx, b.id);
    const postId = await insertPost(ctx, authorId, {
      kind: 'PREDICTION',
      title: 'タイトル A',
      body: '本文 A',
      fx_pair_id: USDJPY_FX_PAIR_ID,
      event_id: eventId,
    });
    await ok(
      ctx.serviceClient.from('post_predictions').insert({
        post_id: postId,
        author_id: authorId,
        event_id: eventId,
        fx_pair_id: USDJPY_FX_PAIR_ID,
        window_minutes: 30,
        direction: 'UP',
      }),
    );
    const otherPostId = await insertPost(ctx, otherAuthorId, { title: 'タイトル B', body: '本文 B' });
    const commentId = await insertId('comments', { post_id: otherPostId, author_id: authorId, body: 'コメント A' });
    await ok(ctx.serviceClient.rpc('community_adjust_comment_count', { p_post_id: otherPostId, p_delta: 1 }));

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

    const reportByUserId = await insertId('reports', {
      reporter_id: a.id,
      target_type: 'post',
      target_id: otherPostId,
      reason: 'SPAM',
    });
    const reportAboutUserId = await insertId('reports', {
      reporter_id: b.id,
      target_type: 'post',
      target_id: postId,
      reason: 'INAPPROPRIATE',
    });
    const actionOnPostId = await insertId('moderation_actions', {
      action: 'hide',
      target_type: 'post',
      target_id: postId,
      report_id: reportAboutUserId,
      reason: 'coexistence test',
      actor: 'owner',
    });
    const actionOnUserId = await insertId('moderation_actions', {
      action: 'warn',
      target_type: 'user',
      target_id: authorId,
      reason: 'coexistence test',
      actor: 'owner',
    });
    const actionOnCommentId = await insertId('moderation_actions', {
      action: 'hide',
      target_type: 'comment',
      target_id: commentId,
      reason: 'coexistence test',
      actor: 'owner',
    });
    const actionByReportId = await insertId('moderation_actions', {
      action: 'dismiss_report',
      target_type: 'post',
      target_id: otherPostId,
      report_id: reportByUserId,
      reason: 'coexistence test',
      actor: 'owner',
    });
    const noticeId = await insertId('moderation_notices', {
      user_id: a.id,
      notice_key: 'post_hidden',
      target_type: 'post',
      target_id: postId,
    });
    return {
      userId: a.id,
      otherUserId: b.id,
      authorId,
      postId,
      commentId,
      otherPostId,
      voteId,
      reportByUserId,
      reportAboutUserId,
      actionOnPostId,
      actionOnUserId,
      actionOnCommentId,
      actionByReportId,
      noticeId,
    };
  }

  /** reports / moderation_actions / moderation_notices のうち、この利用者に関わる行を、内容ごと 1 つの文字列にする。 */
  function snapshot(s: Scenario): string {
    const r = psql(
      `select
         (select coalesce(jsonb_agg(to_jsonb(t) order by t.id), '[]'::jsonb) from reports t
            where t.reporter_id in ('${s.userId}', '${s.otherUserId}') or t.target_id in ('${s.postId}', '${s.otherPostId}', '${s.commentId}', '${s.authorId}'))::text
         || '|' ||
         (select coalesce(jsonb_agg(to_jsonb(t) order by t.id), '[]'::jsonb) from moderation_actions t
            where t.target_id in ('${s.postId}', '${s.otherPostId}', '${s.commentId}', '${s.authorId}'))::text
         || '|' ||
         (select coalesce(jsonb_agg(to_jsonb(t) order by t.id), '[]'::jsonb) from moderation_notices t
            where t.user_id in ('${s.userId}', '${s.otherUserId}'))::text`,
    );
    expect(r.ok, r.err).toBe(true);
    return r.out;
  }

  function monthsAgo(days: number): string {
    return new Date(Date.now() - days * DAY_MS).toISOString();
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

  // A1
  for (const mode of MODES) {
    it(`A1: ${mode} leaves reports, moderation_actions and moderation_notices exactly as they were`, async () => {
      const s = await scenario();
      const before = snapshot(s);
      expect(before).toContain(s.reportByUserId);
      expect(before).toContain(s.actionOnPostId);
      expect(before).toContain(s.noticeId);
      const r = erase(s.userId, mode);
      expect(r.ok, r.err).toBe(true);
      expect(snapshot(s)).toBe(before);
    });
  }

  // A2
  it('A2: after an erase the tombstone is still suspended, has no user and no restriction end', async () => {
    const s = await scenario();
    expect(erase(s.userId, 'KEEP_ANONYMOUS').ok).toBe(true);
    const tomb = await ctx.serviceClient
      .from('community_authors')
      .select('id, user_id, status, restricted_until')
      .eq('id', TOMBSTONE)
      .single();
    expect(tomb.data).toEqual({ id: TOMBSTONE, user_id: null, status: 'suspended', restricted_until: null });
  });

  // A3
  it('A3: the erase flag does not loosen moderation_actions or admin_access_log (UPDATE / DELETE stay refused)', async () => {
    const s = await scenario();
    const logId = await insertId('admin_access_log', { token_id: randomUUID(), route: '/community/reports' });
    for (const mode of MODES) {
      for (const stmt of [
        `delete from moderation_actions where id = '${s.actionOnPostId}'`,
        `update moderation_actions set reason = 'tampered' where id = '${s.actionOnPostId}'`,
        `delete from admin_access_log where id = '${logId}'`,
        `update admin_access_log set route = '/tampered' where id = '${logId}'`,
      ]) {
        // erase の直後(同じトランザクション。フラグは戻っている)。
        const after = psql(`begin; select community_erase_user('${s.userId}', '${mode}'); ${stmt}; rollback`);
        expect(after.err, `${mode}: ${stmt}`).toContain(APPEND_ONLY);
      }
    }
    // フラグを手で on にしても、監査の表は緩まない。
    for (const stmt of [
      `delete from moderation_actions where id = '${s.actionOnPostId}'`,
      `delete from admin_access_log where id = '${logId}'`,
    ]) {
      const flagged = psql(`begin; select set_config('community.erasure', 'on', true); ${stmt}; rollback`);
      expect(flagged.err, stmt).toContain(APPEND_ONLY);
    }
    const left = await ctx.serviceClient.from('moderation_actions').select('id').eq('id', s.actionOnPostId);
    expect(left.data).toHaveLength(1);
  });

  // A4
  it('A4: the audit-purge flag does not open the B7a exception, and does not delete rows younger than 12 months', async () => {
    const s = await scenario();
    for (const stmt of [
      `delete from post_predictions where post_id = '${s.postId}'`,
      `update post_predictions set author_id = '${TOMBSTONE}' where post_id = '${s.postId}'`,
      `delete from poll_votes where id = '${s.voteId}'`,
      `update poll_votes set voter_id = null where id = '${s.voteId}'`,
      // 12 か月以内の監査行は、purge のフラグが on でも消えない。
      `delete from moderation_actions where id = '${s.actionOnPostId}'`,
    ]) {
      const flagged = psql(`begin; select set_config('community.audit_purge', 'on', true); ${stmt}; rollback`);
      expect(flagged.err, stmt).toContain(APPEND_ONLY);
    }
    const prediction = await ctx.serviceClient.from('post_predictions').select('post_id').eq('post_id', s.postId);
    expect(prediction.data).toHaveLength(1);
  });

  // A5
  it('A5: purge and erase in one transaction do not affect each other, and neither flag outlives its function', async () => {
    const s = await scenario();
    const oldId = await insertId('moderation_actions', {
      action: 'hide',
      target_type: 'post',
      target_id: s.postId,
      reason: 'old audit row',
      actor: 'owner',
      created_at: monthsAgo(400),
    });
    // 古い行は、フラグなしでは消せない。
    expect(psql(`delete from moderation_actions where id = '${oldId}'`).err).toContain(APPEND_ONLY);

    // purge → erase を 1 つのトランザクションで実行する(コミットする)。
    const both = psql(
      `select community_purge_old_audit_log(); select community_erase_user('${s.userId}', 'KEEP_ANONYMOUS')`,
    );
    expect(both.ok, both.err).toBe(true);
    const old = await ctx.serviceClient.from('moderation_actions').select('id').eq('id', oldId);
    expect(old.data).toHaveLength(0);
    const recent = await ctx.serviceClient.from('moderation_actions').select('id').eq('id', s.actionOnPostId);
    expect(recent.data).toHaveLength(1);
    const post = await ctx.serviceClient.from('posts').select('author_id').eq('id', s.postId).single();
    expect(post.data).toEqual({ author_id: TOMBSTONE });

    // どちらの順でも、終わった後(同じトランザクション内)はどちらのフラグも残っていない。
    const s2 = await scenario();
    const purgeThenErase = psql(
      `begin; select community_purge_old_audit_log(); select community_erase_user('${s2.userId}', 'KEEP_ANONYMOUS'); delete from post_predictions where post_id = '${s2.postId}'; rollback`,
    );
    expect(purgeThenErase.err).toContain(APPEND_ONLY);
    const eraseThenPurge = psql(
      `begin; select community_erase_user('${s2.userId}', 'KEEP_ANONYMOUS'); select community_purge_old_audit_log(); delete from moderation_actions where id = '${s2.actionOnPostId}'; rollback`,
    );
    expect(eraseThenPurge.err).toContain(APPEND_ONLY);
    const kept = await ctx.serviceClient.from('moderation_actions').select('id').eq('id', s2.actionOnPostId);
    expect(kept.data).toHaveLength(1);
  });

  // A6
  it('A6: after an erase, deleting the reporter profile sets moderation_actions.report_id to NULL and keeps the row', async () => {
    const s = await scenario();
    const before = psql(
      `select to_jsonb(m) - 'report_id' from moderation_actions m where id = '${s.actionByReportId}'`,
    );
    expect(before.ok, before.err).toBe(true);
    expect(erase(s.userId, 'KEEP_ANONYMOUS').ok).toBe(true);
    const drop = psql(`delete from profiles where id = '${s.userId}'`);
    expect(drop.ok, drop.err).toBe(true);
    const reports = await ctx.serviceClient.from('reports').select('id').eq('id', s.reportByUserId);
    expect(reports.data).toHaveLength(0);
    const row = await ctx.serviceClient
      .from('moderation_actions')
      .select('id, report_id')
      .eq('id', s.actionByReportId)
      .single();
    expect(row.data).toEqual({ id: s.actionByReportId, report_id: null });
    const after = psql(`select to_jsonb(m) - 'report_id' from moderation_actions m where id = '${s.actionByReportId}'`);
    expect(after.out).toBe(before.out);
    // B 側の通報(report_id が A の投稿を指す行)は残る。
    const aboutUser = await ctx.serviceClient.from('reports').select('id').eq('id', s.reportAboutUserId);
    expect(aboutUser.data).toHaveLength(1);
  });

  it('A6b: before an erase, deleting the profile of a user with a prediction is refused (DELETE /account is not wired yet)', async () => {
    const s = await scenario();
    const drop = psql(`delete from profiles where id = '${s.userId}'`);
    expect(drop.ok).toBe(false);
    expect(drop.err).toContain(APPEND_ONLY);
    const still = await ctx.serviceClient.from('profiles').select('id').eq('id', s.userId);
    expect(still.data).toHaveLength(1);
  });

  // A7
  it('A7: the B11 functions cope with erased authors (tombstone, removed author row, anonymised and blanked posts)', async () => {
    const keep = await scenario();
    const actionsOfOldAuthor = (id: string): string =>
      psql(`select count(*) from moderation_actions where target_id = '${id}'`).out;
    expect(erase(keep.userId, 'KEEP_ANONYMOUS').ok).toBe(true);

    // 墓標にも、消えた作者行にも、利用者への措置はかけられない。
    for (const target of [TOMBSTONE, keep.authorId]) {
      const warn = psql(
        `select * from community_apply_user_action('warn', '${target}', 'owner', 'x', null, null, true, null)`,
      );
      expect(warn.ok).toBe(false);
      expect(warn.err, target).toContain('target not found');
    }
    // 制限の期限切れの解除も、何もしない(監査行も足さない)。
    const countBefore = actionsOfOldAuthor(keep.authorId);
    const lift = psql(`select community_lift_expired_restriction('${keep.authorId}')`);
    expect(lift.out).toBe('f');
    const liftTomb = psql(`select community_lift_expired_restriction('${TOMBSTONE}')`);
    expect(liftTomb.out).toBe('f');
    expect(actionsOfOldAuthor(keep.authorId)).toBe(countBefore);

    // 墓標に付け替えた公開中の投稿は、非表示にできる(作者は墓標)。
    const hide = psql(
      `select author_id from community_apply_content_action('hide', 'post', '${keep.postId}', 'owner', 'x', null, null, true)`,
    );
    expect(hide.ok, hide.err).toBe(true);
    expect(hide.out).toBe(TOMBSTONE);

    // 本文を消した投稿(deleted_by_author)は、遷移表に無いので拒否。
    const blank = await scenario();
    expect(erase(blank.userId, 'DELETE_BODY_KEEP_PREDICTION').ok).toBe(true);
    const refused = psql(
      `select * from community_apply_content_action('hide', 'post', '${blank.postId}', 'owner', 'x', null, null, true)`,
    );
    expect(refused.ok).toBe(false);
    expect(refused.err).toContain('invalid status transition');
  });

  // A8
  it('A8: an open report that points at an erased post does not break the open-reports view', async () => {
    const s = await scenario();
    expect(erase(s.userId, 'DELETE_ALL').ok).toBe(true);
    const gone = await ctx.serviceClient.from('posts').select('id').eq('id', s.postId);
    expect(gone.data).toHaveLength(0);
    const view = psql(
      `select report_id, target_title, target_status from community_open_reports where report_id = '${s.reportAboutUserId}'`,
    );
    expect(view.ok, view.err).toBe(true);
    expect(view.out.startsWith(s.reportAboutUserId)).toBe(true);
  });
});

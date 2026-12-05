import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { insertAuthor } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

const HOUR = 3_600_000;
const iso = (offsetMs: number) => new Date(Date.now() + offsetMs).toISOString();

/**
 * B3 公式アンケート: 二重投票、期限切れ、複合 FK、同時投票、結果の可視性。実際のローカル Supabase で動く(CI の db-and-integration)。
 * 投票を持つ利用者は、poll_votes の「常に拒否」trigger のため削除しない(CI の使い捨て DB 前提。B7a で変わる)。
 */
describe.skipIf(!integration)('community polls (integration)', () => {
  let ctx: IntegrationContext;

  beforeAll(() => {
    ctx = buildIntegrationContext(integration!);
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  async function voter(): Promise<{ user: TestUser; authorId: string; headers: { authorization: string } }> {
    const user = await createTestUser(ctx);
    const authorId = await insertAuthor(ctx, user.id);
    return { user, authorId, headers: { authorization: `Bearer ${user.accessToken}` } };
  }

  async function createPoll(opts: { status?: string; opens?: number; closes?: number } = {}) {
    const { data, error } = await ctx.serviceClient
      .from('polls')
      .insert({
        question: `テストアンケート ${randomUUID().slice(0, 8)}`,
        status: opts.status ?? 'open',
        opens_at: iso(opts.opens ?? -HOUR),
        closes_at: iso(opts.closes ?? HOUR),
      })
      .select('id')
      .single();
    if (error || !data) throw new Error(`insert poll: ${error?.message}`);
    const options = await ctx.serviceClient
      .from('poll_options')
      .insert([
        { poll_id: data.id, label: '上昇', position: 0 },
        { poll_id: data.id, label: '下落', position: 1 },
      ])
      .select('id, position')
      .order('position');
    if (options.error || !options.data) throw new Error(`insert options: ${options.error?.message}`);
    return { id: data.id as string, up: options.data[0]!.id as string, down: options.data[1]!.id as string };
  }

  const vote = (headers: { authorization: string }, pollId: string, optionId: string) =>
    ctx.app.inject({
      method: 'POST',
      url: `/api/v1/community/polls/${pollId}/vote`,
      headers: { ...headers, 'content-type': 'application/json' },
      payload: JSON.stringify({ option_id: optionId }),
    });

  const get = (headers: { authorization: string }, pollId: string) =>
    ctx.app.inject({ method: 'GET', url: `/api/v1/community/polls/${pollId}`, headers });

  it('hides results until the user votes, then shows my_option_id and counts only (small sample)', async () => {
    const poll = await createPoll();
    const a = await voter();
    const before = (await get(a.headers, poll.id)).json();
    expect(before.results_visible).toBe(false);
    expect(before.my_option_id).toBeNull();
    expect('results' in before).toBe(false);

    const res = await vote(a.headers, poll.id, poll.up);
    expect(res.statusCode).toBe(201);
    const after = (await get(a.headers, poll.id)).json();
    expect(after.results_visible).toBe(true);
    expect(after.my_option_id).toBe(poll.up);
    expect(after.results.total_votes).toBe(1);
    expect(after.results.small_sample).toBe(true);
    expect(after.results.options.every((o: { percentage: number | null }) => o.percentage === null)).toBe(true);

    // 別の利用者には、自分が投票するまで見えない
    const b = await voter();
    expect((await get(b.headers, poll.id)).json().results_visible).toBe(false);
  });

  it('second vote is 409 ALREADY_VOTED, even for a different option; one row stays', async () => {
    const poll = await createPoll();
    const a = await voter();
    expect((await vote(a.headers, poll.id, poll.up)).statusCode).toBe(201);
    const again = await vote(a.headers, poll.id, poll.down);
    expect(again.statusCode).toBe(409);
    expect(again.json().error.reason).toBe('ALREADY_VOTED');
    const rows = await ctx.serviceClient.from('poll_votes').select('id').eq('poll_id', poll.id);
    expect(rows.data).toHaveLength(1);
  });

  // 暫定案 A(W3): 投票は規約同意なし。作者行がなければ ensureAuthor が作る(terms_version は NULL のまま)。
  it('plan A: a user with no author row votes (201); the author row is created without terms consent', async () => {
    const poll = await createPoll();
    const user = await createTestUser(ctx);
    const headers = { authorization: `Bearer ${user.accessToken}` };
    const res = await vote(headers, poll.id, poll.up);
    expect(res.statusCode).toBe(201);
    const author = await ctx.serviceClient
      .from('community_authors')
      .select('id, status, terms_version, terms_accepted_at')
      .eq('user_id', user.id)
      .single();
    expect(author.error).toBeNull();
    expect(author.data?.status).toBe('active');
    expect(author.data?.terms_version).toBeNull();
    expect(author.data?.terms_accepted_at).toBeNull();
    const rows = await ctx.serviceClient.from('poll_votes').select('voter_id').eq('poll_id', poll.id);
    expect(rows.data).toEqual([{ voter_id: author.data?.id }]);
  });

  it('plan A: concurrent first votes from a user with no author row: one 201, the rest 409, one author row', async () => {
    const poll = await createPoll();
    const user = await createTestUser(ctx);
    const headers = { authorization: `Bearer ${user.accessToken}` };
    const results = await Promise.all([
      vote(headers, poll.id, poll.up),
      vote(headers, poll.id, poll.down),
      vote(headers, poll.id, poll.up),
    ]);
    expect(results.map((r) => r.statusCode).sort()).toEqual([201, 409, 409]);
    const authors = await ctx.serviceClient.from('community_authors').select('id').eq('user_id', user.id);
    expect(authors.data).toHaveLength(1);
  });

  it('a muted author can vote (201) and the vote is stored', async () => {
    const poll = await createPoll();
    const a = await voter();
    const update = await ctx.serviceClient.from('community_authors').update({ status: 'muted' }).eq('id', a.authorId);
    expect(update.error).toBeNull();
    const res = await vote(a.headers, poll.id, poll.up);
    expect(res.statusCode).toBe(201);
    const rows = await ctx.serviceClient.from('poll_votes').select('id').eq('poll_id', poll.id);
    expect(rows.data).toHaveLength(1);
  });

  it.each(['suspended', 'banned'])(
    'plan A: a %s author gets 403 ACCOUNT_RESTRICTED; no vote is stored',
    async (status) => {
      const poll = await createPoll();
      const a = await voter();
      const update = await ctx.serviceClient.from('community_authors').update({ status }).eq('id', a.authorId);
      expect(update.error).toBeNull();
      const res = await vote(a.headers, poll.id, poll.up);
      expect(res.statusCode).toBe(403);
      expect(res.json().error.reason).toBe('ACCOUNT_RESTRICTED');
      const rows = await ctx.serviceClient.from('poll_votes').select('id').eq('poll_id', poll.id);
      expect(rows.data).toHaveLength(0);
    },
  );

  it('concurrent votes from the same user: exactly one succeeds', async () => {
    const poll = await createPoll();
    const a = await voter();
    const results = await Promise.all([
      vote(a.headers, poll.id, poll.up),
      vote(a.headers, poll.id, poll.down),
      vote(a.headers, poll.id, poll.up),
    ]);
    expect(results.map((r) => r.statusCode).sort()).toEqual([201, 409, 409]);
    const rows = await ctx.serviceClient.from('poll_votes').select('id').eq('poll_id', poll.id);
    expect(rows.data).toHaveLength(1);
  });

  it('expired poll (closes_at passed, row still open) is 409 POLL_CLOSED and shows final results', async () => {
    const poll = await createPoll({ opens: -3 * HOUR, closes: -HOUR });
    const a = await voter();
    const res = await vote(a.headers, poll.id, poll.up);
    expect(res.statusCode).toBe(409);
    expect(res.json().error.reason).toBe('POLL_CLOSED');
    const view = (await get(a.headers, poll.id)).json();
    expect(view.status).toBe('closed');
    expect(view.results_visible).toBe(true);
  });

  it('draft and hidden polls are 404', async () => {
    const draft = await createPoll({ status: 'draft' });
    const hidden = await createPoll({ status: 'hidden' });
    const a = await voter();
    expect((await get(a.headers, draft.id)).statusCode).toBe(404);
    expect((await get(a.headers, hidden.id)).statusCode).toBe(404);
    expect((await vote(a.headers, draft.id, draft.up)).statusCode).toBe(404);
  });

  it('an option of another poll is rejected (404 in the API, composite FK 23503 in the DB); nothing is stored', async () => {
    const poll = await createPoll();
    const other = await createPoll();
    const a = await voter();
    expect((await vote(a.headers, poll.id, other.up)).statusCode).toBe(404);
    const direct = await ctx.serviceClient
      .from('poll_votes')
      .insert({ poll_id: poll.id, voter_id: a.authorId, option_id: other.up });
    expect(direct.error?.code).toBe('23503');
    const rows = await ctx.serviceClient.from('poll_votes').select('id').eq('poll_id', poll.id);
    expect(rows.data).toHaveLength(0);
  });

  it('shows percentages from 10 votes and never lists voters', async () => {
    const poll = await createPoll();
    const viewer = await voter();
    // 9 票を service_role で入れ、閲覧者の 1 票で 10 票にする
    for (let i = 0; i < 9; i += 1) {
      const u = await voter();
      const { error } = await ctx.serviceClient
        .from('poll_votes')
        .insert({ poll_id: poll.id, voter_id: u.authorId, option_id: i < 6 ? poll.up : poll.down });
      expect(error).toBeNull();
    }
    expect((await vote(viewer.headers, poll.id, poll.down)).statusCode).toBe(201);
    const view = (await get(viewer.headers, poll.id)).json();
    expect(view.results.total_votes).toBe(10);
    expect(view.results.small_sample).toBe(false);
    const byOption = Object.fromEntries(
      view.results.options.map((o: { option_id: string; votes: number; percentage: number }) => [o.option_id, o]),
    );
    expect(byOption[poll.up].percentage).toBe(60);
    expect(byOption[poll.down].percentage).toBe(40);
    expect(JSON.stringify(view)).not.toContain(viewer.authorId);
    expect(JSON.stringify(view)).not.toContain('voter');
  });

  it('list: open and closed filters', async () => {
    const open = await createPoll();
    const closed = await createPoll({ status: 'closed', opens: -3 * HOUR, closes: -2 * HOUR });
    const a = await voter();
    const openList = (
      await ctx.app.inject({ method: 'GET', url: '/api/v1/community/polls?status=open', headers: a.headers })
    ).json();
    expect(openList.data.map((p: { id: string }) => p.id)).toContain(open.id);
    expect(openList.data.map((p: { id: string }) => p.id)).not.toContain(closed.id);
    const closedList = (
      await ctx.app.inject({ method: 'GET', url: '/api/v1/community/polls?status=closed', headers: a.headers })
    ).json();
    expect(closedList.data.map((p: { id: string }) => p.id)).toContain(closed.id);
  });
});

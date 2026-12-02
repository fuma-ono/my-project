import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { EURUSD_FX_PAIR_ID, USDJPY_FX_PAIR_ID, insertAuthor, insertEvent, insertPost } from './communityFixtures.js';
import { buildIntegrationContext, createTestUser, loadIntegrationEnv, type IntegrationContext } from './setup.js';

const integration = loadIntegrationEnv();

// restrict_violation (SQLSTATE 23001): post_predictions / poll_votes の更新・削除を拒否する trigger の errcode。
const RESTRICT_VIOLATION = '23001';

/**
 * post_predictions と poll_votes は追記専用: UPDATE・DELETE は、service_role でも、どの列でも、常に例外
 * (例外のフラグなし。退会用の例外は B7a)。テスト用の利用者は削除しない(予想・投票の行が連鎖削除を拒否するため。
 * CI の使い捨ての DB だけで動く)。
 */
describe.skipIf(!integration)('community: predictions and poll votes are append-only', () => {
  let ctx: IntegrationContext;
  let authorId: string;
  let postId: string;
  let optionId: string;
  let voteId: string;

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    const user = await createTestUser(ctx);
    authorId = await insertAuthor(ctx, user.id);
    const eventId = await insertEvent(ctx);
    postId = await insertPost(ctx, authorId, {
      kind: 'PREDICTION',
      fx_pair_id: USDJPY_FX_PAIR_ID,
      event_id: eventId,
    });
    const prediction = await ctx.serviceClient.from('post_predictions').insert({
      post_id: postId,
      author_id: authorId,
      event_id: eventId,
      fx_pair_id: USDJPY_FX_PAIR_ID,
      window_minutes: 30,
      direction: 'UP',
    });
    if (prediction.error) throw prediction.error;

    const pollId = randomUUID();
    optionId = randomUUID();
    const poll = await ctx.serviceClient.from('polls').insert({
      id: pollId,
      question: '次の発表後は?',
      status: 'open',
      opens_at: '2099-01-01T00:00:00Z',
      closes_at: '2099-01-02T00:00:00Z',
    });
    if (poll.error) throw poll.error;
    const option = await ctx.serviceClient
      .from('poll_options')
      .insert({ id: optionId, poll_id: pollId, label: 'A', position: 0 });
    if (option.error) throw option.error;
    voteId = randomUUID();
    const vote = await ctx.serviceClient
      .from('poll_votes')
      .insert({ id: voteId, poll_id: pollId, voter_id: authorId, option_id: optionId });
    if (vote.error) throw vote.error;
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  it('rejects any UPDATE of post_predictions, whichever column', async () => {
    const updates: Record<string, unknown>[] = [
      { direction: 'DOWN' },
      { window_minutes: 60 },
      { fx_pair_id: EURUSD_FX_PAIR_ID },
      { created_at: '2000-01-01T00:00:00Z' },
      { author_id: authorId },
    ];
    for (const patch of updates) {
      const result = await ctx.serviceClient.from('post_predictions').update(patch).eq('post_id', postId);
      expect(result.error?.code, JSON.stringify(patch)).toBe(RESTRICT_VIOLATION);
    }
    const row = await ctx.serviceClient
      .from('post_predictions')
      .select('direction, window_minutes')
      .eq('post_id', postId)
      .single();
    expect(row.data).toEqual({ direction: 'UP', window_minutes: 30 });
  });

  it('rejects DELETE of post_predictions, also through a cascade from the post', async () => {
    const direct = await ctx.serviceClient.from('post_predictions').delete().eq('post_id', postId);
    expect(direct.error?.code).toBe(RESTRICT_VIOLATION);
    const viaPost = await ctx.serviceClient.from('posts').delete().eq('id', postId);
    expect(viaPost.error?.code).toBe(RESTRICT_VIOLATION);
    const still = await ctx.serviceClient.from('post_predictions').select('post_id').eq('post_id', postId);
    expect(still.data).toHaveLength(1);
  });

  it('rejects UPDATE and DELETE of poll_votes', async () => {
    const update = await ctx.serviceClient.from('poll_votes').update({ option_id: optionId }).eq('id', voteId);
    expect(update.error?.code).toBe(RESTRICT_VIOLATION);
    const del = await ctx.serviceClient.from('poll_votes').delete().eq('id', voteId);
    expect(del.error?.code).toBe(RESTRICT_VIOLATION);
    const still = await ctx.serviceClient.from('poll_votes').select('id').eq('id', voteId);
    expect(still.data).toHaveLength(1);
  });
});

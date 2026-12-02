import { randomUUID } from 'node:crypto';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { USDJPY_FX_PAIR_ID, insertAuthor, insertEvent, insertPost } from './communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

const UNIQUE_VIOLATION = '23505';
const FOREIGN_KEY_VIOLATION = '23503';
const CHECK_VIOLATION = '23514';

/** 一意制約・1 人 1 票・複合 FK・文字数の CHECK・カウンタ関数・レート制限(P0429)。service_role で確認する。 */
describe.skipIf(!integration)('community: constraints and functions', () => {
  let ctx: IntegrationContext;
  let user: TestUser;
  let authorId: string;
  let eventId: string;

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    user = await createTestUser(ctx);
    authorId = await insertAuthor(ctx, user.id);
    eventId = await insertEvent(ctx);
  });

  afterAll(async () => {
    if (!ctx) return;
    await ctx.app.close();
  });

  async function prediction(postId: string, windowMinutes: number) {
    return ctx.serviceClient.from('post_predictions').insert({
      post_id: postId,
      author_id: authorId,
      event_id: eventId,
      fx_pair_id: USDJPY_FX_PAIR_ID,
      window_minutes: windowMinutes,
      direction: 'UP',
    });
  }

  async function predictionPost(): Promise<string> {
    return insertPost(ctx, authorId, { kind: 'PREDICTION', fx_pair_id: USDJPY_FX_PAIR_ID, event_id: eventId });
  }

  it('allows one prediction per (author, event, pair, window) and rejects a duplicate', async () => {
    const first = await predictionPost();
    expect((await prediction(first, 15)).error).toBeNull();
    const second = await predictionPost();
    expect((await prediction(second, 15)).error?.code).toBe(UNIQUE_VIOLATION);
    expect((await prediction(second, 60)).error).toBeNull();
  });

  it('rejects an invalid window', async () => {
    const post = await predictionPost();
    expect((await prediction(post, 45)).error?.code).toBe(CHECK_VIOLATION);
  });

  it('enforces one vote per voter, and the (poll_id, option_id) composite foreign key', async () => {
    const pollA = randomUUID();
    const pollB = randomUUID();
    const optionA = randomUUID();
    const optionB = randomUUID();
    const base = { status: 'open', opens_at: '2099-01-01T00:00:00Z', closes_at: '2099-01-02T00:00:00Z' };
    const polls = await ctx.serviceClient.from('polls').insert([
      { id: pollA, question: 'A?', ...base },
      { id: pollB, question: 'B?', ...base },
    ]);
    expect(polls.error).toBeNull();
    const options = await ctx.serviceClient.from('poll_options').insert([
      { id: optionA, poll_id: pollA, label: 'A1', position: 0 },
      { id: optionB, poll_id: pollB, label: 'B1', position: 0 },
    ]);
    expect(options.error).toBeNull();

    const vote = { poll_id: pollA, voter_id: authorId, option_id: optionA };
    expect((await ctx.serviceClient.from('poll_votes').insert(vote)).error).toBeNull();
    expect((await ctx.serviceClient.from('poll_votes').insert(vote)).error?.code).toBe(UNIQUE_VIOLATION);
    // 別のアンケートの選択肢には投票できない(複合 FK)。
    const crossed = await ctx.serviceClient
      .from('poll_votes')
      .insert({ poll_id: pollB, voter_id: authorId, option_id: optionA });
    expect(crossed.error?.code).toBe(FOREIGN_KEY_VIOLATION);
  });

  it('rejects closes_at <= opens_at and over-long title / body / comment', async () => {
    const poll = await ctx.serviceClient
      .from('polls')
      .insert({ question: 'Q', opens_at: '2099-01-02T00:00:00Z', closes_at: '2099-01-01T00:00:00Z' });
    expect(poll.error?.code).toBe(CHECK_VIOLATION);
    const title = await ctx.serviceClient
      .from('posts')
      .insert({ author_id: authorId, kind: 'ANALYSIS', title: 'あ'.repeat(41), body: 'b' });
    expect(title.error?.code).toBe(CHECK_VIOLATION);
    const body = await ctx.serviceClient
      .from('posts')
      .insert({ author_id: authorId, kind: 'ANALYSIS', title: 't', body: 'あ'.repeat(401) });
    expect(body.error?.code).toBe(CHECK_VIOLATION);
    const okPost = await insertPost(ctx, authorId, { title: 'あ'.repeat(40), body: 'あ'.repeat(400) });
    const comment = await ctx.serviceClient
      .from('comments')
      .insert({ post_id: okPost, author_id: authorId, body: 'あ'.repeat(201) });
    expect(comment.error?.code).toBe(CHECK_VIOLATION);
  });

  it('like / save counters are idempotent', async () => {
    const post = await insertPost(ctx, authorId);
    const args = { p_post_id: post, p_user_id: user.id };
    const counts = async () => {
      const row = await ctx.serviceClient.from('posts').select('like_count, save_count').eq('id', post).single();
      return row.data;
    };

    expect((await ctx.serviceClient.rpc('community_like_post', args)).data).toBe(true);
    expect((await ctx.serviceClient.rpc('community_like_post', args)).data).toBe(false);
    expect((await counts())?.like_count).toBe(1);
    expect((await ctx.serviceClient.rpc('community_unlike_post', args)).data).toBe(true);
    expect((await ctx.serviceClient.rpc('community_unlike_post', args)).data).toBe(false);
    expect((await counts())?.like_count).toBe(0);

    expect((await ctx.serviceClient.rpc('community_save_post', args)).data).toBe(true);
    expect((await counts())?.save_count).toBe(1);
    expect((await ctx.serviceClient.rpc('community_unsave_post', args)).data).toBe(true);
    expect((await counts())?.save_count).toBe(0);
  });

  it('community_insert_post / community_insert_comment return P0429 over the limit', async () => {
    const limitedUser = await createTestUser(ctx);
    const limited = await insertAuthor(ctx, limitedUser.id);
    const postArgs = {
      p_author_id: limited,
      p_kind: 'ANALYSIS',
      p_title: 't',
      p_body: 'b',
      p_fx_pair_id: null,
      p_event_id: null,
      p_status: 'published',
      p_prediction_direction: null,
      p_prediction_window_minutes: null,
      p_max_posts_per_day: 1,
      p_max_predictions_per_day: null,
      p_cooldown_seconds: null,
    };
    const first = await ctx.serviceClient.rpc('community_insert_post', postArgs);
    expect(first.error).toBeNull();
    const second = await ctx.serviceClient.rpc('community_insert_post', postArgs);
    expect(second.error?.code).toBe('P0429');

    const postId = (first.data as { id: string }).id;
    const commentArgs = {
      p_post_id: postId,
      p_author_id: limited,
      p_body: 'c',
      p_status: 'published',
      p_max_per_day: 1,
      p_max_per_minute: null,
      p_cooldown_seconds: null,
    };
    expect((await ctx.serviceClient.rpc('community_insert_comment', commentArgs)).error).toBeNull();
    expect((await ctx.serviceClient.rpc('community_insert_comment', commentArgs)).error?.code).toBe('P0429');
    const counted = await ctx.serviceClient.from('posts').select('comment_count').eq('id', postId).single();
    expect(counted.data?.comment_count).toBe(1);
  });
});

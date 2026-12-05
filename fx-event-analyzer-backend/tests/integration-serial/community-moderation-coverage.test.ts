import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { insertAuthor, insertPost } from '../integration/communityFixtures.js';
import {
  buildIntegrationContext,
  createTestUser,
  deleteTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from '../integration/setup.js';

const integration = loadIntegrationEnv();
const OWNER_KEY = 'integration-owner-secret-0123456789abcdef';

/**
 * B5 coverage test 6 against a real local Supabase (CI db-and-integration only; the sandbox has no Docker).
 * Moved out of tests/integration/community-moderation.test.ts: it calls POST /admin/community/kill-switch, which rewrites
 * the one global community_settings.write_mode row, so it must not run in parallel with other integration files.
 *
 * SERIAL ONLY: same convention as community-kill-switch.test.ts in this directory (outside the general
 * tests/integration glob; run with `npm run test:integration:serial`, which uses --no-file-parallelism).
 * The write_mode found at the start is restored in afterAll.
 */
describe.skipIf(!integration)('community: moderation coverage test 6 (serial: rewrites write_mode)', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let aliceAuthorId: string;
  let commentId: string;
  let originalValue: string | null = null;

  const admin = (method: 'GET' | 'POST', url: string, payload?: object) =>
    ctx.app.inject({
      method,
      url: `/admin${url}`,
      headers: { 'x-admin-api-key': OWNER_KEY },
      ...(payload === undefined ? {} : { payload }),
    });

  async function count(table: 'posts' | 'comments'): Promise<number> {
    const result = await ctx.serviceClient.from(table).select('id', { head: true, count: 'exact' });
    if (result.error) throw new Error(result.error.message);
    return result.count ?? 0;
  }

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!, { env: { ADMIN_API_KEY_OWNER: OWNER_KEY } });
    alice = await createTestUser(ctx);
    aliceAuthorId = await insertAuthor(ctx, alice.id);
    const before = await ctx.serviceClient
      .from('community_settings')
      .select('value')
      .eq('key', 'write_mode')
      .maybeSingle();
    originalValue = before.data?.value ?? null;
    const postId = await insertPost(ctx, aliceAuthorId);
    const comment = await ctx.serviceClient
      .from('comments')
      .insert({ post_id: postId, author_id: aliceAuthorId, body: 'コメント' })
      .select('id')
      .single();
    commentId = (comment.data as { id: string }).id;
  });

  afterAll(async () => {
    if (!ctx) return;
    const restore = await ctx.serviceClient
      .from('community_settings')
      .upsert({ key: 'write_mode', value: originalValue ?? 'open', updated_by: 'moderation-coverage-test' });
    if (restore.error) throw new Error(restore.error.message);
    await deleteTestUser(ctx, alice.id);
    await ctx.app.close();
  });

  it('posts and comments row counts do not grow after calling every admin write route', async () => {
    const held = await insertPost(ctx, aliceAuthorId, { status: 'held' });
    const postsBefore = await count('posts');
    const commentsBefore = await count('comments');
    await admin('POST', '/community/actions', { action: 'approve', target_type: 'post', target_id: held });
    await admin('POST', '/community/actions', {
      action: 'hide',
      target_type: 'post',
      target_id: held,
      reason_code: 'other',
    });
    await admin('POST', '/community/actions', { action: 'restore', target_type: 'post', target_id: held });
    await admin('POST', '/community/actions', {
      action: 'remove',
      target_type: 'comment',
      target_id: commentId,
      reason_code: 'other',
    });
    await admin('POST', '/community/actions', {
      action: 'warn',
      target_type: 'user',
      target_id: aliceAuthorId,
      reason_code: 'other',
    });
    await admin('POST', '/community/actions', {
      action: 'dismiss_report',
      report_id: '00000000-0000-4000-8000-000000000000',
    });
    await admin('POST', '/community/kill-switch', { write_mode: 'open' });
    await admin('GET', '/community/reports');
    await admin('GET', '/community/held');
    expect(await count('posts')).toBe(postsBefore);
    expect(await count('comments')).toBe(commentsBefore);
  });
});

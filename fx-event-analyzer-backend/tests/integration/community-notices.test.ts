import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { createModerationNotice } from '../../src/repositories/communityNoticesRepository.js';
import {
  buildIntegrationContext,
  createTestUser,
  deleteTestUser,
  loadIntegrationEnv,
  type IntegrationContext,
  type TestUser,
} from './setup.js';

const integration = loadIntegrationEnv();

interface NoticeBody {
  items: { id: string; notice_key: string; read_at: string | null }[];
  unread_count: number;
  has_more: boolean;
}

/**
 * 運営からのお知らせ (B8): 本人の分だけ読める・他人の通知 ID の既読は 404 NOT_FOUND。
 * 作成は createModerationNotice(B5 が呼ぶ関数)で行い、本物の moderation_notices の制約も通す。
 */
describe.skipIf(!integration)('community notices (own notices only)', () => {
  let ctx: IntegrationContext;
  let alice: TestUser;
  let bob: TestUser;
  let aliceNoticeId: string;
  let bobNoticeId: string;

  const call = (user: TestUser | null, method: 'GET' | 'PUT', url: string) =>
    ctx.app.inject({
      method,
      url: `/api/v1${url}`,
      ...(user ? { headers: { authorization: `Bearer ${user.accessToken}` } } : {}),
    });

  beforeAll(async () => {
    ctx = buildIntegrationContext(integration!);
    alice = await createTestUser(ctx);
    bob = await createTestUser(ctx);
    aliceNoticeId = await createModerationNotice(ctx.serviceClient, {
      userId: alice.id,
      noticeKey: 'post_hidden',
      targetType: 'post',
      targetId: '33333333-3333-4333-8333-333333333333',
    });
    bobNoticeId = await createModerationNotice(ctx.serviceClient, { userId: bob.id, noticeKey: 'user_warned' });
  });

  afterAll(async () => {
    if (!ctx) return;
    if (alice) await deleteTestUser(ctx, alice.id);
    if (bob) await deleteTestUser(ctx, bob.id);
    await ctx.app.close();
  });

  it('requires authentication', async () => {
    expect((await call(null, 'GET', '/community/me/notices')).statusCode).toBe(401);
  });

  it("lists only the caller's notices", async () => {
    const aliceList = JSON.parse((await call(alice, 'GET', '/community/me/notices')).body) as NoticeBody;
    expect(aliceList.items.map((item) => item.id)).toEqual([aliceNoticeId]);
    expect(aliceList.items[0]?.notice_key).toBe('post_hidden');
    expect(aliceList.unread_count).toBe(1);
    const bobList = JSON.parse((await call(bob, 'GET', '/community/me/notices')).body) as NoticeBody;
    expect(bobList.items.map((item) => item.id)).toEqual([bobNoticeId]);
  });

  it("another user's notice id is 404 NOT_FOUND and stays unread", async () => {
    const response = await call(bob, 'PUT', `/community/me/notices/${aliceNoticeId}/read`);
    expect(response.statusCode).toBe(404);
    expect((JSON.parse(response.body) as { error: { code: string } }).error.code).toBe('NOT_FOUND');
    const row = await ctx.serviceClient.from('moderation_notices').select('read_at').eq('id', aliceNoticeId).single();
    expect(row.data?.read_at).toBeNull();
  });

  it('marks own notice read (idempotent) and the unread count drops', async () => {
    const first = await call(alice, 'PUT', `/community/me/notices/${aliceNoticeId}/read`);
    expect(first.statusCode).toBe(200);
    const second = await call(alice, 'PUT', `/community/me/notices/${aliceNoticeId}/read`);
    expect((JSON.parse(second.body) as { read_at: string }).read_at).toBe(
      (JSON.parse(first.body) as { read_at: string }).read_at,
    );
    const list = JSON.parse((await call(alice, 'GET', '/community/me/notices')).body) as NoticeBody;
    expect(list.unread_count).toBe(0);
    expect(list.items[0]?.read_at).not.toBeNull();
  });

  it('createModerationNotice is rejected by the DB for an unknown user (foreign key)', async () => {
    await expect(
      createModerationNotice(ctx.serviceClient, {
        userId: '00000000-0000-4000-8000-0000000000aa',
        noticeKey: 'post_hidden',
      }),
    ).rejects.toBeTruthy();
  });
});

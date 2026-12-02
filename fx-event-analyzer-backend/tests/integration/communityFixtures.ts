import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { randomUUID } from 'node:crypto';
import { createTestUser, type IntegrationContext, type TestUser } from './setup.js';

/** seed.sql の USDJPY / EURUSD と、BOJ の指標(economic_events の親)。 */
export const USDJPY_FX_PAIR_ID = '20000000-0000-0000-0000-000000000001';
export const EURUSD_FX_PAIR_ID = '20000000-0000-0000-0000-000000000002';
const BOJ_INDICATOR_ID = '10000000-0000-0000-0000-000000000005';

/** コミュニティの 18 テーブル(migration 20261202000001_community_core.sql)。mutes は含めない。 */
export const COMMUNITY_TABLES = [
  'community_authors',
  'posts',
  'post_predictions',
  'post_revisions',
  'comments',
  'likes',
  'saves',
  'polls',
  'poll_options',
  'poll_votes',
  'reports',
  'blocks',
  'moderation_actions',
  'moderation_notices',
  'community_filter_terms',
  'community_beta_members',
  'terms_versions',
  'community_settings',
] as const;

export function clientsFor(ctx: IntegrationContext, user: TestUser): { label: string; client: SupabaseClient }[] {
  const options = { auth: { autoRefreshToken: false, persistSession: false } };
  return [
    { label: 'anon', client: createClient(ctx.supabaseUrl, ctx.anonKey, options) },
    {
      label: 'authenticated',
      client: createClient(ctx.supabaseUrl, ctx.anonKey, {
        ...options,
        global: { headers: { Authorization: `Bearer ${user.accessToken}` } },
      }),
    },
  ];
}

function must(result: { data: { id: string } | null; error: { message: string } | null }, what: string): string {
  if (result.error || result.data === null) throw new Error(`${what}: ${result.error?.message ?? 'no data'}`);
  return result.data.id;
}

export async function insertEvent(ctx: IntegrationContext): Promise<string> {
  const result = await ctx.serviceClient
    .from('economic_events')
    .insert({
      indicator_id: BOJ_INDICATOR_ID,
      provider: 'integration-test',
      provider_event_id: `community-${randomUUID()}`,
      release_datetime: '2099-01-23T03:00:00Z',
      release_datetime_precision: 'EXACT',
      importance: 'HIGH',
      status: 'SCHEDULED',
    })
    .select('id')
    .single();
  return must(result, 'insert event');
}

export async function insertAuthor(ctx: IntegrationContext, userId: string): Promise<string> {
  const result = await ctx.serviceClient
    .from('community_authors')
    .insert({ user_id: userId, display_name: `テスト${randomUUID().slice(0, 8)}` })
    .select('id')
    .single();
  return must(result, 'insert author');
}

export async function insertPost(
  ctx: IntegrationContext,
  authorId: string,
  fields: Record<string, unknown> = {},
): Promise<string> {
  const result = await ctx.serviceClient
    .from('posts')
    .insert({ author_id: authorId, kind: 'ANALYSIS', title: 'タイトル', body: '本文', ...fields })
    .select('id')
    .single();
  return must(result, 'insert post');
}

// ---------------------------------------------------------------------------------------------------------------
// B6: the fixed fictional world shared by the community integration tests (permissions, counters, paging).
// Users A / B / C are real auth users (a fresh trio per call, so parallel files never collide); their display names,
// titles and bodies are fixed fictional strings. Posts and comments are inserted with the service client (no rate limit,
// no counter side effects): recountComments() makes comment_count match the published comments afterwards.
// ---------------------------------------------------------------------------------------------------------------

export type CastName = 'A' | 'B' | 'C';

export interface CommunityWorld {
  users: Record<CastName, TestUser>;
  /** community_authors.id (the public id used in URLs and in the block API). */
  authors: Record<CastName, string>;
  eventId: string;
  posts: {
    /** A's published post (with B's two published comments on it). */
    aPublished: string;
    aHidden: string;
    aHeld: string;
    aDeletedByAuthor: string;
    aRestricted: string;
    /** B's published post (no comments). */
    bPublished: string;
  };
  comments: { bOnAPublished: string; cOnAPublished: string; bHiddenOnAPublished: string };
}

export const WORLD_TITLES = {
  aPublished: 'A: ドル円の見通し(架空・公開)',
  bPublished: 'B: ユーロドルの見通し(架空・公開)',
} as const;

/** Inserts a community_authors row that has accepted terms version 1 (so the user can write through the API). */
export async function insertConsentedAuthor(
  ctx: IntegrationContext,
  userId: string,
  displayName: string,
): Promise<string> {
  const result = await ctx.serviceClient
    .from('community_authors')
    .insert({
      user_id: userId,
      display_name: displayName,
      terms_version: 1,
      terms_accepted_at: new Date().toISOString(),
    })
    .select('id')
    .single();
  return must(result, 'insert consented author');
}

export async function insertComment(
  ctx: IntegrationContext,
  postId: string,
  authorId: string,
  fields: Record<string, unknown> = {},
): Promise<string> {
  const result = await ctx.serviceClient
    .from('comments')
    .insert({ post_id: postId, author_id: authorId, body: 'コメント(架空)', ...fields })
    .select('id')
    .single();
  return must(result, 'insert comment');
}

/** Sets posts.comment_count to the number of published comments (direct inserts do not touch the counter). */
export async function recountComments(ctx: IntegrationContext, postId: string): Promise<void> {
  const rows = await ctx.serviceClient
    .from('comments')
    .select('id', { head: true, count: 'exact' })
    .eq('post_id', postId)
    .eq('status', 'published');
  if (rows.error) throw new Error(`recount: ${rows.error.message}`);
  const update = await ctx.serviceClient
    .from('posts')
    .update({ comment_count: rows.count ?? 0 })
    .eq('id', postId);
  if (update.error) throw new Error(`recount update: ${update.error.message}`);
}

export async function seedCommunityWorld(ctx: IntegrationContext): Promise<CommunityWorld> {
  const users = { A: await createTestUser(ctx), B: await createTestUser(ctx), C: await createTestUser(ctx) };
  const authors = {
    A: await insertConsentedAuthor(ctx, users.A.id, 'テストA'),
    B: await insertConsentedAuthor(ctx, users.B.id, 'テストB'),
    C: await insertConsentedAuthor(ctx, users.C.id, 'テストC'),
  };
  const eventId = await insertEvent(ctx);
  const base = { event_id: eventId, fx_pair_id: USDJPY_FX_PAIR_ID };
  const posts = {
    aPublished: await insertPost(ctx, authors.A, {
      ...base,
      title: WORLD_TITLES.aPublished,
      created_at: '2026-12-01T00:00:05Z',
    }),
    aHidden: await insertPost(ctx, authors.A, {
      ...base,
      title: 'A: 非表示(架空)',
      status: 'hidden',
      created_at: '2026-12-01T00:00:04Z',
    }),
    aHeld: await insertPost(ctx, authors.A, {
      ...base,
      title: 'A: 保留(架空)',
      status: 'held',
      created_at: '2026-12-01T00:00:03Z',
    }),
    aDeletedByAuthor: await insertPost(ctx, authors.A, {
      ...base,
      title: 'A: 本人削除(架空)',
      status: 'deleted_by_author',
      deleted_at: '2026-12-01T00:10:00Z',
      created_at: '2026-12-01T00:00:02Z',
    }),
    aRestricted: await insertPost(ctx, authors.A, {
      ...base,
      title: 'A: 確認中(架空)',
      status: 'restricted',
      created_at: '2026-12-01T00:00:01Z',
    }),
    bPublished: await insertPost(ctx, authors.B, {
      ...base,
      title: WORLD_TITLES.bPublished,
      created_at: '2026-12-01T00:00:06Z',
    }),
  };
  const comments = {
    bOnAPublished: await insertComment(ctx, posts.aPublished, authors.B, {
      body: 'B のコメント(架空)',
      created_at: '2026-12-01T01:00:00Z',
    }),
    cOnAPublished: await insertComment(ctx, posts.aPublished, authors.C, {
      body: 'C のコメント(架空)',
      created_at: '2026-12-01T01:00:01Z',
    }),
    bHiddenOnAPublished: await insertComment(ctx, posts.aPublished, authors.B, {
      body: 'B の非表示コメント(架空)',
      status: 'hidden',
      created_at: '2026-12-01T01:00:02Z',
    }),
  };
  await recountComments(ctx, posts.aPublished);
  return { users, authors, eventId, posts, comments };
}

type HttpMethod = 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';

/** The user API (/api/v1) as a user; user = null is a guest (no Authorization header). */
export function communityApi(
  ctx: IntegrationContext,
  user: TestUser | null,
  method: HttpMethod,
  url: string,
  payload?: object,
) {
  return ctx.app.inject({
    method,
    url: `/api/v1${url}`,
    ...(user === null ? {} : { headers: { authorization: `Bearer ${user.accessToken}` } }),
    ...(payload === undefined ? {} : { payload }),
  });
}

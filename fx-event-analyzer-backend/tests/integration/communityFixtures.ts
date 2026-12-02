import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { randomUUID } from 'node:crypto';
import type { IntegrationContext, TestUser } from './setup.js';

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

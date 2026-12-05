import type { SupabaseClient } from '@supabase/supabase-js';
import { ApiError } from '../errors/ApiError.js';

/** community_beta_members の 1 行。メールは持たない(利用者はユーザー ID で識別する)。 */
export interface CommunityBetaMemberRow {
  user_id: string;
  added_by: string | null;
  note: string | null;
  created_at: string;
}

const COLUMNS = 'user_id, added_by, note, created_at';

/** user_id の行があるか(許可されているか)。 */
export async function isBetaMember(supabase: SupabaseClient, userId: string): Promise<boolean> {
  const { data, error } = await supabase
    .from('community_beta_members')
    .select('user_id')
    .eq('user_id', userId)
    .maybeSingle();
  if (error) {
    throw ApiError.internal('Failed to read the community allow-list.');
  }
  return data !== null;
}

export async function listBetaMembers(supabase: SupabaseClient): Promise<CommunityBetaMemberRow[]> {
  const { data, error } = await supabase
    .from('community_beta_members')
    .select(COLUMNS)
    .order('created_at', { ascending: true });
  if (error) {
    throw ApiError.internal('Failed to read the community allow-list.');
  }
  return data ?? [];
}

/** SQL 関数(community_allowlist_add)が認証ユーザーの不在で投げるコード。 */
const NOT_FOUND = 'P0404';

/**
 * 追加(B10b-2)。SQL 関数 community_allowlist_add が、認証ユーザーの存在確認 → profiles の作成(なければ)→ 追加 →
 * 監査(moderation_actions の action = allowlist_add、target_type = beta_member。追記専用・actor の導出は B11)の記録を
 * 1 トランザクションで行う。戻り値 = 新しく追加したら true、すでにあれば false(冪等)。
 * 認証ユーザーが無ければ 404(FK の 500 にはしない)。added_by は運営の識別('owner' / 'delegate:<token id>')。
 */
export async function addBetaMember(
  supabase: SupabaseClient,
  member: { user_id: string; added_by: string; note?: string | null; request_id?: string | null },
): Promise<boolean> {
  const { data, error } = await supabase.rpc('community_allowlist_add', {
    p_user_id: member.user_id,
    p_actor: member.added_by,
    p_note: member.note ?? null,
    p_request_id: member.request_id ?? null,
  });
  if (error) {
    if (error.code === NOT_FOUND) throw ApiError.notFound('User not found.');
    throw ApiError.internal('Failed to update the community allow-list.');
  }
  return data === true;
}

/** 削除(冪等)。戻り値 = 削除したら true、無ければ false。削除と監査の記録(allowlist_remove)は 1 トランザクション。 */
export async function removeBetaMember(
  supabase: SupabaseClient,
  userId: string,
  actor: string,
  requestId: string | null = null,
): Promise<boolean> {
  const { data, error } = await supabase.rpc('community_allowlist_remove', {
    p_user_id: userId,
    p_actor: actor,
    p_request_id: requestId,
  });
  if (error) {
    throw ApiError.internal('Failed to update the community allow-list.');
  }
  return data === true;
}

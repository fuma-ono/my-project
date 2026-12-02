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

/**
 * 追加(冪等: すでにあれば何も変えない)。user_id が profiles に無いと FK で失敗する(→ 内部エラー。
 * 存在確認と 404 の扱いは admin ルート(B5 の認証の後)で行う)。
 */
export async function addBetaMember(
  supabase: SupabaseClient,
  member: { user_id: string; added_by?: string | null; note?: string | null },
): Promise<void> {
  const { error } = await supabase
    .from('community_beta_members')
    .upsert(
      { user_id: member.user_id, added_by: member.added_by ?? null, note: member.note ?? null },
      { onConflict: 'user_id', ignoreDuplicates: true },
    );
  if (error) {
    throw ApiError.internal('Failed to update the community allow-list.');
  }
}

/** 削除(冪等: 無くてもエラーにしない)。 */
export async function removeBetaMember(supabase: SupabaseClient, userId: string): Promise<void> {
  const { error } = await supabase.from('community_beta_members').delete().eq('user_id', userId);
  if (error) {
    throw ApiError.internal('Failed to update the community allow-list.');
  }
}

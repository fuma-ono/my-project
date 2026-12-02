import type { SupabaseClient } from '@supabase/supabase-js';
import {
  isValidNoticeKey,
  NOTICE_TARGET_TYPES,
  type ModerationNoticeRow,
  type NoticeTargetType,
} from '../domain/communityNotices.js';

/**
 * moderation_notices (B1)。service_role のクライアントは RLS を通らないので、
 * 読み書きはすべて userId で絞る。これが「本人の分だけ」の確認。
 */

const COLUMNS = 'id, notice_key, target_type, target_id, created_at, read_at';

export interface CreateModerationNoticeInput {
  /** 通知の宛先 (投稿者本人の profiles.id = auth のユーザー ID)。 */
  userId: string;
  /** 定型文のキー (isValidNoticeKey)。 */
  noticeKey: string;
  targetType?: NoticeTargetType | null;
  targetId?: string | null;
}

/**
 * お知らせを 1 件作る。B5 が運営の対応 (moderation_actions) を記録するときに呼ぶ (B8 → B5 の片方向。B8 は B5 を参照しない)。
 * キーが不正なら DB に触れず例外 (プログラムの誤り)。作った行の id を返す。
 */
export async function createModerationNotice(
  supabase: SupabaseClient,
  input: CreateModerationNoticeInput,
): Promise<string> {
  if (!isValidNoticeKey(input.noticeKey)) {
    throw new Error(`Invalid moderation notice key: ${input.noticeKey}`);
  }
  const targetType = input.targetType ?? null;
  const targetId = input.targetId ?? null;
  if (targetType !== null && !NOTICE_TARGET_TYPES.includes(targetType)) {
    throw new Error(`Invalid moderation notice target type: ${String(targetType)}`);
  }
  const { data, error } = await supabase
    .from('moderation_notices')
    .insert({ user_id: input.userId, notice_key: input.noticeKey, target_type: targetType, target_id: targetId })
    .select('id')
    .single();
  if (error) throw error;
  return data.id as string;
}

/** 本人の分だけ、新しい順 (created_at desc, id desc)。has_more 判定のため limit + 1 件まで読む。 */
export async function listModerationNotices(
  supabase: SupabaseClient,
  userId: string,
  options: { limit: number; offset: number; unreadOnly: boolean },
): Promise<{ rows: ModerationNoticeRow[]; hasMore: boolean }> {
  let query = supabase.from('moderation_notices').select(COLUMNS).eq('user_id', userId);
  if (options.unreadOnly) query = query.is('read_at', null);
  const { data, error } = await query
    .order('created_at', { ascending: false })
    .order('id', { ascending: false })
    .range(options.offset, options.offset + options.limit);
  if (error) throw error;
  const all = (data ?? []) as ModerationNoticeRow[];
  return { rows: all.slice(0, options.limit), hasMore: all.length > options.limit };
}

export async function countUnreadModerationNotices(supabase: SupabaseClient, userId: string): Promise<number> {
  const { count, error } = await supabase
    .from('moderation_notices')
    .select('id', { count: 'exact', head: true })
    .eq('user_id', userId)
    .is('read_at', null);
  if (error) throw error;
  return count ?? 0;
}

/**
 * 本人の 1 件を既読にする。何度呼んでも最初の read_at のまま (冪等)。
 * 存在しない・他人の行は null (呼び出し側が 404 NOT_FOUND にする。存在の有無を区別しない)。
 */
export async function markModerationNoticeRead(
  supabase: SupabaseClient,
  userId: string,
  id: string,
  nowIso: string,
): Promise<{ id: string; read_at: string } | null> {
  const { error: updateError } = await supabase
    .from('moderation_notices')
    .update({ read_at: nowIso })
    .eq('id', id)
    .eq('user_id', userId)
    .is('read_at', null);
  if (updateError) throw updateError;

  const { data, error } = await supabase
    .from('moderation_notices')
    .select('id, read_at')
    .eq('id', id)
    .eq('user_id', userId)
    .maybeSingle();
  if (error) throw error;
  if (!data || data.read_at === null) return null;
  return { id: data.id as string, read_at: data.read_at as string };
}

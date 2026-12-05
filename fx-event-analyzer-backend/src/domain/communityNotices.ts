import { formatIsoSeconds } from './notifications.js';

/**
 * 運営からのお知らせ (moderation_notices、B1 の migration 20261202000001)。
 * 本文は持たない: 端末側の定型文のキー (notice_key) だけを返す。個人情報・通報者の情報・理由の自由記述は入れない。
 * 通報者への結果通知は採用しない (K6)。ここは投稿者本人への通知だけ。
 */

export const NOTICE_TARGET_TYPES = ['post', 'comment', 'user', 'poll'] as const;
export type NoticeTargetType = (typeof NOTICE_TARGET_TYPES)[number];

/**
 * 定型文のキー。「対応の種類」または「対応の種類.理由」(理由は列挙: 例 post_removed.spam)。
 * 小文字・数字・_ のみ、理由は . の後ろに 1 つ。長さは DB の CHECK (1〜64) と同じ。
 * 文言の対応表は端末側。未知のキーは端末が汎用の文言にする。
 */
export const NOTICE_KEY_PATTERN = /^[a-z][a-z0-9_]*(\.[a-z0-9_]+)?$/;
export const NOTICE_KEY_MAX_LENGTH = 64;

/** 対応の種類の基本のキー (moderation_actions.action に対応)。理由つきのキーの追加は B5 と端末で合わせる。 */
export const NOTICE_BASE_KEYS = [
  'post_held',
  'post_hidden',
  'post_restored',
  'post_removed',
  'comment_hidden',
  'comment_removed',
  'user_warned',
  'user_suspended',
  'user_banned',
] as const;

export function isValidNoticeKey(key: string): boolean {
  return key.length >= 1 && key.length <= NOTICE_KEY_MAX_LENGTH && NOTICE_KEY_PATTERN.test(key);
}

/** moderation_notices の行 (API に返す列だけ)。 */
export interface ModerationNoticeRow {
  id: string;
  notice_key: string;
  target_type: NoticeTargetType | null;
  target_id: string | null;
  created_at: string;
  read_at: string | null;
}

export type ModerationNoticeItem = ModerationNoticeRow;

export function toNoticeItem(row: ModerationNoticeRow): ModerationNoticeItem {
  return {
    id: row.id,
    notice_key: row.notice_key,
    target_type: row.target_type,
    target_id: row.target_id,
    created_at: formatIsoSeconds(new Date(row.created_at)),
    read_at: row.read_at === null ? null : formatIsoSeconds(new Date(row.read_at)),
  };
}

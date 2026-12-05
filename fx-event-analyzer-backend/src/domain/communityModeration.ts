import type { NoticeTargetType } from './communityNotices.js';

/**
 * Moderation rules and constants (settings, not logic: design_v2_data.txt B.5, first_batch_task_cards.txt B5).
 * Reasons are the six UI categories; the app shows the wording, the API carries these values only.
 */

export const REPORT_REASONS = [
  'SPAM',
  'HARASSMENT',
  'SOLICITATION_FRAUD',
  'PERSONAL_INFO',
  'INAPPROPRIATE',
  'OTHER',
] as const;
export type ReportReason = (typeof REPORT_REASONS)[number];

/** What can be reported (a poll is an official object, not user content). */
export const REPORT_TARGET_TYPES = ['post', 'comment', 'user'] as const;

/** Distinct reporters with open reports that restrict a published post / comment (owner decision K6). */
export const AUTO_RESTRICT_THRESHOLD = 3;

/** Reports one user may file per 24 hours (abuse guard; a setting). */
export const REPORT_DAILY_LIMIT = 20;

/** Reason codes an operator attaches to an action (lower case; they become the notice key suffix). */
export const ACTION_REASON_CODES = [
  'spam',
  'harassment',
  'solicitation_fraud',
  'personal_info',
  'inappropriate',
  'other',
] as const;
export type ActionReasonCode = (typeof ACTION_REASON_CODES)[number];

export const ADMIN_NOTE_MAX_CHARS = 300;

/** The text stored in moderation_actions.reason (at most 300 characters): "<reason_code>[: <note>]". */
export function buildActionReason(reasonCode: ActionReasonCode | undefined, note: string | undefined): string {
  const code = reasonCode ?? 'other';
  const text = note === undefined || note.trim() === '' ? code : `${code}: ${note.trim()}`;
  return [...text].slice(0, ADMIN_NOTE_MAX_CHARS).join('');
}

// ---- notices (B8: createModerationNotice; key scheme baseKey.reason) ----------------------------------------

export type ModerationNoticeAction =
  'hold' | 'hide' | 'remove' | 'restore' | 'approve' | 'warn' | 'mute' | 'suspend' | 'ban';

export interface NoticePlan {
  noticeKey: string;
  targetType: NoticeTargetType;
}

/**
 * Which notice (if any) the author gets for an action. Base keys are B8's NOTICE_BASE_KEYS; the reason suffix is
 * the operator's reason code (or "filter" for a filter hold). No notice for: auto-restriction (it would reveal that
 * reports exist), reinstating a user (no key), and anything for the reporter (owner decision K6).
 */
export function noticeFor(
  action: ModerationNoticeAction,
  target: 'post' | 'comment' | 'user',
  reason: string | undefined,
): NoticePlan | null {
  const withReason = (base: string): string => (reason === undefined ? base : `${base}.${reason}`);
  if (target === 'post') {
    switch (action) {
      case 'hold':
        return { noticeKey: withReason('post_held'), targetType: 'post' };
      case 'hide':
        return { noticeKey: withReason('post_hidden'), targetType: 'post' };
      case 'remove':
        return { noticeKey: withReason('post_removed'), targetType: 'post' };
      case 'restore':
      case 'approve':
        return { noticeKey: 'post_restored', targetType: 'post' };
      default:
        return null;
    }
  }
  if (target === 'comment') {
    switch (action) {
      case 'hide':
        return { noticeKey: withReason('comment_hidden'), targetType: 'comment' };
      case 'remove':
        return { noticeKey: withReason('comment_removed'), targetType: 'comment' };
      default:
        return null;
    }
  }
  switch (action) {
    case 'warn':
      return { noticeKey: withReason('user_warned'), targetType: 'user' };
    case 'mute':
    case 'suspend':
      return { noticeKey: withReason('user_suspended'), targetType: 'user' };
    case 'ban':
      return { noticeKey: withReason('user_banned'), targetType: 'user' };
    default:
      return null;
  }
}

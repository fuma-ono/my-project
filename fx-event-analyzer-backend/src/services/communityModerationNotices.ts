import type { SupabaseClient } from '@supabase/supabase-js';
import type { NoticePlan } from '../domain/communityModeration.js';
import { createModerationNotice } from '../repositories/communityNoticesRepository.js';

/**
 * Tells an author about a moderation action through B8's createModerationNotice (B5 -> B8, one way).
 * `userId` MUST be the author's AUTH user id (community_authors.user_id = profiles.id), never community_authors.id.
 *
 * The moderation action is already recorded (and, for operators, already applied) when this runs, so a failure to
 * create the notice is logged and reported to the caller as `false`; it never undoes or fails the action.
 */

export interface NoticeLogger {
  warn: (object: Record<string, unknown>, message: string) => void;
}

export async function notifyAuthor(
  supabase: SupabaseClient,
  log: NoticeLogger,
  userId: string,
  plan: NoticePlan | null,
  targetId: string,
): Promise<boolean> {
  if (plan === null) return false;
  try {
    await createModerationNotice(supabase, {
      userId,
      noticeKey: plan.noticeKey,
      targetType: plan.targetType,
      targetId,
    });
    return true;
  } catch (error) {
    log.warn(
      {
        event: 'moderation_notice_failed',
        notice_key: plan.noticeKey,
        err: error instanceof Error ? error.message : 'error',
      },
      'could not create the moderation notice',
    );
    return false;
  }
}

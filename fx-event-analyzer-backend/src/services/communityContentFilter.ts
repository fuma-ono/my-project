import type { CommunityContentCheck, CommunityContentContext } from '../authorization/community.js';
import {
  blockingReasonFor,
  evaluateFilter,
  isDuplicateText,
  rejectReasonFor,
  type FilterCategory,
} from '../domain/communityFilter.js';
import { noticeFor } from '../domain/communityModeration.js';
import { ApiError } from '../errors/ApiError.js';
import {
  listRecentAuthorTexts,
  loadFilterVocabulary,
  recordHoldAction,
} from '../repositories/communityModerationRepository.js';
import { notifyAuthor, type NoticeLogger } from './communityModerationNotices.js';

/**
 * B5's content check, registered into B2's content-check registry (src/authorization/community.ts).
 *
 *   create (post / comment):  contact / URL        -> 422 FILTER_CONTACT / FILTER_URL     (rejected)
 *                             same text again      -> 422 FILTER_DUPLICATE                (rejected)
 *                             NG word / assertion  -> created HELD (202); recorded in moderation_actions (action
 *                                                     'hold', actor 'filter'); a post's author gets notice
 *                                                     "post_held.filter" (B8). Hold is for filter hits only.
 *   edit / display name:      any hit              -> 422 (an edit is never held: it would hide the post)
 * The 422 never repeats the matched text. If the vocabulary cannot be read the write is refused with
 * 503 FILTER_UNAVAILABLE (fail closed: an unreadable word list must not turn the filter off).
 */

export interface ContentFilterLogger extends NoticeLogger {
  error: (object: Record<string, unknown>, message: string) => void;
}

const CREATE_OPERATIONS = new Set(['post.create', 'comment.create']);

function filterRejected(reason: string): ApiError {
  return new ApiError('VALIDATION_ERROR', 'This content cannot be posted.', { reason });
}

export function createCommunityContentCheck(log: ContentFilterLogger): CommunityContentCheck {
  return async (context: CommunityContentContext) => {
    let vocabulary;
    try {
      vocabulary = await loadFilterVocabulary(context.supabase);
    } catch (error) {
      log.error(
        {
          event: 'community_filter_unavailable',
          request_id: context.requestId,
          err: error instanceof Error ? error.message : 'error',
        },
        'filter vocabulary could not be read; refusing the write',
      );
      throw new ApiError('SERVICE_UNAVAILABLE', 'Posting is temporarily unavailable.', {
        reason: 'FILTER_UNAVAILABLE',
      });
    }

    const text = context.texts.join('\n');
    const result = evaluateFilter(text, vocabulary);
    const isCreate = CREATE_OPERATIONS.has(context.operation);

    if (result.action === 'REJECT') throw filterRejected(rejectReasonFor(result.categories));
    if (result.action === 'HOLD' && !isCreate) throw filterRejected(blockingReasonFor(result.categories));

    if (isCreate && context.author !== null) {
      const recent = await listRecentAuthorTexts(
        context.supabase,
        context.author.id,
        context.operation === 'post.create' ? 'post' : 'comment',
      );
      if (isDuplicateText(text, recent)) throw filterRejected('FILTER_DUPLICATE');
    }

    if (result.action !== 'HOLD' || context.author === null) return undefined;
    const author = context.author;
    const categories: FilterCategory[] = result.categories;
    return {
      status: 'held' as const,
      afterInsert: async (target) => {
        try {
          await recordHoldAction(context.supabase, target.type, target.id, `filter: ${categories.join(',')}`);
        } catch (error) {
          log.warn(
            {
              event: 'community_hold_record_failed',
              request_id: context.requestId,
              err: error instanceof Error ? error.message : 'error',
            },
            'could not record the hold in moderation_actions',
          );
        }
        // user id = the AUTH id (profiles.id), not community_authors.id
        await notifyAuthor(context.supabase, log, author.user_id, noticeFor('hold', target.type, 'filter'), target.id);
      },
    };
  };
}

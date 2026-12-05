import { z } from 'zod';
import {
  ACTION_REASON_CODES,
  ADMIN_NOTE_MAX_CHARS,
  REPORT_REASONS,
  REPORT_TARGET_TYPES,
} from '../domain/communityModeration.js';
import { DEFAULT_TOKEN_TTL_DAYS, MAX_RESTRICT_DAYS, MAX_TOKEN_TTL_DAYS } from '../domain/communityAdminRoles.js';
import { WRITE_MODES } from '../domain/communityWriteMode.js';
import { charLength } from '../domain/communityPosts.js';

// z.guid() (not z.string().uuid()): seed / DEV ids lack the RFC version bits and would be rejected (W2 precedent).
const uuid = z.guid();

const note = z
  .string()
  .trim()
  .refine((value) => charLength(value) <= ADMIN_NOTE_MAX_CHARS, {
    message: `must be at most ${ADMIN_NOTE_MAX_CHARS} characters`,
  });

/** POST /community/reports. Reasons are the six UI categories. */
export const createReportBodySchema = z
  .object({
    target_type: z.enum(REPORT_TARGET_TYPES),
    target_id: uuid,
    reason: z.enum(REPORT_REASONS),
    note: note.optional(),
  })
  .strict();

/** PUT / DELETE /community/blocks/:user_id. The id is the author's public id (community_authors.id). */
export const blockParamsSchema = z.object({ user_id: uuid }).strict();

/** POST /admin/community/actions. Which combinations are valid is checked by the route (400-class 422). */
export const adminActionBodySchema = z
  .object({
    action: z.enum(['hide', 'remove', 'restore', 'approve', 'dismiss_report', 'warn', 'mute', 'suspend', 'ban']),
    target_type: z.enum(['post', 'comment', 'user']).optional(),
    target_id: uuid.optional(),
    report_id: uuid.optional(),
    /** mute / suspend only. A delegate must give 1 to 7 (checked by the route); the owner may omit it (no expiry). */
    duration_days: z.number().int().min(1).max(MAX_RESTRICT_DAYS).optional(),
    reason_code: z.enum(ACTION_REASON_CODES).optional(),
    note: note.optional(),
  })
  .strict();

/**
 * POST /admin/community/tokens (owner only). The label is a nickname of the delegate, never a name or e-mail address.
 * The scopes are not chosen by the caller: a delegate token always gets the delegate scopes.
 */
export const createTokenBodySchema = z
  .object({
    label: z
      .string()
      .trim()
      .min(1)
      .max(40)
      .refine((value) => !value.includes('@'), { message: 'must not contain an e-mail address' }),
    expires_in_days: z.number().int().min(1).max(MAX_TOKEN_TTL_DAYS).default(DEFAULT_TOKEN_TTL_DAYS),
  })
  .strict();

export const tokenParamsSchema = z.object({ id: uuid }).strict();

/** POST /admin/community/kill-switch. */
export const killSwitchBodySchema = z.object({ write_mode: z.enum(WRITE_MODES) }).strict();

export const adminListQuerySchema = z
  .object({
    limit: z.coerce.number().int().min(1).max(100).default(50),
    offset: z.coerce.number().int().min(0).max(10_000).default(0),
  })
  .strict();

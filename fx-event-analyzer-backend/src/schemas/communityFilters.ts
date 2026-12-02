import { z } from 'zod';
import { isValidTimeZone } from '../domain/timezone.js';

/** 日付の暦日に使うタイムゾーン(IANA)。省略時は東京(アプリの初期値。日付案2)。 */
const displayTimeZoneSchema = z
  .string()
  .min(1)
  .refine(isValidTimeZone, 'must be a valid IANA time zone')
  .default('Asia/Tokyo');

/** GET /community/filters/events?scope=with_posts — scope は必須(将来の値のために明示)。 */
export const filterEventsQuerySchema = z.object({
  scope: z.literal('with_posts'),
  timezone: displayTimeZoneSchema,
});

/** GET /community/predictable-events */
export const predictableEventsQuerySchema = z.object({
  timezone: displayTimeZoneSchema,
});

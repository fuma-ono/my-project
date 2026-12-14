import { z } from 'zod';

/** Only 15m is stored and analysed today (owner spec: 15-minute bars, +-2h around releases). */
export const PRICE_BAND_TIMEFRAMES = ['15m'] as const;
export const PRICE_BAND_DEFAULT_LOOKBACK_DAYS = 14;
export const PRICE_BAND_MAX_LOOKBACK_DAYS = 30;
export const PRICE_BAND_DEFAULT_CANDLE_LIMIT = 400;
export const PRICE_BAND_MAX_CANDLE_LIMIT = 1000;

/** GET /price-bands?pair=USDJPY&timeframe=15m[&lookback_days=14][&limit=400][&min_importance=MEDIUM] */
export const priceBandsQuerySchema = z.object({
  pair: z.string().regex(/^[A-Z]{6}$/, 'pair must be a 6-letter symbol such as USDJPY'),
  timeframe: z.enum(PRICE_BAND_TIMEFRAMES),
  lookback_days: z.coerce
    .number()
    .int()
    .min(1)
    .max(PRICE_BAND_MAX_LOOKBACK_DAYS)
    .default(PRICE_BAND_DEFAULT_LOOKBACK_DAYS),
  limit: z.coerce.number().int().min(1).max(PRICE_BAND_MAX_CANDLE_LIMIT).default(PRICE_BAND_DEFAULT_CANDLE_LIMIT),
  min_importance: z.enum(['HIGH', 'MEDIUM', 'LOW']).default('MEDIUM'),
});

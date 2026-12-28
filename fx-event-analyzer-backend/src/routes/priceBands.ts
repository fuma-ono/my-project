import type { FastifyInstance } from 'fastify';
import { requirePriceBandReal, requirePriceBandRights, PRICE_BAND_FEATURES } from '../authorization/priceBand.js';
import {
  eventReactions,
  REACTION_WINDOW_AFTER_MS,
  REACTION_WINDOW_BEFORE_MS,
} from '../domain/priceBand/eventReaction.js';
import { DEFAULT_ESTIMATE_OPTIONS, estimateBands, HOUR_MS, METHOD_ID } from '../domain/priceBand/estimateBands.js';
import { TWELVEDATA_FREE_INTERNAL_SOURCE_ID } from '../domain/technical/rightsRegistry.js';
import { TIMEFRAME_MS } from '../domain/technical/resample.js';
import { ApiError } from '../errors/ApiError.js';
import { getFxPairBySymbol, listPairReleaseEvents } from '../repositories/priceBandRepository.js';
import { SupabaseBarSource } from '../repositories/technicalBarSource.js';
import { priceBandsQuerySchema } from '../schemas/priceBands.js';

/** Rows read per request (15m: 30 days of a 5-day week is about 2,900 bars). Bounds DB work on the free tier. */
export const PRICE_BAND_MAX_SOURCE_ROWS = 4000;
/** Latest stored bar older than this is reported as STALE_DATA (covers a normal weekend, not a feed outage). */
export const PRICE_BAND_STALE_AFTER_MS = 72 * HOUR_MS;

/**
 * GET /price-bands?pair=USDJPY&timeframe=15m (価格帯分析, real-data path).
 *
 * Returns the newest 15m candles from fx_prices, the past releases (+-2h windows) that move the pair, and
 * deterministic AI-free "estimated" bands (domain/priceBand/estimateBands.ts, method swing_cluster_event_weighted_v1)
 * with the counts that explain each band, plus provenance / as_of / reasons for anything missing.
 *
 * Gate order (nothing below runs before the one above):
 *  1. PRICE_BAND_REAL_ENABLED and PRICE_FEATURES_ENABLED both true, else 404 NOT_FOUND (no DB read). Default OFF.
 *  2. Rights ledger grants chartHistory + keyZones with evidence, else 403 DATA_RIGHTS_UNCONFIRMED (no DB read).
 *  3. Input validation (422), unknown pair (404 FX_PAIR_NOT_FOUND).
 * Read-only: no writes, no provider calls, no LLM.
 */
export function registerPriceBandRoutes(app: FastifyInstance): void {
  app.get('/price-bands', async (request) => {
    requirePriceBandReal(app);
    requirePriceBandRights(app, TWELVEDATA_FREE_INTERNAL_SOURCE_ID);

    const query = priceBandsQuerySchema.parse(request.query);
    const pair = await getFxPairBySymbol(app.supabase, query.pair);
    if (!pair) throw new ApiError('FX_PAIR_NOT_FOUND', 'FX pair not found.');

    const asOfMs = Date.now();
    const fromMs = asOfMs - query.lookback_days * 24 * HOUR_MS;
    const source = new SupabaseBarSource(app.supabase, PRICE_BAND_MAX_SOURCE_ROWS);
    const bars = await source.fetchBars({ pair: pair.id, timeframe: '15m', fromMs, toMs: asOfMs });
    const events = await listPairReleaseEvents(app.supabase, pair, fromMs, asOfMs, query.min_importance);

    const result = estimateBands(bars, events);
    const missing: string[] = [...result.missing];
    if (source.truncated) missing.push('SOURCE_ROW_CAP_HIT');
    const lastBar = bars[bars.length - 1];
    if (lastBar && asOfMs - lastBar.t > PRICE_BAND_STALE_AFTER_MS) missing.push('STALE_DATA');
    const step = TIMEFRAME_MS['15m'];
    let missingBars = 0;
    for (let i = 1; i < bars.length; i++) {
      const skipped = Math.round((bars[i]!.t - bars[i - 1]!.t) / step) - 1;
      // Weekend closure (gap of more than 2 days) is not counted as missing.
      if (skipped > 0 && bars[i]!.t - bars[i - 1]!.t < 2 * 24 * HOUR_MS) missingBars += skipped;
    }
    if (missingBars > 0) missing.push('HAS_GAPS');

    const reactions = eventReactions(bars, events, pair.symbol, asOfMs);
    const candles = bars.slice(-query.limit);
    const entry = app.technicalRightsLedger.find((e) => e.sourceId === source.id)!;
    const iso = (ms: number) => new Date(ms).toISOString();

    return {
      data: {
        fx_pair_id: pair.id,
        symbol: pair.symbol,
        timeframe: query.timeframe,
        as_of: iso(asOfMs),
        candles: candles.map((c) => ({ t: iso(c.t), o: c.o, h: c.h, l: c.l, c: c.c })),
        events: events.map((e) => ({
          event_id: e.id,
          release_at: iso(e.t),
          importance: e.importance,
          name: e.name,
          currency: e.currency,
          window_from: iso(e.t - DEFAULT_ESTIMATE_OPTIONS.windowBeforeMs),
          window_to: iso(e.t + DEFAULT_ESTIMATE_OPTIONS.windowAfterMs),
        })),
        event_reactions: reactions.map((r) => ({
          event_id: r.eventId,
          release_at: iso(r.releaseAt),
          window_from: iso(r.windowFrom),
          window_to: iso(r.windowTo),
          pre_price: r.prePrice,
          post_high: r.postHigh,
          post_low: r.postLow,
          range: r.range,
          range_pips: r.rangePips,
          post_high_pips: r.postHighPips,
          post_low_pips: r.postLowPips,
          post_bar_count: r.postBarCount,
          missing_reasons: r.missing,
        })),
        bands: result.bands.map((b) => ({
          kind: b.kind,
          origin: 'estimated',
          lower: b.lower,
          upper: b.upper,
          center: b.center,
          touches: b.touches,
          high_touches: b.highTouches,
          low_touches: b.lowTouches,
          event_touches: b.eventTouches,
          bar_touches: b.barTouches,
          score: b.score,
          first_t: iso(b.firstT),
          last_t: iso(b.lastT),
        })),
        meta: {
          provenance: {
            method: METHOD_ID,
            llm_used: false,
            data_source: source.id,
            params: {
              fractal_span: DEFAULT_ESTIMATE_OPTIONS.fractalSpan,
              atr_period: DEFAULT_ESTIMATE_OPTIONS.atrPeriod,
              tolerance_atr_mult: DEFAULT_ESTIMATE_OPTIONS.toleranceAtrMult,
              tolerance: result.tolerance,
              min_swings: DEFAULT_ESTIMATE_OPTIONS.minSwings,
              event_weight: DEFAULT_ESTIMATE_OPTIONS.eventWeight,
              window_before_hours: DEFAULT_ESTIMATE_OPTIONS.windowBeforeMs / HOUR_MS,
              window_after_hours: DEFAULT_ESTIMATE_OPTIONS.windowAfterMs / HOUR_MS,
              min_importance: query.min_importance,
              lookback_days: query.lookback_days,
            },
            disclaimer: 'Bands are statistical estimates from past price swings, not trading advice.',
          },
          bar_count: bars.length,
          candle_count: candles.length,
          last_bar_t: lastBar ? iso(lastBar.t) : null,
          missing_bar_count: missingBars,
          source_row_cap_hit: source.truncated,
          swing_count: result.swingCount,
          event_swing_count: result.eventSwingCount,
          event_count: events.length,
          event_reaction_window: {
            before_hours: REACTION_WINDOW_BEFORE_MS / HOUR_MS,
            after_hours: REACTION_WINDOW_AFTER_MS / HOUR_MS,
          },
          event_windows: result.windows.map((w) => ({
            event_id: w.eventId,
            from: iso(w.from),
            to: iso(w.to),
            bar_count: w.barCount,
          })),
          missing_reasons: missing,
          rights_ledger: {
            entry_id: entry.sourceId,
            status: 'confirmed',
            features: [...PRICE_BAND_FEATURES],
            evidence_urls: [
              ...new Set(
                Object.values(entry.rights)
                  .map((r) => r.evidenceUrl)
                  .filter((u): u is string => typeof u === 'string' && u.trim() !== ''),
              ),
            ],
          },
        },
      },
    };
  });
}

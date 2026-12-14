import type { SupabaseClient } from '@supabase/supabase-js';
import type { Importance, ReleaseEvent } from '../domain/priceBand/estimateBands.js';

export interface PriceBandPairRow {
  id: string;
  symbol: string;
  base_currency: string;
  quote_currency: string;
}

export async function getFxPairBySymbol(supabase: SupabaseClient, symbol: string): Promise<PriceBandPairRow | null> {
  const { data, error } = await supabase
    .from('fx_pairs')
    .select('id, symbol, base_currency, quote_currency')
    .eq('symbol', symbol)
    .maybeSingle();
  if (error) throw error;
  return data;
}

const RANK: Record<Importance, number> = { LOW: 0, MEDIUM: 1, HIGH: 2 };
const EVENT_ROW_CAP = 500;

interface EventRow {
  id: string;
  release_datetime: string;
  importance: string;
  economic_indicators:
    | { name?: string | null; display_name?: string | null; currency_code?: string | null }
    | { name?: string | null; display_name?: string | null; currency_code?: string | null }[]
    | null;
}

/**
 * Past releases in [fromMs, toMs) that move this pair: indicator currency is the pair's base or quote currency,
 * release time is EXACT (a date-only / approximate / provisional time cannot anchor a +-2h window), and
 * importance >= minImportance. Reads economic_events only (read-only). Ascending by release time.
 */
export async function listPairReleaseEvents(
  supabase: SupabaseClient,
  pair: Pick<PriceBandPairRow, 'base_currency' | 'quote_currency'>,
  fromMs: number,
  toMs: number,
  minImportance: Importance,
): Promise<ReleaseEvent[]> {
  const { data, error } = await supabase
    .from('economic_events')
    .select('id, release_datetime, importance, economic_indicators!inner(name, display_name, currency_code)')
    .eq('release_datetime_precision', 'EXACT')
    .eq('is_provisional', false)
    .gte('release_datetime', new Date(fromMs).toISOString())
    .lt('release_datetime', new Date(toMs).toISOString())
    .order('release_datetime', { ascending: true })
    .limit(EVENT_ROW_CAP);
  if (error) throw error;
  const currencies = new Set([pair.base_currency, pair.quote_currency]);
  const events: ReleaseEvent[] = [];
  for (const row of (data ?? []) as EventRow[]) {
    const ind = Array.isArray(row.economic_indicators) ? row.economic_indicators[0] : row.economic_indicators;
    const currency = ind?.currency_code ?? null;
    const importance = row.importance as Importance;
    const t = Date.parse(row.release_datetime);
    if (currency === null || !currencies.has(currency)) continue;
    if (!(importance in RANK) || RANK[importance] < RANK[minImportance]) continue;
    if (!Number.isFinite(t)) continue;
    events.push({ id: row.id, t, importance, name: ind?.display_name ?? ind?.name ?? null, currency });
  }
  return events;
}

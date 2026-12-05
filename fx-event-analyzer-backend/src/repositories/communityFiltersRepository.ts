import type { SupabaseClient } from '@supabase/supabase-js';

/** 絞り込み・選択肢の対象にする投稿の状態(公開中だけ。held / restricted / hidden などは数えない)。 */
const COUNTED_POST_STATUS = 'published';
const PAGE_SIZE = 1000;
/** economic_events を id で引くときの 1 回の件数(URL の長さ対策)。 */
const ID_CHUNK = 100;
/** predictable-events の最大件数。 */
export const PREDICTABLE_EVENTS_MAX = 100;

/**
 * 公開中の投稿を `column`(fx_pair_id / event_id)ごとに数える。NULL は除く。
 * posts は B1 のテーブルで、行は B2 以降に入る。0 件でも空の Map を返す。
 * 行をページングして読み、アプリ側で数える(SQL 集計関数は B1 の範囲外)。
 * TODO: ベータの規模向け。投稿が増えたら SQL の集計(view / RPC)に差し替える(この関数だけを置き換える)。
 */
export async function countPublishedPostsBy(
  supabase: SupabaseClient,
  column: 'fx_pair_id' | 'event_id',
): Promise<Map<string, number>> {
  const counts = new Map<string, number>();
  for (let from = 0; ; from += PAGE_SIZE) {
    const { data, error } = await supabase
      .from('posts')
      .select(`id, ${column}`)
      .eq('status', COUNTED_POST_STATUS)
      .order('id', { ascending: true })
      .range(from, from + PAGE_SIZE - 1);
    if (error) throw error;
    const rows = (data ?? []) as unknown as Record<string, string | null>[];
    for (const row of rows) {
      const key = row[column];
      if (key) counts.set(key, (counts.get(key) ?? 0) + 1);
    }
    if (rows.length < PAGE_SIZE) break;
  }
  return counts;
}

export interface FilterEventRow {
  id: string;
  indicator_id: string;
  release_datetime: string;
  release_datetime_precision: string;
  status: string;
  indicator_name: string;
  indicator_display_name: string | null;
  country_code: string;
  currency_code: string;
}

const EVENT_COLUMNS =
  'id, indicator_id, release_datetime, release_datetime_precision, status, economic_indicators!inner(name, display_name, country_code, currency_code)';

function toFilterEventRow(row: Record<string, unknown>): FilterEventRow {
  const indicator = row.economic_indicators as {
    name: string;
    display_name?: string | null;
    country_code: string;
    currency_code: string;
  };
  return {
    id: row.id as string,
    indicator_id: row.indicator_id as string,
    release_datetime: row.release_datetime as string,
    release_datetime_precision: row.release_datetime_precision as string,
    status: row.status as string,
    indicator_name: indicator.name,
    indicator_display_name: indicator.display_name ?? null,
    country_code: indicator.country_code,
    currency_code: indicator.currency_code,
  };
}

/** id のイベント(指標つき)。存在しない id は結果に含まれない。 */
export async function listFilterEventsByIds(
  supabase: SupabaseClient,
  eventIds: readonly string[],
): Promise<FilterEventRow[]> {
  const result: FilterEventRow[] = [];
  for (let i = 0; i < eventIds.length; i += ID_CHUNK) {
    const { data, error } = await supabase
      .from('economic_events')
      .select(EVENT_COLUMNS)
      .in('id', eventIds.slice(i, i + ID_CHUNK));
    if (error) throw error;
    for (const row of data ?? []) result.push(toFilterEventRow(row));
  }
  return result;
}

/**
 * 予想の候補: EXACT・SCHEDULED で、発表が `earliestReleaseUtc` 以後のもの(発表時刻の昇順)。
 * 締切の厳密な判定(now < 発表 - X 分)は domain/communityFilters.ts の isPredictable で行う。
 */
export async function listPredictableCandidates(
  supabase: SupabaseClient,
  earliestReleaseUtc: string,
): Promise<FilterEventRow[]> {
  const { data, error } = await supabase
    .from('economic_events')
    .select(EVENT_COLUMNS)
    .eq('release_datetime_precision', 'EXACT')
    .eq('status', 'SCHEDULED')
    .gte('release_datetime', earliestReleaseUtc)
    .order('release_datetime', { ascending: true })
    .limit(PREDICTABLE_EVENTS_MAX * 2);
  if (error) throw error;
  return (data ?? []).map((row) => toFilterEventRow(row));
}

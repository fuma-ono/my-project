import type { SupabaseClient } from '@supabase/supabase-js';
import type { NewPolicyRate, PolicyRateStore, StoredPolicyRate } from '../ingestion/pipelines/policyRates.js';

/** policy_rates の 1 行(API 用。推定値の列は無い: 表の中身は公式の系列の値だけ)。 */
export interface PolicyRateRow {
  country_code: string;
  rate_type: string;
  effective_on: string;
  rate_percent: number;
  source: string;
  source_url: string;
  source_series: string;
  fetched_at: string;
}

const COLUMNS = 'country_code, rate_type, effective_on, rate_percent, source, source_url, source_series, fetched_at';

/**
 * 変更点を新しい順に最大 `limit` 件。表が無い(migration 未適用)ときは `{ rows: [], tableMissing: true }`
 * (Postgres 42P01 / PostgREST の PGRST205)。それ以外のエラーは投げる(取り込み前と読み取りの失敗を区別する)。
 */
export async function listPolicyRateChanges(
  supabase: SupabaseClient,
  countryCode: string,
  rateType: string,
  limit: number,
): Promise<{ rows: PolicyRateRow[]; tableMissing: boolean }> {
  const { data, error } = await supabase
    .from('policy_rates')
    .select(COLUMNS)
    .eq('country_code', countryCode)
    .eq('rate_type', rateType)
    .order('effective_on', { ascending: false })
    .limit(limit);
  if (error) {
    const code = (error as { code?: string }).code;
    if (code === '42P01' || code === 'PGRST205') return { rows: [], tableMissing: true };
    throw error;
  }
  return {
    rows: ((data ?? []) as PolicyRateRow[]).map((row) => ({ ...row, rate_percent: Number(row.rate_percent) })),
    tableMissing: false,
  };
}

export function createPolicyRateStore(supabase: SupabaseClient): PolicyRateStore {
  return {
    async listPolicyRates(countryCode: string, rateType: string): Promise<StoredPolicyRate[]> {
      const { data, error } = await supabase
        .from('policy_rates')
        .select('effective_on, rate_percent')
        .eq('country_code', countryCode)
        .eq('rate_type', rateType)
        .order('effective_on', { ascending: true })
        .range(0, 9999);
      if (error) throw error;
      return ((data ?? []) as StoredPolicyRate[]).map((row) => ({ ...row, rate_percent: Number(row.rate_percent) }));
    },
    async insertPolicyRates(rows: NewPolicyRate[]): Promise<void> {
      const { error } = await supabase.from('policy_rates').insert(rows);
      if (!error) return;
      if ((error as { code?: string }).code !== '23505') throw error;
      // Another instance inserted some of these rows first (zero-downtime deploy): a unique violation means
      // "already present". Retry row by row, skipping duplicates only; any other error still fails the job.
      for (const row of rows) {
        const { error: rowError } = await supabase.from('policy_rates').insert(row);
        if (rowError && (rowError as { code?: string }).code !== '23505') throw rowError;
      }
    },
  };
}

/**
 * 日銀・ECB の政策金利の変更点 → policy_rates(市場分析 R4a。migration 20261214000001)。
 *
 * 取得元ごとの系列(adapters/policyRateSources.ts の POLICY_RATE_SERIES)を 1 回ずつ取り、変更点だけを入れる。
 * - 値は取得元の系列の値そのまま(推定・補間・他の金利からの計算はしない)。読めない行は入れずに skipped に数える。
 * - 既にある行(同じ country・rate_type・effective_on)は読み直さず飛ばす。値が違えば**変えずに**食い違い(conflicts)として
 *   記録する(行は不変。人が確認して DB を直す。DB のトリガーも更新・削除を拒否する)。
 * - 取れなかった系列・空の応答はエラーとして記録し、何も書かない(次の実行で取り直す。他の系列は続ける)。
 * - 取得元が分かっていて取れないもの(deps.unavailable。例: RBA)は、取りに行かず、理由コード付きの明示的なスキップ
 *   (skip_reasons と details.known_unavailable)として記録する。エラーにしない(= ジョブの結果に響かない)。
 * このジョブに dry-run は無いが、`dryRun: true` を渡すと書き込まず件数だけ数える(ジョブの --dry-run)。
 */
import { policyRateWindowStart } from '../adapters/policyRateSources.js';
import type {
  PolicyRateSeriesResult,
  PolicyRateSeriesSpec,
  UnavailablePolicyRateSource,
} from '../adapters/policyRateSources.js';
import type { JobCounters } from '../runner.js';

export const POLICY_RATES_JOB = 'ingest:policy-rates';
export const POLICY_RATES_LOG_PROVIDER = 'policy_rates_official';

export interface StoredPolicyRate {
  effective_on: string;
  rate_percent: number;
}

export interface NewPolicyRate {
  country_code: string;
  rate_type: string;
  effective_on: string;
  rate_percent: number;
  source: string;
  source_url: string;
  source_series: string;
  fetched_at: string;
}

/** 取り込みが使う policy_rates の読み書き(Supabase 実装は repositories/policyRatesRepository.ts)。 */
export interface PolicyRateStore {
  listPolicyRates(countryCode: string, rateType: string): Promise<StoredPolicyRate[]>;
  insertPolicyRates(rows: NewPolicyRate[]): Promise<void>;
}

export interface PolicyRateIngestDeps {
  store: PolicyRateStore;
  series: readonly PolicyRateSeriesSpec[];
  /** sinceDate = windowed な系列で、記録済みの最新日から割り出した取得の開始日(無ければ全期間) */
  fetchSeries: (spec: PolicyRateSeriesSpec, sinceDate?: string) => Promise<PolicyRateSeriesResult>;
  now?: () => Date;
  dryRun?: boolean;
  /** 取れないと分かっている取得元(エラーではなくスキップとして記録する) */
  unavailable?: readonly UnavailablePolicyRateSource[];
}

export async function ingestPolicyRates(deps: PolicyRateIngestDeps, counters: JobCounters): Promise<void> {
  const fetchedAt = (deps.now?.() ?? new Date()).toISOString();
  for (const source of deps.unavailable ?? []) {
    counters.skip(`${source.countryCode}/${source.rateType}:${source.reasonCode}`);
    counters.note('known_unavailable', {
      series: `${source.countryCode}/${source.rateType}`,
      reason_code: source.reasonCode,
      reason: source.reason,
    });
  }
  for (const spec of deps.series) {
    const label = `${spec.countryCode}/${spec.rateType}`;
    let result: PolicyRateSeriesResult;
    let stored: StoredPolicyRate[] | null = null;
    try {
      let sinceDate: string | undefined;
      if (spec.windowed) {
        stored = await deps.store.listPolicyRates(spec.countryCode, spec.rateType);
        const latest = stored.reduce<string | null>(
          (m, r) => (m === null || r.effective_on > m ? r.effective_on : m),
          null,
        );
        sinceDate = policyRateWindowStart(latest);
      }
      result = await deps.fetchSeries(spec, sinceDate);
    } catch (error) {
      counters.error(`${label}: fetch failed: ${error instanceof Error ? error.message : String(error)}`);
      continue;
    }
    counters.fetched += result.points.length;
    for (const skipped of result.skipped) counters.skip(`${label}:${skipped.reason}`);
    // windowed な系列は、記録済みの行があれば「窓に変更なし」(空)が正常。全期間の取得で空なら異常。
    const emptyIsNormal =
      spec.windowed === true && (stored?.length ?? 0) > 0 && !result.skipped.some((x) => x.reason === 'NO_HEADER');
    if (result.points.length === 0 && emptyIsNormal) continue;
    if (result.points.length === 0) {
      counters.error(`${label}: the source returned no change points (nothing written)`);
      continue;
    }
    const existing = new Map(
      (stored ?? (await deps.store.listPolicyRates(spec.countryCode, spec.rateType))).map((row) => [
        row.effective_on,
        Number(row.rate_percent),
      ]),
    );
    const fresh: NewPolicyRate[] = [];
    for (const point of result.points) {
      const known = existing.get(point.effectiveOn);
      if (known === undefined) {
        fresh.push({
          country_code: spec.countryCode,
          rate_type: spec.rateType,
          effective_on: point.effectiveOn,
          rate_percent: point.ratePercent,
          source: spec.sourceName,
          source_url: spec.sourceUrl,
          source_series: spec.sourceSeries,
          fetched_at: fetchedAt,
        });
      } else if (known !== point.ratePercent) {
        counters.note('conflicts', {
          series: label,
          effective_on: point.effectiveOn,
          db_value: known,
          source_value: point.ratePercent,
        });
        counters.skip(`${label}:CONFLICT`);
      } else {
        counters.skip(`${label}:ALREADY_RECORDED`);
      }
    }
    if (fresh.length === 0) continue;
    if (deps.dryRun) {
      counters.note('dry_run_would_insert', { series: label, count: fresh.length, latest: fresh[fresh.length - 1] });
      continue;
    }
    try {
      await deps.store.insertPolicyRates(fresh);
      counters.success += fresh.length;
    } catch (error) {
      counters.error(`${label}: insert failed: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
}

/**
 * 予定に「結果の値」が出るか(HQ指示 2026-10-27「予定データは実績値が未取得であることを区別できるように」、
 * 設計 fx-dev-records 2026-10-27-calendar-gap/schedule-only-design.md 2章、実装 2026-10-28)。
 *
 * - VALUE: 結果の値が出る指標(CPI・雇用統計など)。発表時刻を過ぎて data_status が PENDING なら「結果待ち」
 *   (値はまだ取り込まれていない。値を推測で埋めることはしない)。FOMC の会合も VALUE(政策金利を記録すると
 *   会合は RELEASED・AVAILABLE になり「結果待ち」は消える。記録前は発表後も「結果待ち」)
 * - NONE: 結果の値が出ない予定(FOMC議事要旨)。発表時刻を過ぎたら「公表済み」(結果の欄は出さない)。
 *   通知の文面は「公表の N 分前」(「発表」と書かない)
 *
 * 指標ごとの設定はコードで持つ(コードレビューの対象。DB は変えない)。値の出ない指標を増やすときは、ここに code を足し、
 * api-design の result_type の説明と、iOS の「公表済み」の表示の対象を合わせて直す。
 */
export type ResultType = 'VALUE' | 'NONE';

/** 結果の値が出ない指標(economic_indicators.code)。 */
export const RESULT_TYPE_NONE_INDICATORS: ReadonlySet<string> = new Set([
  'US_FOMC_MINUTES',
  // 日銀・ECB の会合の日程(HQ指示 2026-11-25/26): 日程だけで、政策金利の決定値・予想・結果は持たない。
  'BOJ_RATE',
  'EU_ECB_RATE',
  // 英国・豪州・カナダの会合の日程(オーナー指示 2026-12-22): 日程だけで、決定値は持たない。
  'GB_BOE_RATE',
  'AU_RBA_RATE',
  'CA_BOC_RATE',
]);

export function resultTypeForIndicator(code: string | null | undefined): ResultType {
  return code && RESULT_TYPE_NONE_INDICATORS.has(code) ? 'NONE' : 'VALUE';
}

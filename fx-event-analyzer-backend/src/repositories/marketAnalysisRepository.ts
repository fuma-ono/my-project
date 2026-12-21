import type { SupabaseClient } from '@supabase/supabase-js';
import type { MacroInput, PolicyInputRow } from '../domain/marketAnalysis.js';
import { buildEventMeeting, isMeetingProvider } from '../domain/meetingDisplay.js';
import { getEventMeetingRow, listRecordedFomcMeetings } from './eventsRepository.js';
import { listPolicyRateChanges } from './policyRatesRepository.js';

/**
 * 市場分析 API の読み取り(R4a)。書き込みは無い。表が無い環境(policy_rates 未適用)は「取り込み前」として扱い、
 * それ以外の読み取りの失敗は呼び出し側(セクションごとの TEMPORARILY_UNAVAILABLE)へ投げる。
 */
export interface IndicatorBrief {
  id: string;
  code: string;
  unit: string | null;
  source: string | null;
  source_url: string | null;
}

export async function getIndicatorBriefs(
  supabase: SupabaseClient,
  codes: readonly string[],
): Promise<Map<string, IndicatorBrief>> {
  const { data, error } = await supabase
    .from('economic_indicators')
    .select('id, code, unit, source, source_url')
    .in('code', [...codes]);
  if (error) throw error;
  return new Map(((data ?? []) as IndicatorBrief[]).map((row) => [row.code, row]));
}

interface SnapshotColumns {
  snapshot_type: string;
  actual: number | string | null;
  previous: number | string | null;
  source: string | null;
  source_url: string | null;
  captured_at: string | null;
  verification_source: string | null;
}

const toNumber = (value: number | string | null | undefined): number | null =>
  value === null || value === undefined ? null : Number(value);

/** '<系列>@<対象期間>'(verification_source)の対象期間が 'YYYY-MM' / 'YYYY' の形のときだけ返す。 */
export function referencePeriodOf(verificationSource: string | null): string | null {
  const period = verificationSource?.split('@')[1]?.trim();
  return period && /^\d{4}(-\d{2})?$/.test(period) ? period : null;
}

/** 発表済み(RELEASED)の最新の行。発表済みの行が無ければ latest = null。 */
export async function getLatestReleasedReading(supabase: SupabaseClient, brief: IndicatorBrief): Promise<MacroInput> {
  const { data, error } = await supabase
    .from('economic_events')
    .select(
      'release_datetime, event_snapshots(snapshot_type, actual, previous, source, source_url, captured_at, verification_source)',
    )
    .eq('indicator_id', brief.id)
    .eq('status', 'RELEASED')
    .order('release_datetime', { ascending: false })
    .limit(1);
  if (error) throw error;
  const row = (data ?? [])[0] as { release_datetime: string; event_snapshots: SnapshotColumns[] | null } | undefined;
  const base = { indicatorCode: brief.code, unit: brief.unit, sourceName: brief.source, sourceUrl: brief.source_url };
  if (!row) return { ...base, latest: null };
  const snapshot = (row.event_snapshots ?? []).find((entry) => entry.snapshot_type === 'RELEASE') ?? null;
  return {
    ...base,
    latest: {
      releaseDatetime: row.release_datetime,
      actual: toNumber(snapshot?.actual),
      previous: toNumber(snapshot?.previous),
      snapshotSource: snapshot?.source ?? null,
      snapshotSourceUrl: snapshot?.source_url ?? null,
      capturedAt: snapshot?.captured_at ?? null,
      referencePeriod: referencePeriodOf(snapshot?.verification_source ?? null),
    },
  };
}

/** 経済指標の次回の発表予定(SCHEDULED で今以降の最も近い 1 件)。無ければ null。 */
export async function getNextScheduledRelease(
  supabase: SupabaseClient,
  brief: IndicatorBrief,
  now: Date,
): Promise<{ releaseDatetime: string; precision: string; isProvisional: boolean } | null> {
  const { data, error } = await supabase
    .from('economic_events')
    .select('release_datetime, release_datetime_precision, is_provisional')
    .eq('indicator_id', brief.id)
    .eq('status', 'SCHEDULED')
    .gte('release_datetime', now.toISOString())
    .order('release_datetime', { ascending: true })
    .limit(1);
  if (error) throw error;
  const row = (data ?? [])[0] as
    { release_datetime: string; release_datetime_precision: string | null; is_provisional: boolean | null } | undefined;
  if (!row) return null;
  return {
    releaseDatetime: row.release_datetime,
    precision: row.release_datetime_precision ?? 'EXACT',
    isProvisional: row.is_provisional === true,
  };
}

/** 次の会合(予定の状態で、今以降で最も近いもの)。日銀・ECB は会合の期間も読む。 */
export async function getNextMeetingEvent(
  supabase: SupabaseClient,
  brief: IndicatorBrief,
  now: Date,
): Promise<{
  releaseDatetime: string;
  precision: string;
  isProvisional: boolean;
  updatedAt: string | null;
  meeting: { start_date: string; end_date: string } | null;
  sourceName: string;
  sourceUrl: string | null;
} | null> {
  const { data, error } = await supabase
    .from('economic_events')
    .select('id, provider, release_datetime, release_datetime_precision, is_provisional, updated_at')
    .eq('indicator_id', brief.id)
    .eq('status', 'SCHEDULED')
    .gte('release_datetime', now.toISOString())
    .order('release_datetime', { ascending: true })
    .limit(1);
  if (error) throw error;
  const row = (data ?? [])[0] as
    | {
        id: string;
        provider: string | null;
        release_datetime: string;
        release_datetime_precision: string;
        is_provisional: boolean | null;
        updated_at: string | null;
      }
    | undefined;
  if (!row) return null;
  let meeting = null;
  if (isMeetingProvider(row.provider)) {
    const meetingRow = await getEventMeetingRow(supabase, row.id);
    meeting = buildEventMeeting(row.provider, meetingRow);
  }
  return {
    releaseDatetime: row.release_datetime,
    precision: row.release_datetime_precision,
    isProvisional: row.is_provisional === true,
    updatedAt: row.updated_at,
    meeting: meeting ? { start_date: meeting.start_date, end_date: meeting.end_date } : null,
    sourceName: meeting?.source_name ?? brief.source ?? '(出典なし)',
    sourceUrl: meeting?.source_url ?? brief.source_url,
  };
}

/** policy_rates の変更点(新しい順)。表が無い・行が無いときは rows = []。 */
export async function getPolicyRateRows(
  supabase: SupabaseClient,
  countryCode: string,
  rateType: string,
  limit: number,
): Promise<{ rows: PolicyInputRow[]; tableMissing: boolean }> {
  const { rows, tableMissing } = await listPolicyRateChanges(supabase, countryCode, rateType, limit);
  return {
    tableMissing,
    rows: rows.map((row) => ({
      effectiveOn: row.effective_on,
      value: { kind: 'POINT' as const, percent: row.rate_percent },
      sourceName: row.source,
      sourceUrl: row.source_url,
      fetchedAt: row.fetched_at,
    })),
  };
}

/** FOMC の記録済みの決定(新しい会合から `limit` 件)。誘導目標レンジの下限・上限は別々のまま。 */
export async function getFomcDecisionRows(
  supabase: SupabaseClient,
  fomcIndicatorId: string,
  limit: number,
): Promise<{ rows: PolicyInputRow[]; totalRecorded: number }> {
  const meetings = await listRecordedFomcMeetings(supabase, fomcIndicatorId);
  const top = meetings.slice(0, limit);
  if (top.length === 0) return { rows: [], totalRecorded: 0 };
  const { data, error } = await supabase
    .from('fomc_policy_decisions')
    .select('event_id, target_range_lower, target_range_upper, effective_date, source, source_url, fetched_at')
    .in(
      'event_id',
      top.map((meeting) => meeting.event_id),
    );
  if (error) throw error;
  const byEvent = new Map(
    ((data ?? []) as Record<string, unknown>[]).map((row) => [row.event_id as string, row] as const),
  );
  const rows: PolicyInputRow[] = [];
  for (const meeting of top) {
    const row = byEvent.get(meeting.event_id);
    if (!row) continue;
    rows.push({
      effectiveOn: row.effective_date as string,
      value: {
        kind: 'RANGE',
        lower_percent: Number(row.target_range_lower),
        upper_percent: Number(row.target_range_upper),
      },
      sourceName: row.source as string,
      sourceUrl: row.source_url as string,
      fetchedAt: row.fetched_at as string,
    });
  }
  return { rows, totalRecorded: meetings.length };
}

import type { SupabaseClient } from '@supabase/supabase-js';
import {
  DATA_QUALITY_JOB,
  type DataQualityReader,
  type GuardBlockEntry,
  type IndicatorInfo,
  type JobLogEntry,
  type PolicyRatePoint,
  type ScheduledEventInfo,
} from '../ingestion/dataQuality.js';
import { INGEST_GUARD_MARKER } from '../ingestion/ingestGuard.js';
import type { StatusReader } from '../ingestion/systemStatus.js';
import { createIngestionLogReader } from './ingestionRepository.js';

const PAGE_SIZE = 1000;

interface Page {
  data: unknown[] | null;
  error: unknown;
}

async function allPages<T>(page: (from: number, to: number) => PromiseLike<Page>): Promise<T[]> {
  const rows: T[] = [];
  for (let offset = 0; ; offset += PAGE_SIZE) {
    const { data, error } = await page(offset, offset + PAGE_SIZE - 1);
    if (error) throw error instanceof Error ? error : new Error(JSON.stringify(error));
    const chunk = (data ?? []) as T[];
    rows.push(...chunk);
    if (chunk.length < PAGE_SIZE) return rows;
  }
}

function embeddedCode(value: unknown): string | null {
  const one = Array.isArray(value) ? value[0] : value;
  const code = (one as { code?: unknown } | null | undefined)?.code;
  return typeof code === 'string' ? code : null;
}

/** READ-ONLY queries for the data-quality job (ingest:data-quality-check). */
export function createDataQualityReader(supabase: SupabaseClient): DataQualityReader {
  return {
    async listIndicators(): Promise<IndicatorInfo[]> {
      return allPages<IndicatorInfo>((from, to) =>
        supabase
          .from('economic_indicators')
          .select('code, country_code, frequency, is_active')
          .order('code', { ascending: true })
          .range(from, to),
      );
    },

    async listScheduledEvents(fromIso: string, toIso: string): Promise<ScheduledEventInfo[]> {
      const rows = await allPages<{ release_datetime: string; economic_indicators: unknown }>((from, to) =>
        supabase
          .from('economic_events')
          .select('release_datetime, economic_indicators!inner(code)')
          .eq('status', 'SCHEDULED')
          .gte('release_datetime', fromIso)
          .lt('release_datetime', toIso)
          .order('release_datetime', { ascending: true })
          .order('id', { ascending: true })
          .range(from, to),
      );
      const out: ScheduledEventInfo[] = [];
      for (const r of rows) {
        const code = embeddedCode(r.economic_indicators);
        if (code) out.push({ indicator_code: code, release_datetime: r.release_datetime });
      }
      return out;
    },

    async countEvents(): Promise<number> {
      const { count, error } = await supabase.from('economic_events').select('id', { count: 'exact', head: true });
      if (error) throw error;
      return count ?? 0;
    },

    async listPolicyRates(): Promise<PolicyRatePoint[]> {
      const rows = await allPages<PolicyRatePoint>((from, to) =>
        supabase
          .from('policy_rates')
          .select('country_code, rate_type, effective_on, rate_percent')
          .order('country_code', { ascending: true })
          .order('rate_type', { ascending: true })
          .order('effective_on', { ascending: true })
          .range(from, to),
      );
      return rows.map((r) => ({ ...r, rate_percent: Number(r.rate_percent) }));
    },

    async listJobLogs(sinceIso: string): Promise<JobLogEntry[]> {
      return allPages<JobLogEntry>((from, to) =>
        supabase
          .from('ingestion_logs')
          .select('job, status, started_at, completed_at')
          .not('job', 'is', null)
          .gte('started_at', sinceIso)
          .order('started_at', { ascending: false })
          .range(from, to),
      );
    },

    async listGuardBlocks(sinceIso: string): Promise<GuardBlockEntry[]> {
      return allPages<GuardBlockEntry>((from, to) =>
        supabase
          .from('ingestion_logs')
          .select('job, started_at')
          .not('job', 'is', null)
          .like('error_message', `%${INGEST_GUARD_MARKER}%`)
          .gte('started_at', sinceIso)
          .order('started_at', { ascending: false })
          .range(from, to),
      );
    },

    async previousRunDetails(): Promise<Record<string, unknown> | null> {
      const { data, error } = await supabase
        .from('ingestion_logs')
        .select('details')
        .eq('job', DATA_QUALITY_JOB)
        .order('started_at', { ascending: false })
        .limit(5);
      if (error) throw error;
      for (const row of (data ?? []) as { details: Record<string, unknown> | null }[]) {
        if (row.details && typeof row.details === 'object' && 'totals' in row.details) return row.details;
      }
      return null;
    },
  };
}

/** READ-ONLY queries behind GET /status. */
export function createStatusReader(supabase: SupabaseClient): StatusReader {
  return {
    async latestDataQualityRun() {
      const { data, error } = await supabase
        .from('ingestion_logs')
        .select('completed_at, details')
        .eq('job', DATA_QUALITY_JOB)
        .not('completed_at', 'is', null)
        .order('completed_at', { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data ?? null;
    },
    async latestSuccessByJob(jobs) {
      const reader = createIngestionLogReader(supabase);
      const entries = await Promise.all(jobs.map(async (job) => [job, await reader.latestSuccessAt(job)] as const));
      return Object.fromEntries(entries);
    },
  };
}

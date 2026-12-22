/**
 * The schedule-ingestion jobs as plain functions, shared by the CLI entry points (src/jobs/ingest*.ts) and the
 * in-process scheduler (inProcessScheduler.ts). Every one of them reads a code table / rule and writes only
 * economic_events schedule rows (idempotent upserts); none calls a paid API, an LLM or needs a secret.
 * (The policy-rates job additionally fetches official key-less CSV series (BoJ, ECB, BoE, BoC) and appends to policy_rates;
 * it needs the policy-rate store the scheduler is given.)
 * (The FOMC job additionally reads the public federalreserve.gov calendar.json, key-less and failure-tolerant.)
 * Each function records its ingestion_logs row through runIngestionJob.
 */
import { fetchFrbFomcMinutes } from './adapters/frbCalendar.js';
import { BOJ_ECB_SCHEDULES } from './mappings/centralBankSchedule.js';
import { GB_AU_CA_SCHEDULES } from './mappings/gbAuCaSchedule.js';
import { ingestFomcMinutesSchedule, ingestFomcSchedule, FOMC_SCHEDULE_PROVIDER } from './pipelines/fomcSchedule.js';
import { ingestInitialClaimsSchedule } from './pipelines/initialClaimsSchedule.js';
import { JP_CPI_SCHEDULE_PROVIDER, ingestJpCpiSchedule } from './pipelines/jpCpiSchedule.js';
import { ingestOfficialScheduleTables } from './pipelines/officialScheduleTable.js';
import { RETAIL_SALES_SCHEDULE_PROVIDER, ingestRetailSalesSchedule } from './pipelines/retailSalesSchedule.js';
import { INITIAL_CLAIMS_SCHEDULE_PROVIDER } from './mappings/initialClaimsSchedule.js';
import { MORE_GLOBAL_SCHEDULES } from './mappings/moreGlobalSchedules.js';
import { usMoreScheduleTables } from './mappings/usMoreSchedules.js';
import {
  fetchPolicyRateSeries,
  KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
  POLICY_RATE_SERIES,
} from './adapters/policyRateSources.js';
import {
  ingestPolicyRates,
  POLICY_RATES_JOB,
  POLICY_RATES_LOG_PROVIDER,
  type PolicyRateStore,
} from './pipelines/policyRates.js';
import {
  DATA_QUALITY_JOB,
  DATA_QUALITY_LOG_PROVIDER,
  runDataQualityCheck,
  type DataQualityReader,
} from './dataQuality.js';
import { JobCounters, runIngestionJob, type JobResult } from './runner.js';
import type { IngestionStore } from './store.js';

export async function runRetailSalesScheduleJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: RETAIL_SALES_SCHEDULE_PROVIDER, dataType: 'ECONOMIC_EVENT', job: 'ingest:retail-sales-schedule' },
    async (counters) => {
      await ingestRetailSalesSchedule({ store }, counters);
    },
  );
}

export async function runFomcScheduleJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: FOMC_SCHEDULE_PROVIDER, dataType: 'ECONOMIC_EVENT', job: 'ingest:fomc-schedule' },
    async (counters) => {
      await ingestFomcSchedule({ store }, counters);
      const minutesCounters = new JobCounters();
      const minutes = await ingestFomcMinutesSchedule(
        { store, fetchMinutes: () => fetchFrbFomcMinutes() },
        minutesCounters,
      );
      counters.fetched += minutesCounters.fetched;
      counters.success += minutesCounters.success;
      for (const message of minutesCounters.errorMessages) counters.error(`minutes: ${message}`);
      counters.details.minutes = {
        ...minutes,
        skipped: minutesCounters.skipReasons,
        official_feed: minutesCounters.details.official_feed,
        official_feed_conflicts: minutesCounters.details.official_feed_conflicts ?? [],
      };
    },
  );
}

export async function runBojEcbScheduleJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: 'boj_ecb_meeting_schedules', dataType: 'ECONOMIC_EVENT', job: 'ingest:boj-ecb-schedule' },
    async (counters) => {
      await ingestOfficialScheduleTables({ store, tables: BOJ_ECB_SCHEDULES }, counters);
    },
  );
}

export async function runJpCpiScheduleJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: JP_CPI_SCHEDULE_PROVIDER, dataType: 'ECONOMIC_EVENT', job: 'ingest:jp-cpi-schedule' },
    async (counters) => {
      await ingestJpCpiSchedule({ store }, counters);
    },
  );
}

export async function runGbAuCaSchedulesJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: 'official_schedule_tables', dataType: 'ECONOMIC_EVENT', job: 'ingest:gb-au-ca-schedules' },
    async (counters) => {
      await ingestOfficialScheduleTables({ store, tables: GB_AU_CA_SCHEDULES }, counters);
    },
  );
}

export async function runInitialClaimsScheduleJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: INITIAL_CLAIMS_SCHEDULE_PROVIDER, dataType: 'ECONOMIC_EVENT', job: 'ingest:initial-claims-schedule' },
    async (counters) => {
      await ingestInitialClaimsSchedule({ store }, counters);
    },
  );
}

export const US_MORE_SCHEDULES_PROVIDER = 'official_us_more_schedules';

/** ISM manufacturing / services (rule), BEA GDP / PCE / core PCE and Census durable goods (tables). */
export async function runUsMoreSchedulesJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: US_MORE_SCHEDULES_PROVIDER, dataType: 'ECONOMIC_EVENT', job: 'ingest:us-more-schedules' },
    async (counters) => {
      await ingestOfficialScheduleTables({ store, tables: usMoreScheduleTables(new Date()) }, counters);
    },
  );
}

export const MORE_GLOBAL_SCHEDULES_PROVIDER = 'official_more_global_schedules';

/** JP unemployment / JP GDP / EU GDP / US consumer sentiment, and BoE / RBA / BoC meeting dates (tables). */
export async function runMoreGlobalSchedulesJob(store: IngestionStore): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: MORE_GLOBAL_SCHEDULES_PROVIDER, dataType: 'ECONOMIC_EVENT', job: 'ingest:more-global-schedules' },
    async (counters) => {
      await ingestOfficialScheduleTables({ store, tables: MORE_GLOBAL_SCHEDULES }, counters);
    },
  );
}

/** Dependencies only some jobs need (the scheduler passes what server.ts built). */
export interface ScheduledJobExtras {
  policyRateStore?: PolicyRateStore;
  dataQualityReader?: DataQualityReader;
}

/**
 * Policy-rate change points (BoJ, ECB, BoE, BoC) from official key-less sources into policy_rates (append-only).
 * Unlike the table jobs this one fetches over HTTP; a failed series is an error for that series only.
 * Without a policy-rate store (not wired) the job records a failure and does nothing.
 */
export async function runPolicyRatesJob(store: IngestionStore, extras: ScheduledJobExtras = {}): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: POLICY_RATES_LOG_PROVIDER, dataType: 'ECONOMIC_EVENT', job: POLICY_RATES_JOB },
    async (counters) => {
      if (!extras.policyRateStore) {
        counters.error('policy_rates store is not available (nothing written)');
        return;
      }
      await ingestPolicyRates(
        {
          store: extras.policyRateStore,
          series: POLICY_RATE_SERIES,
          unavailable: KNOWN_UNAVAILABLE_POLICY_RATE_SOURCES,
          fetchSeries: (spec, sinceDate) => fetchPolicyRateSeries(spec, {}, sinceDate),
        },
        counters,
      );
    },
  );
}

/**
 * Data-quality checks (src/ingestion/dataQuality.ts): READ-ONLY against the data tables; its only write is its own
 * ingestion_logs row (check results + totals, read by GET /status). Without a reader the job records a failure.
 */
export async function runDataQualityCheckJob(
  store: IngestionStore,
  extras: ScheduledJobExtras = {},
): Promise<JobResult> {
  return runIngestionJob(
    store,
    { provider: DATA_QUALITY_LOG_PROVIDER, dataType: 'OTHER', job: DATA_QUALITY_JOB },
    async (counters) => {
      if (!extras.dataQualityReader) {
        counters.error('data-quality reader is not available (nothing checked)');
        return;
      }
      await runDataQualityCheck(extras.dataQualityReader, counters);
    },
  );
}

export interface ScheduledJobDef {
  /** ingestion_logs.job — also what the "recent success" check looks up. */
  job: string;
  run: (store: IngestionStore, extras?: ScheduledJobExtras) => Promise<JobResult>;
}

/** Jobs the in-process scheduler runs, in order. */
export const SCHEDULE_JOBS: readonly ScheduledJobDef[] = [
  { job: 'ingest:retail-sales-schedule', run: runRetailSalesScheduleJob },
  { job: 'ingest:fomc-schedule', run: runFomcScheduleJob },
  { job: 'ingest:boj-ecb-schedule', run: runBojEcbScheduleJob },
  { job: 'ingest:jp-cpi-schedule', run: runJpCpiScheduleJob },
  { job: 'ingest:gb-au-ca-schedules', run: runGbAuCaSchedulesJob },
  { job: 'ingest:initial-claims-schedule', run: runInitialClaimsScheduleJob },
  { job: 'ingest:us-more-schedules', run: runUsMoreSchedulesJob },
  { job: 'ingest:more-global-schedules', run: runMoreGlobalSchedulesJob },
  { job: POLICY_RATES_JOB, run: runPolicyRatesJob },
  // Last: it judges the data the jobs above just wrote.
  { job: DATA_QUALITY_JOB, run: runDataQualityCheckJob },
];

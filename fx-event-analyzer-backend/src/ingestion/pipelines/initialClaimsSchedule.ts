/**
 * US_INITIAL_CLAIMS(米新規失業保険申請件数、週次)の発表予定 → economic_events。表は規則から生成する
 * (mappings/initialClaimsSchedule.ts)。書き込みの決まり(冪等・過去の行は変えない・RELEASED は変えない・消さない)は
 * 他の表方式と同じ ingestOfficialScheduleTables を使う。外部へのアクセスは無い。値は入れない。
 */
import { initialClaimsScheduleTable } from '../mappings/initialClaimsSchedule.js';
import type { JobCounters } from '../runner.js';
import type { IngestionStore } from '../store.js';
import { ingestOfficialScheduleTables, type OfficialScheduleResult } from './officialScheduleTable.js';

export async function ingestInitialClaimsSchedule(
  deps: { store: IngestionStore; now?: () => Date; dryRun?: boolean },
  counters: JobCounters,
): Promise<OfficialScheduleResult> {
  const now = deps.now?.() ?? new Date();
  return ingestOfficialScheduleTables(
    {
      store: deps.store,
      tables: [initialClaimsScheduleTable(now)],
      now: () => now,
      ...(deps.dryRun === undefined ? {} : { dryRun: deps.dryRun }),
    },
    counters,
  );
}

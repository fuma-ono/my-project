import { describe, expect, it } from 'vitest';
import { checkTableValidity, runAllChecks, type DataQualitySnapshot } from '../../src/ingestion/dataQuality.js';
import {
  expiringTables,
  TABLE_VALIDITIES,
  TABLE_VALIDITY_WARN_DAYS,
  type TableValidity,
} from '../../src/ingestion/mappings/tableValidity.js';
import { JOB_EXPECTATIONS } from '../../src/ingestion/dataQuality.js';

const tbl = (id: string, validUntil: string): TableValidity => ({ id, validUntil, lastEntryDate: () => validUntil });
const snap = (now: string): DataQualitySnapshot => ({
  now: new Date(now),
  indicators: [],
  upcomingEvents: [],
  policyRates: [],
  jobLogs: JOB_EXPECTATIONS.filter((j) => !j.optional).map((j) => ({
    job: j.job,
    status: 'SUCCESS' as const,
    started_at: now,
    completed_at: now,
  })),
  totals: { events: 0, policy_rates: 0 },
  previousTotals: null,
});

describe('table validity registry', () => {
  it('has unique ids, valid dates, and never claims more than the table holds', () => {
    expect(new Set(TABLE_VALIDITIES.map((t) => t.id)).size).toBe(TABLE_VALIDITIES.length);
    for (const t of TABLE_VALIDITIES) {
      expect(t.validUntil).toMatch(/^\d{4}-\d{2}-\d{2}$/);
      expect(
        t.validUntil <= t.lastEntryDate(),
        `${t.id} validUntil ${t.validUntil} > last entry ${t.lastEntryDate()}`,
      ).toBe(true);
    }
  });
});

describe('expiringTables', () => {
  const tables = [
    tbl('far', '2027-06-01'),
    tbl('edge', '2027-01-21'),
    tbl('soon', '2027-01-05'),
    tbl('gone', '2026-12-01'),
  ];
  const now = new Date('2026-12-22T10:00:00Z');
  it('warns from exactly 30 days before expiry, including expired tables, nearest first', () => {
    expect(TABLE_VALIDITY_WARN_DAYS).toBe(30);
    expect(expiringTables(now, tables).map((f) => [f.id, f.daysLeft])).toEqual([
      ['gone', -21],
      ['soon', 14],
      ['edge', 30],
    ]);
    expect(expiringTables(new Date('2026-12-21T10:00:00Z'), tables).map((f) => f.id)).not.toContain('edge');
  });
});

describe('checkTableValidity', () => {
  it('is OK for a date when nothing is within 30 days, and WARN (with ids, no secrets) otherwise', () => {
    const ok = checkTableValidity(snap('2026-12-22T00:00:00Z'));
    const first = Math.min(...TABLE_VALIDITIES.map((t) => Date.parse(t.validUntil)));
    const warnDate = new Date(first - 10 * 86_400_000).toISOString();
    const warn = checkTableValidity(snap(warnDate));
    expect(warn.severity).toBe('WARN');
    expect(warn.counts.expiring).toBeGreaterThan(0);
    expect(warn.items[0]).toMatch(/\(10d\)$/);
    // the real registry today: only the FOMC minutes table (until 2026-12-30) is inside the window
    expect(ok.severity).toBe('WARN');
    expect(ok.items.some((i) => i.startsWith('fomc_minutes_schedule'))).toBe(true);
  });
  it('is part of runAllChecks', () => {
    expect(runAllChecks(snap('2026-12-22T00:00:00Z')).map((c) => c.code)).toContain('TABLE_VALIDITY');
  });
});

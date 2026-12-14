import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/** policy_rates の migration(20261214000001)の静的な確認。DB は使わない。実行の確認は CI の supabase db reset。 */
const path = fileURLToPath(new URL('../../supabase/migrations/20261214000001_policy_rates.sql', import.meta.url));
const sql = readFileSync(path, 'utf8')
  .replace(/\r\n/g, '\n')
  .split('\n')
  .map((line) => line.replace(/--.*$/, ''))
  .join('\n');

describe('policy_rates migration (static)', () => {
  it('creates only the policy_rates table, its index, trigger and function (no other table is touched)', () => {
    expect(sql).toMatch(/create table if not exists policy_rates\b/);
    expect(sql).not.toMatch(/\bdrop\b|alter\s+table\s+(?!public\.policy_rates)(?!policy_rates)/i);
    expect(sql).not.toMatch(/\breferences\s+\w+\s*\(/i);
  });

  it('keeps one row per country, type and effective date, and carries provenance columns but no estimate columns', () => {
    expect(sql).toMatch(/unique \(country_code, rate_type, effective_on\)/);
    for (const column of [
      'source text not null',
      'source_url text not null',
      'source_series text not null',
      'fetched_at timestamptz not null',
    ]) {
      expect(sql).toContain(column);
    }
    expect(sql).not.toMatch(/estimate|forecast|probab/i);
  });

  it('is closed like the community tables: RLS on, no policy, anon/authenticated revoked, service_role select+insert only', () => {
    expect(sql).toMatch(/alter table policy_rates enable row level security/);
    expect(sql).not.toMatch(/create policy/i);
    expect(sql).toMatch(/revoke all on table policy_rates from public, anon, authenticated/);
    expect(sql).toMatch(/grant select, insert on table policy_rates to service_role/);
    expect(sql).not.toMatch(/grant [^;]*(update|delete|all)[^;]*to/i);
  });

  it('makes recorded values immutable', () => {
    expect(sql).toMatch(/before update or delete on policy_rates/);
    expect(sql).toMatch(/raise exception 'policy_rates: a recorded value is immutable/);
  });
});

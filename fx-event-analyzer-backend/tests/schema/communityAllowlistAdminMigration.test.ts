import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/** B10b-2 migration (20261202000004_community_allowlist_admin.sql): static checks only. Applying it is the CI integration job. */
const path = fileURLToPath(
  new URL('../../supabase/migrations/20261202000004_community_allowlist_admin.sql', import.meta.url),
);
const raw = readFileSync(path, 'utf8');
const sql = raw
  .replace(/\r\n/g, '\n')
  .split('\n')
  .map((line) => line.replace(/--.*$/, ''))
  .join('\n');

describe('B10b-2 migration (static)', () => {
  it('is additive: no drop / alter of existing objects, only the audit table and two functions', () => {
    expect(sql).not.toMatch(/\bdrop\b|\btruncate\b/i);
    expect([...sql.matchAll(/alter table (\w+)/g)].map((m) => m[1])).toEqual(['community_allowlist_audit']);
    expect([...sql.matchAll(/create table (\w+)/g)].map((m) => m[1])).toEqual(['community_allowlist_audit']);
    expect([...sql.matchAll(/create or replace function (\w+)\(/g)].map((m) => m[1])).toEqual([
      'community_allowlist_add',
      'community_allowlist_remove',
    ]);
  });

  it('audit table is closed to anon / authenticated and has RLS; functions are service_role only', () => {
    expect(sql).toMatch(/alter table community_allowlist_audit enable row level security/);
    expect(sql).toMatch(/revoke all on table community_allowlist_audit from public, anon, authenticated/);
    expect(sql).toContain(
      'revoke all on function community_allowlist_add(uuid, text, text) from public, anon, authenticated',
    );
    expect(sql).toContain('grant execute on function community_allowlist_add(uuid, text, text) to service_role');
    expect(sql).toContain(
      'revoke all on function community_allowlist_remove(uuid, text) from public, anon, authenticated',
    );
    expect(sql).toContain('grant execute on function community_allowlist_remove(uuid, text) to service_role');
  });

  it('add checks the auth user, ensures the profile and audits in the same function', () => {
    expect(sql).toMatch(/from auth\.users/);
    expect(sql).toMatch(/errcode = 'P0404'/);
    expect(sql).toMatch(/insert into profiles/);
    expect(sql).toMatch(/insert into community_allowlist_audit/);
  });
});

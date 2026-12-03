import { readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/**
 * B10b-2 migration (20261202000007_community_allowlist_admin.sql, audit method A-1): static checks only.
 * Applying it is the CI integration job. It is applied AFTER B5 (…0005) and B11 (…0006) and writes the allow-list audit
 * into moderation_actions (no separate audit table).
 */
const dir = fileURLToPath(new URL('../../supabase/migrations/', import.meta.url));
const FILE = '20261202000007_community_allowlist_admin.sql';
const B11_FILE = '20261202000006_community_admin_roles.sql';

function executableSql(text: string): string {
  return text
    .replace(/\r\n/g, '\n')
    .split('\n')
    .map((line) => line.replace(/--.*$/, ''))
    .join('\n');
}
const raw = readFileSync(`${dir}${FILE}`, 'utf8');
const sql = executableSql(raw);

/** The quoted values of `<constraint> check (<col> in (...))`. */
function checkValues(text: string, constraint: string): string[] {
  const body = new RegExp(`${constraint}\\s+check \\(\\w+ in \\(([^)]*)\\)\\)`).exec(text)?.[1] ?? '';
  return [...body.matchAll(/'(\w+)'/g)].map((m) => m[1] as string);
}

describe('B10b-2 migration (static)', () => {
  it('executable SQL is identical for LF and CRLF checkouts', () => {
    const lf = raw.replace(/\r\n/g, '\n');
    expect(executableSql(lf.replace(/\n/g, '\r\n'))).toBe(executableSql(lf));
  });

  it('comes after B5 (…0005) and B11 (…0006); the old …0004 file is gone', () => {
    const names = readdirSync(dir).filter((n) => n.startsWith('2026120200'));
    expect(names).toEqual(expect.arrayContaining(['20261202000005_community_moderation.sql', B11_FILE, FILE]));
    expect(names.some((n) => n.startsWith('20261202000004'))).toBe(false);
    expect(FILE > B11_FILE).toBe(true);
  });

  it('creates no table / column / trigger and no reason_code; only check rewrites and two functions', () => {
    expect(sql).not.toMatch(/\btruncate\b|\bcreate table\b|\bcreate trigger\b|\badd column\b/i);
    expect(sql).not.toMatch(/\bdrop (table|column|function|trigger)\b/i);
    expect(sql).not.toMatch(/community_allowlist_audit/);
    expect(sql).not.toMatch(/reason_code/);
    expect([...sql.matchAll(/alter table (\w+)/g)].map((m) => m[1])).toEqual([
      'moderation_actions',
      'moderation_actions',
      'moderation_actions',
      'moderation_actions',
    ]);
    expect([...sql.matchAll(/create or replace function (\w+)\(/g)].map((m) => m[1])).toEqual([
      'community_allowlist_add',
      'community_allowlist_remove',
    ]);
  });

  it('rewrites the checks: B11 14 actions + allowlist_add / allowlist_remove, B11 6 target types + beta_member', () => {
    expect(checkValues(sql, 'moderation_actions_action_check')).toEqual([
      ...['hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report'],
      ...['approve', 'auto_restrict', 'kill_switch', 'token_create', 'token_revoke'],
      ...['allowlist_add', 'allowlist_remove'],
    ]);
    expect(checkValues(sql, 'moderation_actions_target_type_check')).toEqual([
      ...['post', 'comment', 'user', 'poll', 'setting', 'token'],
      'beta_member',
    ]);
  });

  it('keeps every value of the B11 (…0006) checks (nothing is silently dropped by the rewrite)', () => {
    const b11 = executableSql(readFileSync(`${dir}${B11_FILE}`, 'utf8'));
    for (const name of ['moderation_actions_action_check', 'moderation_actions_target_type_check']) {
      const old = checkValues(b11, name);
      expect(old.length).toBeGreaterThan(0);
      expect(checkValues(sql, name)).toEqual(expect.arrayContaining(old));
    }
  });

  it('functions are service_role only (signatures carry request_id)', () => {
    expect(sql).toContain(
      'revoke all on function community_allowlist_add(uuid, text, text, text) from public, anon, authenticated',
    );
    expect(sql).toContain('grant execute on function community_allowlist_add(uuid, text, text, text) to service_role');
    expect(sql).toContain(
      'revoke all on function community_allowlist_remove(uuid, text, text) from public, anon, authenticated',
    );
    expect(sql).toContain('grant execute on function community_allowlist_remove(uuid, text, text) to service_role');
  });

  it('add checks the auth user and ensures the profile; both functions audit into moderation_actions with the actor', () => {
    expect(sql).toMatch(/from auth\.users/);
    expect(sql).toMatch(/errcode = 'P0404'/);
    expect(sql).toMatch(/insert into profiles/);
    expect(sql).toMatch(
      /insert into moderation_actions \(action, target_type, target_id, reason, actor, before_status, after_status, request_id\)\s+values \('allowlist_add', 'beta_member', p_user_id, p_note, p_actor, 'absent', 'member', p_request_id\)/,
    );
    expect(sql).toMatch(
      /insert into moderation_actions \(action, target_type, target_id, actor, before_status, after_status, request_id\)\s+values \('allowlist_remove', 'beta_member', p_user_id, p_actor, 'member', 'absent', p_request_id\)/,
    );
  });

  it('does not pass actor_kind / actor_ref (the B11 trigger derives them from actor)', () => {
    expect(sql).not.toMatch(/actor_kind|actor_ref/);
  });
});

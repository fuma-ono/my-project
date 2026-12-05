import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/** B11 migration (20261202000006_community_admin_roles.sql): static checks only. Applying it is the CI integration job. */
const dir = fileURLToPath(new URL('../../supabase/migrations/', import.meta.url));
const raw = readFileSync(`${dir}20261202000006_community_admin_roles.sql`, 'utf8');

function executableSql(text: string): string {
  return text
    .replace(/\r\n/g, '\n')
    .split('\n')
    .map((line) => line.replace(/--.*$/, ''))
    .join('\n');
}
const sql = executableSql(raw);

describe('B11 migration (static)', () => {
  it('executable SQL is identical for LF and CRLF checkouts', () => {
    const lf = raw.replace(/\r\n/g, '\n');
    expect(executableSql(lf.replace(/\n/g, '\r\n'))).toBe(executableSql(lf));
  });

  it('comes after B5 (…0005); later migrations (B10b allow-list audit, …0007) may follow it', () => {
    const names = readdirSync(dir).filter((n) => n.startsWith('2026120200'));
    expect(names).toContain('20261202000005_community_moderation.sql');
    expect(names).toContain('20261202000006_community_admin_roles.sql');
    expect('20261202000006_community_admin_roles.sql' > '20261202000005_community_moderation.sql').toBe(true);
  });

  it('the token table stores only a hash, only delegate scopes, one unrevoked row, and is closed to clients', () => {
    expect(sql).toMatch(/create table community_admin_tokens/);
    expect(sql).toMatch(/token_hash text not null unique check \(token_hash ~ '\^\[0-9a-f\]\{64\}\$'\)/);
    expect(sql).not.toMatch(/\btoken text\b|plain/i);
    expect(sql).toMatch(
      /create unique index uq_community_admin_tokens_one_unrevoked on community_admin_tokens\(role\) where revoked_at is null/,
    );
    for (const owner of ['users:ban', 'kill-switch:resume', 'tokens:manage', 'settings:edit']) {
      expect(sql).not.toContain(`'${owner}'`);
    }
    for (const scope of [
      'reports:read',
      'posts:hide',
      'posts:restore',
      'users:restrict',
      'allowlist:edit',
      'notices:send',
      'kill-switch:pause',
    ]) {
      expect(sql).toContain(`'${scope}'`);
    }
    expect(sql).toMatch(/alter table community_admin_tokens enable row level security/);
    expect(sql).toMatch(/revoke all on table community_admin_tokens from anon, authenticated/);
    expect(sql).toMatch(/revoke all on table admin_access_log from anon, authenticated/);
  });

  it('moderation_actions gets actor_kind / actor_ref / before / after / request_id and is append-only', () => {
    for (const column of ['actor_kind', 'actor_ref', 'before_status', 'after_status', 'request_id']) {
      expect(sql).toContain(`add column if not exists ${column} text`);
    }
    expect(sql).toMatch(/actor_kind in \('OWNER', 'DELEGATE', 'SYSTEM'\)/);
    expect(sql).toMatch(
      /create trigger trg_moderation_actions_append_only\s+before update or delete on moderation_actions/,
    );
    expect(sql).toMatch(/create trigger trg_moderation_actions_no_truncate\s+before truncate on moderation_actions/);
    expect(sql).toMatch(
      /create trigger trg_admin_access_log_append_only\s+before update or delete on admin_access_log/,
    );
    // the only deletion path: the purge function, 12 months, with the flag set by that function
    expect(sql).toContain("current_setting('community.audit_purge', true)");
    expect(sql).toContain("interval '12 months'");
    expect([...sql.matchAll(/\bdelete\s+from\s+(\w+)/gi)].map((m) => m[1])).toEqual([
      'moderation_actions',
      'admin_access_log',
    ]);
    expect(sql).not.toMatch(/\bdrop\s+table\b|\bdrop\s+column\b|\btruncate\s+table\b/i);
  });

  it('the backfill of existing rows comes BEFORE the append-only triggers exist', () => {
    const backfill = sql.indexOf('update moderation_actions set');
    expect(backfill).toBeGreaterThan(-1);
    expect(backfill).toBeLessThan(sql.indexOf('create trigger trg_moderation_actions_append_only'));
  });

  it('the kill-switch function refuses a delegate resume in SQL too', () => {
    expect(sql).toMatch(/p_mode = 'open' and p_actor like 'delegate:%'/);
  });

  it('owner-only operations are enforced in SQL (ban, remove, restoring removed / banned, shortening an owner restriction, > 7 days)', () => {
    expect(sql).toMatch(/not p_is_owner and p_action = 'remove'/);
    expect(sql).toMatch(/not p_is_owner and p_action = 'restore' and v_old = 'removed'/);
    expect(sql).toMatch(/if p_action = 'ban' then\s+raise exception 'owner only'/);
    expect(sql).toMatch(/v_old = 'banned' and p_action in \('mute', 'suspend', 'restore'\)/);
    expect(sql).toMatch(/p_duration_days is null or p_duration_days > 7/);
    expect(sql).toMatch(/v_old_until is null and p_action in \('mute', 'suspend'\)/);
  });

  it('old function signatures are dropped and every new one is closed to anon / authenticated and open to service_role', () => {
    for (const old of [
      'community_apply_content_action(text, text, uuid, text, text, uuid)',
      'community_apply_user_action(text, uuid, text, text, uuid)',
      'community_dismiss_report(uuid, text, text)',
      'community_set_write_mode(text, text)',
    ]) {
      expect(sql).toContain(`drop function if exists ${old}`);
    }
    const created = [...sql.matchAll(/create or replace function (community_\w+)\(/g)].map((m) => m[1]);
    const invoker = [
      'community_moderation_actor_defaults',
      'community_moderation_actions_append_only',
      'community_admin_access_log_append_only',
    ];
    for (const name of created.filter((n): n is string => n !== undefined && !invoker.includes(n))) {
      expect(sql, name).toMatch(
        new RegExp(`revoke all on function ${name}\\([^)]*\\) from public, anon, authenticated`),
      );
      expect(sql, name).toMatch(new RegExp(`grant execute on function ${name}\\([^)]*\\) to service_role`));
    }
  });

  it('the three trigger functions are revoked from public, anon and authenticated (same as 0001 community_reject_mutation), with no grant', () => {
    for (const name of [
      'community_moderation_actor_defaults',
      'community_moderation_actions_append_only',
      'community_admin_access_log_append_only',
    ]) {
      expect(sql, name).toMatch(new RegExp(`create or replace function ${name}[(][)]`));
      expect(sql, name).toMatch(new RegExp(`revoke all on function ${name}[(][)] from public, anon, authenticated;`));
      expect(sql, name).not.toMatch(new RegExp(`grant execute on function ${name}`));
    }
  });

  it('adds no table or function that returns an e-mail, auth.users column or IP', () => {
    expect(sql).not.toMatch(/auth\.users|\bemail\b|\bip_address\b|inet_client_addr/i);
  });
});

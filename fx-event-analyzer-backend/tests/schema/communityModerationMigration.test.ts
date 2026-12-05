import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/** B5 migration (20261202000005_community_moderation.sql): static checks only. Applying it is the CI integration job. */
const path = fileURLToPath(
  new URL('../../supabase/migrations/20261202000005_community_moderation.sql', import.meta.url),
);
const raw = readFileSync(path, 'utf8');

function executableSql(text: string): string {
  return text
    .replace(/\r\n/g, '\n')
    .split('\n')
    .map((line) => line.replace(/--.*$/, ''))
    .join('\n');
}
const sql = executableSql(raw);

describe('B5 migration (static)', () => {
  it('executable SQL is identical for LF and CRLF checkouts', () => {
    const lf = raw.replace(/\r\n/g, '\n');
    expect(executableSql(lf.replace(/\n/g, '\r\n'))).toBe(executableSql(lf));
    expect(sql).not.toContain('\r');
  });

  it('never drops tables or columns and never touches B1 / B2 / B7a files (additive; constraints are widened only)', () => {
    expect(sql).not.toMatch(/\bdrop\s+table\b|\bdrop\s+column\b|\btruncate\b|\bdelete\s+from\b/i);
    // the only DROPs are the two moderation_actions CHECKs that are re-created wider in the same file
    const drops = [...sql.matchAll(/\bdrop\s+constraint\s+if\s+exists\s+(\w+)/gi)].map((m) => m[1]);
    expect(drops.sort()).toEqual(['moderation_actions_action_check', 'moderation_actions_target_type_check']);
    expect(sql).not.toMatch(/price|pips|chart/i);
  });

  it('widens moderation_actions: new actions and the setting target; target_id null only for settings', () => {
    for (const action of ['approve', 'auto_restrict', 'kill_switch']) expect(sql).toContain(`'${action}'`);
    // everything B1 allowed is still allowed
    for (const action of ['hold', 'hide', 'restore', 'remove', 'warn', 'mute', 'suspend', 'ban', 'dismiss_report']) {
      expect(sql).toContain(`'${action}'`);
    }
    expect(sql).toMatch(/'poll', 'setting'/);
    expect(sql).toMatch(/check \(target_id is not null or target_type = 'setting'\)/);
    expect(sql).toMatch(/add column if not exists actor text/);
  });

  it('every function and the view are service_role only', () => {
    const functions = [...sql.matchAll(/create or replace function (\w+)\(/g)].map((match) => match[1]!);
    expect(functions.sort()).toEqual([
      'community_apply_content_action',
      'community_apply_user_action',
      'community_auto_restrict_if_threshold',
      'community_dismiss_report',
      'community_set_write_mode',
    ]);
    for (const name of functions) {
      expect(sql, name).toMatch(
        new RegExp(`revoke all on function ${name}\\([^)]*\\) from public, anon, authenticated`),
      );
      expect(sql, name).toMatch(new RegExp(`grant execute on function ${name}\\([^)]*\\) to service_role`));
    }
    expect(sql).toMatch(/revoke all on table community_open_reports from public, anon, authenticated/);
    expect(sql).toMatch(/grant select on table community_open_reports to service_role/);
  });

  it('the status transitions are exactly the documented table, and nothing physically deletes content', () => {
    expect(sql).toMatch(/'hide' and v_old in \('published', 'held', 'restricted'\) then 'hidden'/);
    expect(sql).toMatch(/'remove' and v_old in \('published', 'held', 'restricted', 'hidden'\) then 'removed'/);
    expect(sql).toMatch(/'restore' and v_old in \('hidden', 'restricted', 'removed'\) then 'published'/);
    expect(sql).toMatch(/'approve' and v_old = 'held' then 'published'/);
    expect(sql).toMatch(/'auto_restrict' and v_old = 'published' then 'restricted'/);
    expect(sql).not.toMatch(/'deleted_by_author'\s+then/);
    expect(sql).toMatch(/errcode = 'P0409'/);
  });

  it('comment_count moves only when a comment enters or leaves published', () => {
    expect(sql).toMatch(/v_old = 'published' and v_new <> 'published'[\s\S]*comment_count - 1/);
    expect(sql).toMatch(/v_old <> 'published' and v_new = 'published'[\s\S]*comment_count \+ 1/);
  });

  it('the kill switch change is validated and recorded in the same function', () => {
    const fn = sql.slice(sql.indexOf('create or replace function community_set_write_mode'));
    expect(fn).toMatch(/p_mode not in \('open', 'paused_posts', 'paused_comments', 'paused_all'\)/);
    expect(fn).toMatch(/insert into moderation_actions[\s\S]*'kill_switch', 'setting'/);
  });

  it('the operator view exposes no e-mail / auth identifiers', () => {
    const view = sql.slice(
      sql.indexOf('create or replace view community_open_reports'),
      sql.indexOf('revoke all on function'),
    );
    expect(view).not.toMatch(/auth\.users|email|ip_address|reporter_id|user_id/i);
  });
});

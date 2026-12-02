import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/** B2 の追加 migration (20261202000002_community_posts_api.sql) の静的な確認。DB は使わない。実行の確認は CI の統合テスト。 */
const path = fileURLToPath(
  new URL('../../supabase/migrations/20261202000002_community_posts_api.sql', import.meta.url),
);
const sql = readFileSync(path, 'utf8')
  .split('\n')
  .map((line) => line.replace(/--.*$/, ''))
  .join('\n');

describe('B2 migration (static)', () => {
  it('only adds functions; it never alters or drops B1 objects and has no price columns', () => {
    expect(sql).not.toMatch(/\balter\s+table\b|\bdrop\b|\bcreate\s+table\b/i);
    expect(sql).not.toMatch(/update\s+post_predictions|delete\s+from\s+post_predictions/i);
    expect(sql).not.toMatch(/price|pips|chart/i);
  });

  it('every function is service_role only', () => {
    const functions = [...sql.matchAll(/create or replace function (\w+)\(/g)].map((match) => match[1]!);
    expect(functions.length).toBeGreaterThan(0);
    for (const name of functions) {
      expect(sql, name).toMatch(
        new RegExp(`revoke all on function ${name}\\([^)]*\\) from public, anon, authenticated`),
      );
      expect(sql, name).toMatch(new RegExp(`grant execute on function ${name}\\([^)]*\\) to service_role`));
    }
  });

  it('community_edit_post locks the row, keeps a revision and enforces the edit window', () => {
    expect(sql).toMatch(/from posts where id = p_post_id for update/);
    expect(sql).toMatch(/insert into post_revisions/);
    expect(sql).toMatch(/hint = 'EDIT_WINDOW_EXPIRED'/);
  });
});

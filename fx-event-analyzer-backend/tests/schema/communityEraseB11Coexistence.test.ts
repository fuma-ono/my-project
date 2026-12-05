import { readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/**
 * B7a(erase 構造)と B11(追記専用 trigger・監査)の共存の静的な確認。DB は使わない(ローカルで動く単体テスト)。
 * DB での動作は tests/integration/community-erase-b11-coexistence.test.ts(CI のみ)。計画は b7a_b11_trigger_coexistence_plan.txt。
 */
const migrationsDir = fileURLToPath(new URL('../../supabase/migrations/', import.meta.url));
const ERASE_FILE = '20261202000003_community_erase_structure.sql';
const B11_FILE = '20261202000006_community_admin_roles.sql';

// チェックアウトの改行(CRLF / LF)に依存しないよう、先に LF へ正規化し、コメントを除く。
function stripComments(text: string): string {
  return text
    .replace(/\r\n?/g, '\n')
    .split('\n')
    .map((line) => line.replace(/--.*$/, ''))
    .join('\n');
}
function readSql(file: string): string {
  return stripComments(readFileSync(`${migrationsDir}${file}`, 'utf8'));
}

/** create or replace function <name>( から次の「$$;」まで。 */
function functionBlock(sql: string, name: string): string {
  const start = sql.indexOf(`create or replace function ${name}(`);
  expect(start, `function ${name}`).toBeGreaterThanOrEqual(0);
  const bodyStart = sql.indexOf('$$', start);
  return sql.slice(start, sql.indexOf('$$;', bodyStart + 2) + 3);
}

const eraseSql = readSql(ERASE_FILE);
const b11Sql = readSql(B11_FILE);

describe('B7a x B11 trigger coexistence (static)', () => {
  it('U1: the community migrations apply in the order 0001, 0002, 0003, then 0005, 0006 (0004 belongs to B10a)', () => {
    const files = readdirSync(migrationsDir)
      .filter((name) => name.startsWith('20261202'))
      .sort();
    const numbers = files.map((name) => name.slice(0, 14));
    for (const required of ['20261202000001', '20261202000002', '20261202000003', '20261202000005', '20261202000006']) {
      expect(numbers, required).toContain(required);
    }
    const position = (prefix: string): number => numbers.indexOf(prefix);
    expect(position('20261202000001')).toBeLessThan(position('20261202000002'));
    expect(position('20261202000002')).toBeLessThan(position('20261202000003'));
    expect(position('20261202000003')).toBeLessThan(position('20261202000005'));
    expect(position('20261202000005')).toBeLessThan(position('20261202000006'));
    expect(files).toContain(ERASE_FILE);
    expect(files).toContain(B11_FILE);
  });

  it('U2: community_erase_user does not mention reports, moderation_actions, moderation_notices, the admin log or the admin tokens', () => {
    const body = functionBlock(eraseSql, 'community_erase_user');
    for (const table of [
      'reports',
      'moderation_actions',
      'moderation_notices',
      'admin_access_log',
      'community_admin_tokens',
      'community_settings',
    ]) {
      expect(body, table).not.toMatch(new RegExp(`\\b${table}\\b`));
    }
    // 触る表(念のため、この検査が空振りしていないことの確認)。
    expect(body).toMatch(/\bcommunity_authors\b/);
    expect(body).toMatch(/\bpost_predictions\b/);
  });

  it('U3: each side reads only its own flag (erasure for B7a, audit_purge for B11)', () => {
    for (const name of ['community_guard_prediction_mutation', 'community_guard_vote_mutation']) {
      const body = functionBlock(eraseSql, name);
      expect(body, name).toContain("current_setting('community.erasure', true)");
      expect(body, name).not.toContain('audit_purge');
    }
    for (const name of ['community_moderation_actions_append_only', 'community_admin_access_log_append_only']) {
      const body = functionBlock(b11Sql, name);
      expect(body, name).toContain("current_setting('community.audit_purge', true)");
      expect(body, name).not.toContain('erasure');
    }
    // set_config で on にする側も、自分のフラグだけ。
    expect(functionBlock(eraseSql, 'community_erase_user')).not.toContain('audit_purge');
    expect(functionBlock(b11Sql, 'community_purge_old_audit_log')).not.toContain('erasure');
  });

  it('U4: no migration after 0003 redefines the erase function or its two guard functions', () => {
    const later = readdirSync(migrationsDir)
      .filter((name) => name.startsWith('20261202') && name > ERASE_FILE)
      .sort();
    expect(later.length).toBeGreaterThan(0);
    for (const file of later) {
      const sql = readSql(file);
      for (const name of [
        'community_erase_user',
        'community_guard_prediction_mutation',
        'community_guard_vote_mutation',
      ]) {
        expect(sql, `${file} / ${name}`).not.toMatch(new RegExp(`function\\s+${name}\\b`));
      }
    }
  });

  it('U5: B11 attaches triggers only to moderation_actions and admin_access_log (post_predictions / poll_votes are not touched)', () => {
    const triggers = [...b11Sql.matchAll(/create trigger\s+(\w+)[\s\S]*?\bon\s+(\w+)/g)].map((m) => ({
      name: m[1],
      table: m[2],
    }));
    expect(triggers.length).toBeGreaterThan(0);
    for (const trigger of triggers) {
      expect(['moderation_actions', 'admin_access_log'], trigger.name).toContain(trigger.table);
    }
    expect(b11Sql).not.toMatch(/trg_post_predictions_immutable|trg_poll_votes_immutable/);
    // B7a が置き換えた trigger は、B7a の関数を使っている。
    expect(eraseSql).toMatch(
      /create trigger trg_post_predictions_immutable[\s\S]*?execute function community_guard_prediction_mutation\(\)/,
    );
    expect(eraseSql).toMatch(
      /create trigger trg_poll_votes_immutable[\s\S]*?execute function community_guard_vote_mutation\(\)/,
    );
  });
});

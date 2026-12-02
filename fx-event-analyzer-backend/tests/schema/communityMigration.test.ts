import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/**
 * B1 の migration (20261202000001_community_core.sql) の静的な確認。DB は使わない(ローカルで動く単体テスト)。
 * DB に適用したときの確認(db reset・RLS・trigger・制約)は tests/integration/community-*.test.ts(CI の db ジョブ)。
 */
const path = fileURLToPath(new URL('../../supabase/migrations/20261202000001_community_core.sql', import.meta.url));
// チェックアウトの改行(Windows の autocrlf = CRLF / Linux の CI = LF)に依存しないよう、先に LF へ正規化する。
function normalize(text: string): string {
  return text.replace(/\r\n?/g, '\n');
}
// コメント(-- 以降)を除いた SQL。コメントには設計の説明として「墓標」「erase」などの語が出る。
function stripComments(text: string): string {
  return normalize(text)
    .split('\n')
    .map((line) => line.replace(/--.*$/, ''))
    .join('\n');
}
const raw = normalize(readFileSync(path, 'utf8'));
const sql = stripComments(raw);

const EXPECTED_TABLES = [
  'community_authors',
  'posts',
  'post_predictions',
  'post_revisions',
  'comments',
  'likes',
  'saves',
  'polls',
  'poll_options',
  'poll_votes',
  'reports',
  'blocks',
  'moderation_actions',
  'moderation_notices',
  'community_filter_terms',
  'community_beta_members',
  'terms_versions',
  'community_settings',
];

function tableBlock(table: string): string {
  const start = sql.indexOf(`create table ${table} (`);
  expect(start, `create table ${table}`).toBeGreaterThanOrEqual(0);
  const end = sql.indexOf('\n);', start);
  return sql.slice(start, end);
}

describe('community core migration (static)', () => {
  it('gives the same executable SQL whether the file is checked out with LF or CRLF', () => {
    expect(raw.includes('\r')).toBe(false);
    const crlf = raw.replace(/\n/g, '\r\n');
    expect(stripComments(crlf)).toBe(sql);
    expect(normalize(crlf)).toBe(raw);
  });

  it('creates exactly the 18 tables (no mutes)', () => {
    const created = [...sql.matchAll(/create table (\w+) \(/g)].map((m) => m[1]);
    expect([...created].sort()).toEqual([...EXPECTED_TABLES].sort());
    expect(created).toHaveLength(18);
    expect(sql).not.toMatch(/\bmutes\b/);
  });

  it('enables RLS and revokes anon / authenticated on every table', () => {
    for (const table of EXPECTED_TABLES) {
      expect(sql, table).toContain(`alter table ${table} enable row level security;`);
      expect(sql, table).toContain(`revoke all on table ${table} from anon, authenticated;`);
    }
    // クライアント向けの policy・grant は無い(完全に閉じる型)。
    expect(sql).not.toMatch(/create policy/i);
    expect(sql).not.toMatch(/grant (select|insert|update|delete|all)\b[^;]*\bto (anon|authenticated)/i);
  });

  it('keeps post_predictions and poll_votes append-only with no exception flag', () => {
    expect(sql).toMatch(
      /create trigger trg_post_predictions_immutable\s+before update or delete on post_predictions\s+for each row execute function community_reject_mutation\(\)/,
    );
    expect(sql).toMatch(
      /create trigger trg_poll_votes_immutable\s+before update or delete on poll_votes\s+for each row execute function community_reject_mutation\(\)/,
    );
    const start = sql.indexOf('function community_reject_mutation');
    const fn = sql.slice(start, sql.indexOf('create table community_authors'));
    expect(fn).toContain('raise exception');
    expect(fn).not.toMatch(/current_setting|community\.erasure|\bif\b/);
  });

  it('has the unique / composite-FK constraints required by the card', () => {
    expect(tableBlock('post_predictions')).toContain('unique (author_id, event_id, fx_pair_id, window_minutes)');
    expect(tableBlock('poll_votes')).toContain('unique (poll_id, voter_id)');
    expect(tableBlock('poll_votes')).toContain('foreign key (poll_id, option_id) references poll_options(poll_id, id)');
    expect(tableBlock('poll_options')).toContain('unique (poll_id, id)');
  });

  it('stores no price / chart / image columns and no withdrawal behaviour', () => {
    expect(sql).not.toMatch(/price|pips|chart|image|attachment|thumbnail/i);
    expect(sql).not.toMatch(/tombstone|community_erase|community\.erasure/i);
    expect(sql).not.toMatch(/auth\.users/);
  });

  it('has no popularity column or index (stage 2) and warns not to apply before B7a', () => {
    expect(sql).not.toMatch(/popularity/i);
    expect(raw.split('\n').slice(0, 5).join('\n')).toContain('B7a');
  });

  it('seeds community_settings with write_mode = open only', () => {
    expect(sql).toMatch(
      /insert into community_settings \(key, value, updated_by\) values \('write_mode', 'open', 'migration'\)/,
    );
    expect([...sql.matchAll(/^insert into /gm)]).toHaveLength(1);
  });

  it('limits the 3 text lengths in one place (community_limit)', () => {
    expect(sql).toMatch(/when 'title_chars' then 40/);
    expect(sql).toMatch(/when 'body_chars' then 400/);
    expect(sql).toMatch(/when 'comment_chars' then 200/);
    expect(sql).not.toMatch(/char_length\((title|body)\) <= \d+/);
  });

  it('exposes every community function to service_role only', () => {
    const names = [...sql.matchAll(/create or replace function (community_\w+)\(/g)].map((m) => m[1]);
    expect(names.length).toBeGreaterThanOrEqual(8);
    for (const name of names) {
      expect(sql, name).toMatch(
        new RegExp(`revoke all on function ${name}\\([^)]*\\)\\s+from public, anon, authenticated;`),
      );
      if (name !== 'community_reject_mutation') {
        expect(sql, name).toMatch(new RegExp(`grant execute on function ${name}\\([^)]*\\)\\s+to service_role;`));
      }
    }
  });
});

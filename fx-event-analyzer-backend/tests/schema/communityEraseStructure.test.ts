import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

/**
 * B7a の migration (20261202000003_community_erase_structure.sql) の静的な確認。DB は使わない(ローカルで動く単体テスト)。
 * 構造だけ: 配線なし・EXECUTE の付与なし・既定のモードなし。DB での動作は tests/integration/community-erase-structure.test.ts(CI)。
 */
const migrationsDir = fileURLToPath(new URL('../../supabase/migrations/', import.meta.url));
const srcDir = fileURLToPath(new URL('../../src/', import.meta.url));
const FILE = '20261202000003_community_erase_structure.sql';
const TOMBSTONE = '00000000-0000-4000-8000-000000000b7a';

// チェックアウトの改行(CRLF / LF)に依存しないよう、先に LF へ正規化する。
function normalize(text: string): string {
  return text.replace(/\r\n?/g, '\n');
}
function stripComments(text: string): string {
  return normalize(text)
    .split('\n')
    .map((line) => line.replace(/--.*$/, ''))
    .join('\n');
}
const raw = normalize(readFileSync(`${migrationsDir}${FILE}`, 'utf8'));
const sql = stripComments(raw);

/** 関数の本体(create or replace function <name> から次の「$$;」まで)。 */
function functionBlock(name: string): string {
  const start = sql.indexOf(`create or replace function ${name}(`);
  expect(start, `function ${name}`).toBeGreaterThanOrEqual(0);
  const bodyStart = sql.indexOf('$$', start);
  return sql.slice(start, sql.indexOf('$$;', bodyStart + 2) + 3);
}

function listFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const full = `${dir}${name}`;
    return statSync(full).isDirectory() ? listFiles(`${full}/`) : [full];
  });
}

describe('community erase structure migration (B7a, static)', () => {
  it('is a new file later than B1 and different from B2, and B1 is not touched', () => {
    expect(FILE > '20261202000001_community_core.sql').toBe(true);
    expect(FILE.startsWith('20261202000002')).toBe(false);
    expect(existsSync(`${migrationsDir}20261202000001_community_core.sql`)).toBe(true);
  });

  it('has the same executable SQL whether checked out with LF or CRLF', () => {
    expect(raw.includes('\r')).toBe(false);
    expect(stripComments(raw.replace(/\n/g, '\r\n'))).toBe(sql);
  });

  it('defines community_erase_user(p_user_id uuid, p_mode text) as SECURITY DEFINER with no default mode', () => {
    const fn = functionBlock('community_erase_user');
    expect(fn).toMatch(/community_erase_user\(p_user_id uuid, p_mode text\)\s+returns jsonb/);
    expect(fn).not.toMatch(/p_mode text\s+default/i);
    expect(fn).not.toMatch(/p_mode text\s*=/);
    expect(fn).toContain('security definer');
    expect(fn).toContain('set search_path = public');
  });

  it('implements the 3 placeholder modes as parameter values and rejects anything else', () => {
    const fn = functionBlock('community_erase_user');
    expect(fn).toContain(`p_mode not in ('DELETE_ALL', 'KEEP_ANONYMOUS', 'DELETE_BODY_KEEP_PREDICTION')`);
    expect(fn).toContain(`p_mode = 'DELETE_ALL'`);
    expect(fn).toContain(`p_mode = 'KEEP_ANONYMOUS'`);
    // 3 つ目のモードは else 分岐(上の not in で他の値は弾かれる)。
    expect(fn).toMatch(/else\s+-- DELETE_BODY_KEEP_PREDICTION|else\s+update|else\s+select/);
    expect(raw).toContain('プレースホルダー');
    // 失敗時の動作(503)・文言・保持期間・既定のモードを持たない。
    expect(sql).not.toMatch(/503|retention|interval '\d+ (month|year|day)/i);
  });

  it('grants EXECUTE to no role (no GRANT at all) and revokes the Supabase defaults', () => {
    expect(sql).not.toMatch(/\bgrant\b/i);
    for (const name of [
      'community_erase_user(uuid, text)',
      'community_guard_prediction_mutation()',
      'community_guard_vote_mutation()',
    ]) {
      expect(sql).toContain(`revoke all on function ${name} from public, anon, authenticated, service_role;`);
    }
  });

  it('seeds a fixed tombstone author row (no user, no handle)', () => {
    expect(sql).toMatch(
      new RegExp(
        `insert into community_authors \\(id, user_id, handle, display_name, status, erased_at\\)\\s+values \\('${TOMBSTONE}', null, null,`,
      ),
    );
  });

  it('replaces the prediction unique constraint with a partial unique index excluding the tombstone', () => {
    expect(sql).toContain(
      'alter table post_predictions drop constraint post_predictions_author_event_pair_window_key;',
    );
    expect(sql).toMatch(
      new RegExp(
        `create unique index post_predictions_author_event_pair_window_key\\s+on post_predictions \\(author_id, event_id, fx_pair_id, window_minutes\\)\\s+where author_id <> '${TOMBSTONE}'`,
      ),
    );
  });

  it('uses the community.erasure flag: set only inside the erase function, read in the two guard triggers', () => {
    const setCalls = [...sql.matchAll(/set_config\('community\.erasure', '(\w+)', true\)/g)].map((m) => m[1]);
    expect(setCalls).toEqual(['on', 'off']);
    const erase = functionBlock('community_erase_user');
    expect(erase).toContain(`set_config('community.erasure', 'on', true)`);
    expect(erase).toContain(`set_config('community.erasure', 'off', true)`);
    for (const guard of ['community_guard_prediction_mutation', 'community_guard_vote_mutation']) {
      const fn = functionBlock(guard);
      expect(fn).toContain(`current_setting('community.erasure', true)`);
      expect(fn).toContain(`errcode = 'restrict_violation'`);
      // 例外は限定的: 全列を比べる UPDATE か DELETE だけを許す。
      expect(fn).toContain('is not distinct from');
    }
    // フラグを読むのは 2 つの guard 関数だけ。
    expect([...sql.matchAll(/current_setting\('community\.erasure'/g)]).toHaveLength(2);
  });

  it('keeps the trigger names and re-points both triggers to the guard functions', () => {
    expect(sql).toMatch(
      /create trigger trg_post_predictions_immutable\s+before update or delete on post_predictions\s+for each row execute function community_guard_prediction_mutation\(\)/,
    );
    expect(sql).toMatch(
      /create trigger trg_poll_votes_immutable\s+before update or delete on poll_votes\s+for each row execute function community_guard_vote_mutation\(\)/,
    );
  });

  it('makes only the voter nullable and changes no foreign key', () => {
    expect(sql).toContain('alter table poll_votes alter column voter_id drop not null;');
    expect(sql).not.toMatch(/foreign key|references|on delete|alter constraint|add constraint/i);
  });

  it('does not touch reports / moderation tables (B7b / C-10)', () => {
    const fn = functionBlock('community_erase_user');
    expect(fn).not.toMatch(/\b(reports|moderation_actions|moderation_notices)\b/);
  });

  it('is not wired: no source file references the erase function, and account.ts / profiles repository are free of it', () => {
    const offenders = listFiles(srcDir).filter((f) =>
      /community_erase|community\.erasure|erase_user/i.test(readFileSync(f, 'utf8')),
    );
    expect(offenders).toEqual([]);
    const account = readFileSync(`${srcDir}routes/account.ts`, 'utf8');
    const profiles = readFileSync(`${srcDir}repositories/profilesRepository.ts`, 'utf8');
    expect(account).not.toMatch(/community|erase/i);
    expect(profiles).not.toMatch(/community|erase/i);
  });

  it('is the only migration that mentions the erase function or the flag, and no migration grants it', () => {
    const others = readdirSync(migrationsDir)
      .filter((f) => f.endsWith('.sql') && f !== FILE)
      .map((f) => ({ f, text: stripComments(readFileSync(`${migrationsDir}${f}`, 'utf8')) }));
    for (const { f, text } of others) {
      expect(text, f).not.toMatch(/community_erase_user|community\.erasure/);
    }
  });
});

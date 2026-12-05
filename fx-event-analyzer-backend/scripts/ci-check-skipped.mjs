// CI skip 検出: vitest の JSON レポートを読み、指定した必須テストファイルが
// 「レポートに在る・passed >= 1・skipped = 0・failed = 0」でなければ終了コード 1 で失敗する。
// describe.skipIf で全体が skip になっても CI は緑に見えるため、それを赤にするための検査。
// 結果は GitHub の workflow command(::notice / ::error)で標準出力に出す。注釈は check-runs/{id}/annotations
// (公開 API)で認証なしに読める。ステップサマリー($GITHUB_STEP_SUMMARY)にも表を書く。
// Node 標準モジュールのみ(追加依存なし)。
//
// 使い方:
//   node scripts/ci-check-skipped.mjs --report reports/x.json --require tests/integration/a.test.ts [--require ...]
// パスは fx-event-analyzer-backend/ からの相対(CI の working-directory)。
import { readFileSync, appendFileSync } from 'node:fs';
import { relative, resolve, sep } from 'node:path';

// workflow command のエスケープ(GitHub の仕様: データは % \r \n、プロパティはさらに : と , )
const escData = (s) => String(s).replace(/%/g, '%25').replace(/\r/g, '%0D').replace(/\n/g, '%0A');
const escProp = (s) => escData(s).replace(/:/g, '%3A').replace(/,/g, '%2C');
const annotate = (level, title, message) => console.log(`::${level} title=${escProp(title)}::${escData(message)}`);

const args = process.argv.slice(2);
let report = null;
const required = [];
for (let i = 0; i < args.length; i += 1) {
  if (args[i] === '--report') report = args[++i];
  else if (args[i] === '--require') required.push(args[++i]);
}
if (!report || required.length === 0 || required.some((r) => !r)) {
  console.error('usage: ci-check-skipped.mjs --report <json> --require <path> [--require <path> ...]');
  process.exit(2);
}

let json;
try {
  json = JSON.parse(readFileSync(report, 'utf8'));
} catch (e) {
  annotate('error', 'skip check', `cannot read vitest JSON report ${report}: ${e.message}`);
  process.exit(1);
}
if (!json || !Array.isArray(json.testResults)) {
  annotate('error', 'skip check', 'unexpected vitest JSON shape (testResults is not an array)');
  process.exit(1);
}

const cwd = process.cwd();
const rows = new Map(); // 相対パス -> { passed, skipped, failed }
const total = { files: 0, filesFailed: 0, passed: 0, skipped: 0, failed: 0, todo: 0 };
for (const file of json.testResults) {
  const key = relative(cwd, resolve(file.name)).split(sep).join('/');
  const row = { passed: 0, skipped: 0, failed: 0, failedTests: [] };
  for (const t of file.assertionResults ?? []) {
    if (t.status === 'passed') row.passed += 1;
    else if (t.status === 'failed') {
      row.failed += 1;
      // 失敗したテスト名と先頭 1 行の理由(ログを認証なしで取れないため、注釈で原因を特定できるようにする)
      const reason = String((t.failureMessages ?? [])[0] ?? '')
        .split('\n')[0]
        .slice(0, 160);
      row.failedTests.push(`${t.fullName ?? t.title ?? '(unnamed)'}${reason ? ` => ${reason}` : ''}`);
    } else {
      row.skipped += 1; // pending / skipped / todo / disabled(保守的に全部 skipped 扱い)
      if (t.status === 'todo') total.todo += 1;
    }
  }
  // describe 全体が skip で assertionResults が空になる形にも備える(空で passed でないファイルは skipped 1 とみなす)
  if ((file.assertionResults ?? []).length === 0 && file.status !== 'passed') row.skipped += 1;
  rows.set(key, row);
  total.files += 1;
  if (file.status === 'failed' || row.failed > 0) total.filesFailed += 1;
  total.passed += row.passed;
  total.skipped += row.skipped;
  total.failed += row.failed;
}

// 表(community 系は全て表示。必須でなくても skipped が見える)
const lines = ['| file | passed | skipped | failed | required |', '|---|---:|---:|---:|---|'];
for (const [key, r] of [...rows].filter(([k]) => /community/i.test(k)).sort()) {
  lines.push(`| ${key} | ${r.passed} | ${r.skipped} | ${r.failed} | ${required.includes(key) ? 'yes' : ''} |`);
}
const table = lines.join('\n');
console.log(table);
if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `### ${report}\n${table}\n`);

// 必須ファイルごとの判定。GitHub は 1 step あたり 10 件までしか注釈を表示しないため、
// 正常なファイルは 1 つの notice(title=required tests)に集約し、問題のあるファイルだけ error を個別に出す(最大 7 件。超過分は 1 件に集約)。
const MAX_ERRORS = 7;
let bad = 0;
const okLines = [];
const errLines = [];
for (const f of required) {
  const r = rows.get(f);
  if (!r) {
    errLines.push(`${f}: not in the report (file missing, renamed, or not run)`);
    bad += 1;
    continue;
  }
  const problems = [];
  if (r.skipped !== 0) problems.push(`skipped=${r.skipped} (must be 0)`);
  if (r.failed !== 0) problems.push(`failed=${r.failed} (must be 0)`);
  if (r.passed < 1) problems.push(`passed=${r.passed} (must be >= 1)`);
  const counts = `passed=${r.passed} skipped=${r.skipped} failed=${r.failed}`;
  if (problems.length > 0) {
    const detail = r.failedTests
      .slice(0, 4)
      .map((x) => `\n  - ${x}`)
      .join('');
    errLines.push(`${f}: ${counts} -> ${problems.join(', ')}${detail}`);
    bad += 1;
  } else {
    okLines.push(`${f}: ${counts}`);
  }
}
if (okLines.length > 0) annotate('notice', 'required tests (ok)', okLines.join('\n'));
errLines.slice(0, MAX_ERRORS).forEach((l) => annotate('error', 'required test', l));
if (errLines.length > MAX_ERRORS) {
  annotate('error', 'required test (more)', errLines.slice(MAX_ERRORS).join('\n'));
}

// 全体の合計(必須以外も含む)。skipped があっても必須でなければ失敗にはしない(件数だけ可視化)。
annotate(
  bad === 0 ? 'notice' : 'error',
  'vitest totals',
  `${report}: Test Files ${total.files} (failed ${total.filesFailed}) / Tests ${total.passed + total.skipped + total.failed} ` +
    `(passed ${total.passed}, skipped ${total.skipped} [todo ${total.todo}], failed ${total.failed}) / ` +
    `required ${required.length - bad}/${required.length} ok`,
);
process.exit(bad === 0 ? 0 : 1);

# リリース後のデータ運用(データ品質チェックと /status)

設計: HQ「リリース運用・データ品質の仕組み」(2026-12-22)の §2。実装は `ingest:data-quality-check`(`src/ingestion/dataQuality.ts`)と `GET /status`(`src/routes/status.ts`)。

## 1. 仕組み

- `ingest:data-quality-check` は in-process scheduler の各サイクル(6 時間ごと)の最後に動く。DB は**読むだけ**。書くのは自分の `ingestion_logs` 1 行(結果・件数)だけ。手動実行: `npm run ingest:data-quality-check`(ERROR があれば exit 1)。
- 結果は `ingestion_logs.details`(`checks` / `summary` / `totals`)に入る。`GET /status`(認証なし・秘密なし・30 秒キャッシュ)が最新の 1 回を要約して返す。`/health` は従来どおり(生存確認だけ)。
- 通知は当面 `/status` と `ingestion_logs` を人が見る。Slack 等への通知はオーナー決定待ち。

## 2. チェック一覧

| code | 見ること | WARN | ERROR |
|---|---|---|---|
| SCHEDULE_COVERAGE | 有効な指標ごとに、期待の期間内に SCHEDULED の予定が 1 件以上(週次 14 日 / 月次 45 日 / 四半期・中銀会合 120 日 / FOMC 議事要旨 60 日 / IRREGULAR は対象外) | 表に無い四半期指標の予定切れ | 表にある指標の予定切れ |
| EVENT_DUPLICATES | 同じ指標・同じ公表時刻の重複 | - | 1 件でも |
| EVENT_WEEKEND | 現地(国別のタイムゾーン)で土日の予定 | - | 1 件でも |
| EVENT_HOURS | 現地 05:00 より前の予定 | - | 1 件でも |
| JOB_FRESHNESS | 各取り込みの最後の SUCCESS(スケジュール系・政策金利は 13 時間、speeches は 8 時間。speeches は一度でも動いた後だけ) | 期限超過 | 期限の 3 倍超過、または 14 日間 SUCCESS なし |
| JOB_FAILURES | 同じジョブが 3 回連続 FAILURE | - | 3 回連続 |
| POLICY_RATE_STALE | 系列(国/金利)の最新行が 120 日より古い。追記のみなので「変更なし」は正常。直近 24 時間に `ingest:policy-rates` が SUCCESS なら OK | 古く、かつ 24 時間以内の成功なし | 表が空 |
| POLICY_RATE_JUMP | 直近 180 日の 1 回の変化が 2.0 ポイント超(古い履歴は永久に鳴るので対象外) | 該当あり | - |
| COUNT_DROP_EVENTS / COUNT_DROP_POLICY_RATES | `economic_events` / `policy_rates` の総数が、前回の実行より 20% 超減った | - | 該当あり |
| TABLE_VALIDITY | 人が確認して書く予定の表(`mappings/tableValidity.ts` の `TABLE_VALIDITIES`)の `validUntil` まで 30 日以内、または期限切れ | 該当あり | - |
| INGEST_GUARD | 取り込み前ガード(§5b)が止めた実行があり、その後に同じジョブの SUCCESS が無い | 該当あり | - |

## 3. /status の読み方

```
GET /status
{ "status": "ok" | "degraded" | "error",
  "checked_at": ISO,
  "reason": "...",                      // 任意: data_quality_not_run / data_quality_run_stale / status_read_failed
  "last_successful_ingest": { "<job>": ISO },
  "data_quality": { "ran_at": ISO|null, "counts": {OK,WARN,ERROR},
                    "issues": [ { "code", "severity", "message" } ] },   // OK 以外だけ。行の ID は出さない
  "version": "<commit 7 桁>" | null }   // RENDER_GIT_COMMIT
```

- `ok`: 最新の実行(13 時間以内)が全部 OK。
- `degraded`: WARN がある / 13 時間以内に実行されていない(サーバーが眠っていた可能性)/ まだ 1 回も実行されていない。
- `error`: ERROR がある、または `/status` 自身が DB を読めなかった(`reason: status_read_failed`。HTTP は 200)。
- 詳細(`items` = 対象の指標コードなど)は `ingestion_logs` の `job = 'ingest:data-quality-check'` の最新行の `details.checks` を見る(DB 参照はオーナー/HQ のみ)。

## 4. ERROR の意味と直し方

| code | 意味 | 直し方 |
|---|---|---|
| SCHEDULE_COVERAGE | その指標の先の予定が無い。人が管理する表の期限切れが主因。`/status` の issues のメッセージに該当の指標コード(最大 10 件、超える分は「(+N more)」)が出るので、DB を見なくても対象が分かる | §5 の表を公式で確認して更新 → PR → デプロイ後に該当ジョブ(`npm run ingest:<job>`、scheduler なら次サイクル)。指標を使わなくなったなら `economic_indicators.is_active=false`(オーナー承認) |
| EVENT_DUPLICATES | 同じ指標・時刻の予定が 2 件以上 | provider_event_id の付け方が変わっていないか確認(表のキー)。重複行の削除は DB 操作なのでオーナー承認。再発防止は表のキーの修正 |
| EVENT_WEEKEND / EVENT_HOURS | 現地の土日・早朝の予定。時刻・夏時間・タイムゾーンの誤りが主因 | 該当指標の表(§5)の日付・時刻・`timeZone` を公式で確認して直す。夏時間の切替週は特に注意 |
| JOB_FRESHNESS | 取り込みが止まっている。無料枠のサーバーが眠っていた、またはジョブが失敗している | まず `/health` でサーバーを起こす。`ingestion_logs` の該当ジョブの `error_message` を確認。手動で `npm run ingest:<job>`。`ingest:policy-rates` は、取得元が機械的に取れないと宣言済みの RBA(理由コード `NOT_INGESTED_SOURCE_BLOCKED`)を失敗にせず明示的なスキップとして記録する(`ingestion_logs.details.known_unavailable` と `skip_reasons`)ので、取れる系列がすべて成功すれば SUCCESS になる。ECB は記録済みの最新日の 60 日前から取り(行が無いときだけ 2008-10-15 から全期間)、タイムアウトは 60 秒(全期間の取得が Render で 20 秒に間に合わなかったため)。それでも ERROR なら取れるはずの系列(日銀・ECB・BoE・BoC)の実際の失敗なので、`error_message` を確認。常時起動の判断はオーナー |
| JOB_FAILURES | 同じジョブが 3 回連続失敗 | `error_message` を確認(取得元の URL・形式の変更が主因)。コード修正 → PR。直るまで取得元は公式サイトで人が確認 |
| POLICY_RATE_STALE(表が空) | `policy_rates` に行が無い(migration 未適用・取り込み未実行) | migration を確認 → `npm run ingest:policy-rates` |
| COUNT_DROP_* | 前回より総数が 20% 超減った。誤削除・誤った上書き・DB の巻き戻しの疑い | **リリースを止める**。直近の DB 操作・migration・デプロイを確認し、必要なら Supabase のスナップショットから戻す(オーナー作業)。正当な整理なら次の実行で新しい総数が基準になるため ERROR は 1 回で消える(消えた後も原因を記録に残す) |

WARN: POLICY_RATE_JUMP は政策金利の誤りの疑い(追記のみなので、直すには訂正用の新行 + 管理者承認)。JOB_FRESHNESS の WARN は 1 サイクルの遅れで、次で消えなければ ERROR と同じ手順。

## 5. 人が管理する表(取得元と見直し日)

予定の表は `src/ingestion/mappings/` のコードにある。公式の発表予定を取り込んでいるが機械取得できないものは人が確認する。「次の見直し日」は表の最終日の約 3 か月前に置いた**提案**(HQ/オーナーが確認する)。表の最終日の前に SCHEDULE_COVERAGE が鳴るので、それが実質の期限になる。

| 表(ファイル) | 対象 | 取得元 | 前回確認 | 次の見直し日(提案) |
|---|---|---|---|---|
| BEA(`usMoreSchedules.ts`) | US_GDP / US_PCE / US_CORE_PCE | https://www.bea.gov/news/schedule 、https://apps.bea.gov/API/signup/release_dates.json | 2026-12-21 | 2027-09-01(翌年分の公表後) |
| Census(同上) | US_DURABLE_GOODS | https://www.census.gov/economic-indicators/calendar-listview.html | 2026-12-21 | 2027-09-01 |
| ISM(同上。規則から生成。暫定) | US_ISM_MANUFACTURING / SERVICES | https://www.ismworld.org/supply-management-news-and-reports/reports/ism-pmi-reports/ | 規則(暫定) | 毎月: 公式の公表日で暫定を確定。規則の見直しは 2027-06-01 |
| BoE MPC(`moreGlobalSchedules.ts`) | GB_BOE_RATE | https://www.bankofengland.co.uk/monetary-policy/upcoming-mpc-dates | 2026-12-22 | 2027-09-01(2028 の日程の公表後) |
| RBA(同上) | AU_RBA_RATE | https://www.rba.gov.au/schedules-events/board-meeting-schedules.html (自動取得不可) | 2026-12-22 | 2027-09-01 |
| BoC(同上) | CA_BOC_RATE | https://www.bankofcanada.ca/core-functions/monetary-policy/key-interest-rate/ | 2026-12-22 | 2027-09-01 |
| Eurostat 四半期 GDP(同上。暫定) | EU_GDP | https://ec.europa.eu/eurostat/documents/24987/6642470/QNA_release_calendar.pdf | 2026-12-22 | 2027-03-01(weekly calendar で暫定を確定) |
| e-Stat・内閣府(同上。暫定) | JP_UNEMPLOYMENT_RATE / JP_GDP | https://www.e-stat.go.jp/release-calendar/statistics/00200531 、https://www.esri.cao.go.jp/jp/sna/kouhyou/kouhyou_top.html | 2026-12-22 | 2027-03-01 |
| UMich(同上) | US_CONSUMER_SENTIMENT | https://www.sca.isr.umich.edu/ | 2026-12-22 | 2027-03-01 |
| ONS / ABS / StatCan(`gbAuCaSchedule.ts`) | GB_* / AU_* / CA_* の統計 | https://www.ons.gov.uk/releasecalendar 、https://www.abs.gov.au/release-calendar/future-releases 、StatCan の schedule JSON。英国 CPI/コアCPI は ONS の Upcoming 一覧(`...?query=Consumer+price+inflation%2C+UK&release-type=type-upcoming`)と各回のページ・速報ページの「Next release」を照合し、確定(Confirmed)の回だけ入れる(2026-12-22 に 2026-12〜2027-12 の 13 回。2028-01 以降は Provisional のため未登録) | 2026-12-22(英国 CPI)/ 2026-11-18 ほか | 英国 CPI は 2027-09-01(最後の確定回 2028-01-19 の前に 2028 年分が Confirmed になっているか確認)。他は 2027-03-01(表は 2027-05〜08 まで) |
| BoJ・ECB(`centralBankSchedule.ts`) | JP/EU の金融政策会合 | https://www.boj.or.jp/mopo/mpmsche_minu/index.htm 、https://www.ecb.europa.eu/press/calendars/mgcgc/html/index.en.html | 表の checkedAt | 2027-09-01 |

更新手順: 公式ページで日付・時刻・タイムゾーンを確認 → 表の該当ファイルを更新(`checkedAt` を当日に、出典 URL を残す)→ テスト → PR → デプロイ後に scheduler の次サイクル、または `npm run ingest:<job>`(`--dry-run` があるジョブは先に dry-run)。

### 5a. 表の有効期限(valid_until)

- 各表の `validUntil`(YYYY-MM-DD = その日までの予定を載せている)は `src/ingestion/mappings/tableValidity.ts` に集約。期限の 30 日前から `TABLE_VALIDITY` が WARN を出し、`/status` の `issues` に表の識別名が出る(期限切れも WARN のまま。予定が実際に無くなれば SCHEDULE_COVERAGE が ERROR)。
- 表を延長したら `validUntil` を新しい最終日に直す。テストが「`validUntil` は表の最終の日付を超えない」ことを確かめる。規則から生成する表(US_INITIAL_CLAIMS・ISM)は対象外。
- 現在の確認(2026-12-23、20 表すべてを確認): 90 日以内(〜2027-03-23)に期限が来る表は FOMC 議事要旨(2026-12-30)・UMich(2027-01-08)・StatCan(2027-03-15)・JP CPI(2027-03-19)の 4 つ。e-Stat 失業率(2027-03-30)は 97 日後。
  - FOMC 議事要旨: 公式の会合ページ(最終更新 2026-12-09)に 12 月会合の議事要旨の日付は無く(2026 年の 10 月分まで)、2027 年は会合日のみで議事要旨の日付は未掲載。calendar.json(2026-12-23 取得)の議事要旨は 2026-12-30 が最後。公式に無い日付は足さない(規則から作らない)ので表は延長できない。議事要旨の日付が calendar.json に載り次第足す(`ingest:fomc-schedule` も載ったものを自動で足す)。次の確認: 2027-01-20 頃(1/26-27 会合の前)。
  - UMich: https://www.sca.isr.umich.edu/ に載るのは次の 1 回(2027-01-08 の 1 月速報)だけで、年間の予定表は公式サイトに無い(data.sca.isr.umich.edu にも無い)。1/8 の発表後に次回が載ったら足す。次の確認: 2027-01-08 以降。
  - StatCan・JP CPI(2026-12-24 に公式を再確認。**延長できる日付は公式に未掲載**):
    - StatCan: 主要指標の schedule JSON(`schedule-key_indicators-eng.json`)は 2027-03-31 が最後で、CPI は 2027-03-15(2027-02 分)、LFS は 2027-03-12(2027-02 分)が最後。表と同じで新しい回は無い。公式の年間予定 PDF(https://www150.statcan.gc.ca/release-diffusion/2027-eng.pdf、`cal1-eng.htm` からリンク)に 2027-03 以降の日付があるはずだが、自動取得には StatCan のセキュリティチェック(HTML の確認ページ・WebFetch は 403)が返り、中身を読めなかった。確認ページを回避して取る代わりに、人がブラウザで開いて CPI/LFS の日付を読み、`gbAuCaSchedule.ts` の `STATCAN_CPI`・`CA_UNEMPLOYMENT_RATE` に足す(足したら `statcan_release_schedule` の `validUntil` を最終日に直す)。
    - JP CPI: e-Stat の公表予定(https://www.e-stat.go.jp/release-calendar/statistics/00200573)の「全国」の各月分は 2027-02 分(2027-03-19)が最後で、2027-03 分以降は未掲載(統計局 https://www.stat.go.jp/data/cpi/1.html も同じ)。公式に無い日付は足さない。2027-03-19 の前後(2027-02-19 の公表後〜3 月前半)に載ったら足す。
    - どちらも `validUntil` は変えていない(表の最終日のまま)。次の確認: 2027-02-01 と 2027-03-01。
    - ガードとの関係: StatCan 表は 19 行(CPI 系 3 指標×5 回 + 失業率 4 回)、JP CPI は専用パイプラインでガード対象外。StatCan を数か月分(5 行以上 = 約 26% 超)足すと 1 回の追加が 20% を超え、DEV の scheduler ではガードが表を止める(`INGEST_GUARD_OVERRIDE` は DEV の環境に標準では設定されていない)。その場合は内容を確認したうえで、承認を得て `INGEST_GUARD_OVERRIDE=1` 付きで 1 回再実行する。4 行以下ずつ足すなら止まらない。

### 5b. 取り込み前ガード(1 回の増減 20% 上限)

- `ingestOfficialScheduleTables`(BoJ/ECB・GB/AU/CA・US 追加・世界追加・US_INITIAL_CLAIMS の表方式)は、書く前に表ごとに「新規に増える件数」「表から消える(未来・SCHEDULED)件数」を既存件数と比べ、どちらかが 20% を超えるなら**その表は何も書かず**止める。`ingestion_logs` の `error_message` に `ingest_guard_blocked: ...`、`details.guard_blocked` に件数が残り、ジョブは PARTIAL/FAILURE になる。ほかの表は続ける。既存 0 件(初回)は止めない。
- 表を 1 年分延長するなど意図した大きな変更は、中身を確認してから `INGEST_GUARD_OVERRIDE=1` を付けて再実行する(DB に書く実行はこれまでどおり人の承認の範囲)。止まった実行は INGEST_GUARD が WARN にし、`/status` に出る。以後同じジョブが SUCCESS すれば消える。
- 未対応: FOMC・Retail・JP CPI・BLS・Eurostat の専用パイプラインは同じガードをまだ持たない(別途)。

## 6. リリース前ゲートとの対応

- 「データ品質チェックが 7 日連続で異常 0」= `/status` の `data_quality.counts.ERROR` と WARN が 7 日間 0(`ingestion_logs` の `ingest:data-quality-check` の履歴で確認)。
- 「全指標に 60 日先の予定」= SCHEDULE_COVERAGE が OK(月次 45 日・四半期 120 日の期待に従う。設計の 60 日より指標ごとに現実的な値にしてある)。
- 「/status が正常」= `status: "ok"`。サーバーが眠る無料枠では 13 時間ルールで `degraded` になりうるため、常時起動はオーナー判断。

## 7. /api/v1 のレート制限

- 認証済みの `/api/v1` 全ルートに、ユーザー(JWT の `sub`。無ければ IP)ごとの制限を掛ける(`src/plugins/apiRateLimit.ts`、プロセス内メモリのスライディングウィンドウ。Render は 1 インスタンス前提)。認証の後に判定するので、未認証は従来どおり 401。`/health` と `/status` は対象外。
- 既定は **1 ユーザー 1 分 120 リクエスト**。環境変数 `API_RATE_LIMIT_PER_MINUTE` で変える(`0` で無効 = 緊急時に外す用。不正値は 120)。変更は再起動が要る。
- 超えると 429 `{ "error": { "code": "RATE_LIMITED", "message": ..., "reason": "API_RATE_LIMIT" } }` と `Retry-After`(秒)。拒否したリクエストは数えないので、`Retry-After` だけ待てば通る。ログに `api_rate_limited`(ユーザー ID は出さない)。
- 起動直後の再試行(コールドスタートの数回のリトライ)や通常の画面遷移の連続取得は 120/分に遠く及ばない。アドミン API(`/admin`)の制限(トークン 60/分・オーナー 120/分)は別枠で、投稿ごとの制限も従来どおり。
- 再起動でカウントは消える。複数インスタンスにするときは共有ストアの制限に置き換える。

## 8. 画面の鮮度表示(「画面で嘘をつかない」の監査 2026-12-23)

- `data_as_of`(最終更新 + 「更新が遅れています」)を出す画面: 市場分析(`meta.data_as_of`)、カレンダー(`GET /calendar` の `data_as_of`、選択日の見出しの右)、ホーム(`GET /home` の `data_as_of`、画面下)。形は同じ(`as_of` / `is_stale` / `stale_after_hours` / `jobs`)。予定を作る 8 ジョブの最後の SUCCESS のうち最も古い時刻で決め、1 つでも SUCCESS が無い・ログが読めないときは `as_of: null` + `is_stale: true`(時刻を作らず「遅れ」だけ出す)。キーが無い古いサーバーでは何も出さない。キャッシュ表示中のホームは保存時の値を端末の時計でも判定する。
- 個別の欠損の扱い: 価格帯分析は `as_of`(時点)と `missing_reasons`(STALE_DATA など)を文言で出す。イベント詳細・ホームの予想/結果の値は無いとき `--`(0 で埋めない)、`DATA_PENDING` は「結果待ち」。ホームの要人発言は `speeches_status`(取得できていない / 0 件)で言い分ける。検索・指標一覧・要人発言一覧は 0 件と取得失敗を別の文言にしている。
- 追加(v1.51、2026-12-24): 同じ `data_as_of` を、`GET /search`・`GET /indicators`・`GET /indicators/{id}`・`GET /indicators/{id}/events`・`GET /events/{id}`(ロック時も)・`GET /speeches` の応答の先頭階層にも載せた(`src/routes/eventDataAsOf.ts` が `createEventDataAsOfProvider` を使う共通の口。60 秒キャッシュ)。iOS は、指標一覧(件数の右)・検索結果(「検索結果 n件」の右。元は指標一覧の応答)・要人発言一覧(件数の右)・過去の発表日(指標名の右)・指標詳細とイベント詳細(カードの下、右寄せ)に、カレンダーと同じ小さな行 `DataFreshnessLine` で出す。キーが無い古いサーバーでは何も出さない。鮮度の出ない箇所: iOS の検索は `GET /search` ではなく指標一覧と要人発言一覧を端末で絞るため、要人発言の検索結果は指標一覧側の値を使う。

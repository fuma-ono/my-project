# FX Event Analyzer: API詳細設計書 v1.59

**出典**: HQより2026-09-16共有(v1.0、本文)。同日、APIレビュー(Claude Code実施)でのAランク8件・Bランク7件の指摘に対するHQ方針確定を受けv1.1を作成。続けて同日、残課題6件(B-1/B-6/B-7/A-1/B-5/A-6/timezone)への最終回答を受け、v1.2として更新した。

**位置づけ**: 本書はAPI設計ドキュメントであり、API実装・Swift実装・DB Migration・Supabase変更・コード変更は一切行っていない(HQ指示「設計書の修正のみ」)。要件定義書・概要設計書・DB詳細設計書は本書の作成にあたり変更していない。変更が必要と考えられる箇所は43章「他ドキュメントへの変更候補」として報告するに留める。

## 変更履歴

- **v1.0**: HQ作成・共有(本書のベース)
- **v1.59**(2026-12-31、オーナー指示「投稿詳細の新デザイン」。`claude/fx-be-r54`。migration 20261231000001): 『みんなの分析』の投稿詳細用に、(a)コメントへのいいね(`PUT/DELETE /community/comments/{id}/like`、コメントに `like_count` / `liked_by_me`)、(b)返信 1 階層(`parent_comment_id`、`reply_count`、`GET /community/comments/{id}/replies`)、(c)コメントの並び替え(`?sort=latest|popular`)、(d)投稿の「注目価格帯」(`focus_price_band: {low, high} | null`)、(e)作者の自己紹介(`bio`、`PUT /community/me` に追加)を追加(新しい 32.6 節)。応答は追加のみ(既存のキーは変えない)。フラグ `COMMUNITY_COMMENT_LIKES_ENABLED`(既定 ON)。
- **v1.58**(2026-12-28、オーナー指示「みんなの分析 仕様 4・6・7 を実装」。`claude/fx-rank-r52`。migration 20261230000001): 『みんなの分析』にランキング・アプリの分析との比較・予想の答え合わせを追加(新しい 44 章)。`GET /community/rankings` / `GET /community/authors/{id}/profile` / `GET /community/posts/{id}/comparison` / `GET /community/me/history`(すべて GET。応答は追加のみ。既存の応答は変更なし)。フラグは 3 つ(`COMMUNITY_RANKINGS_ENABLED` 既定 ON、`COMMUNITY_COMPARISON_ENABLED` 既定 ON、`COMMUNITY_GRADING_ENABLED` 既定 OFF)。答え合わせの精算ジョブは既定で動かない。
- **v1.57**(2026-11-27、HQ指示「値動き分析の価格点の権利ゲート」。`claude/fx-reaction-analysis-price-gate`。**DB 変更なし・新しいエラーコードなし**): `GET /events/{event_id}/reaction-analysis` の応答のうち、**絶対的な価格水準(価格情報そのもの)= 各窓の `close_price` と `reference.pre_release_price`** を、台帳(`twelvedata_free_internal`)が **`externalDisplay` を `confirmed`(証跡 URL と確認日つき)で確認済みのときだけ**返す。未確認・否認・証跡なし・確認日なしのときは **キーごと省略**(null は返さない。1・5 分の参考窓を含む全窓。`reference` は `pre_release_bar_closed_at` だけになる)。pips・高値/安値の pips・range・比率・ラベル・evidence・過去比較などの分析結果は変わらず返す。**このルートの権利ゲートは変えない**(`commercialUse` + `derivedDisplay` + `storage`。`externalDisplay` が未確認でも 200 で分析結果を返し、`externalDisplay` だけでは開かない)。価格点の有無を端末が知るため `meta` に **`price_points_included`**(bool)を追加(項目の追加だけ。`no usable pair` の 200 でも付く)。判定は静的な台帳だけで、環境変数・クエリ・ヘッダでは切り替えられない(迂回フラグなし)。台帳の既定(全項目 `unconfirmed`)は 403 のまま(DB を読まない)。テクニカル分析・strategy-analysis・planLimits・他機能の必要権利は変更なし。
- **v1.56**(2026-11-27、HQ指示「① イベント値動き分析 API」。`claude/fx-event-reaction-analysis` で追加。**フラグ OFF が既定・権利ゲートあり・DB 変更なし(migration なし)**): 新設 **`GET /events/{event_id}/reaction-analysis?fx_pair_id=<uuid>`**(`fx_pair_id` 省略時は strategy-analysis と同じ既定ペア。他のクエリ項目は無視)。発表後の 1 分足の終値の動きを、窓ごとに **記述的に** 分類して返す(価格の予測・売買の助言ではない)。読み取り時に fx_prices の 1 分足と event_price_reactions から計算し、ラベルは保存しない。**処理の順**(上で打ち切り): 認証(Bearer)→ `PRICE_FEATURES_ENABLED` が false なら 404 `NOT_FOUND`(DB を読まない)→ データ権利台帳が feature `eventReactionAnalysis` を確認済みでなければ 403 `DATA_RIGHTS_UNCONFIRMED`(`error.missing` に `sourceId:right` の一覧。静的な台帳で DB を読まない。技術チャート API と同じコード・同じ形。迂回フラグなし)→ `VIEW_BASIC_EVENT`(無ければ 403 `FEATURE_NOT_ENTITLED`)→ `VIEW_ADVANCED_STATS` が無ければ 200 `{available:false, required_entitlement:'VIEW_ADVANCED_STATS'}`(他のキーは null / 空。価格・イベントのテーブルは読まない)→ 入力検証(422 `VALIDATION_ERROR`)→ 404 `EVENT_NOT_FOUND` → 404 `FX_PAIR_NOT_FOUND`(使えるペアが 1 つも無い指標は 200 で `fx_pair:null`・`windows:[]`)。新しいエラーコードは追加しない。**応答**(`data` ラッパーなし。strategy-analysis と同じ): `event_id` / `available` / `required_entitlement` / `event` / `fx_pair` / `selectable_pairs` / `market_event`(同時発表の束ね。`label_shared`)/ `meta`(`param_set_id`='rx-v1'、`param_set_status`='PROVISIONAL'、`params_hash`、`params`、`classifier_version`、`data_source`、`bars_as_of`、`computed_at`、`time_basis`、`rights_ledger`、`history_limits`)/ `dst_mismatch_caution` / `reference`(P0)/ `baseline`(σ。`pre_window_overlaps`)/ `initial`(最初の 2 分)/ `windows`(minutes=1,5,15,30,60 の固定順 5 要素)/ `history`(過去比較。15・30・60 分窓だけ)。**窓**: `data_status`('AVAILABLE'|'UNAVAILABLE'|'DATA_PENDING')と `pips` / `close_price` / `high_pips` / `low_pips` / `range_pips`(= high_pips − low_pips)は既存の event_price_reactions と同じ値。`classification_status`('CLASSIFIED'|'UNDETERMINED'|'REFERENCE_ONLY'|'PENDING')、`label`('CONTINUATION'|'PULLBACK'|'FULL_RETRACE'|'REVERSAL'|'UNDETERMINED'|null)、`reason`、`evidence`(`initial_z` / `peak_offset_pips` / `worst_pullback_pips` / `worst_pullback_ratio` / `final_offset_pips` / `final_retracement_ratio` / `final_offset_in_noise_units` / `borderline`。CLASSIFIED のときだけ)、`overlap`(`has_overlap` と、窓 (T, T+n] に重なる他の予定・要人発言の一覧)。1 分窓は `REFERENCE_ONLY`/`WINDOW_TOO_SHORT`、5 分窓は `REFERENCE_ONLY`/`WINDOW_EXCLUDED_BY_PARAMS`(値は返す・label は null)。まだ閉じていない窓(終了 + 確定待ちの 2 分)は `PENDING`(label null)。UNDETERMINED の `reason`: `RELEASE_TIME_NOT_EXACT` / `NO_PRICE_DATA` / `MISSING_BARS` / `BASELINE_UNAVAILABLE` / `NO_INITIAL_MOVE` / `SMALL_INITIAL`。欠けた 1 分足は補間・推測しない(その窓だけ `MISSING_BARS`)。**頂点・谷の時刻は応答に含めない**。**過去比較**(`history.windows[]`): 同じ指標・同じペア・同じ窓の、この発表より前の RELEASED・EXACT の発表を新しい順に最大 10 件(1 分足が無いものも `NO_PRICE_DATA` の標本として数える)。判定できた標本が 3 件以上のときだけ `status:'OK'` で `shares` と `dominant_label`(同数なら null)を返し、3 件未満は `INSUFFICIENT_SAMPLE`(0 件は `NO_HISTORY`)で割合・最多ラベルは null。`sample_count` / `min_required` / `max_samples` / `determined_count` / `undetermined_count` / `undetermined_by_reason` / `overlap_count` / `class_counts` / `samples[]` は常に返す。件数の上限は planLimits の `history_events_max` を使わない(1.0 の FREE は null=上限なし、PRO は 20 で、プランで分析が変わり計算量が無制限になるため。strategy-analysis の固定 5 / 3 と同じ考え方で、分析パラメータの 10 / 3)。**時刻**: 保存・応答の時刻は UTC。基準変動 σ の「同じ時刻帯」は America/New_York の時計(夏時間は IANA で処理)。米国と欧州/英国で夏時間の切替日がずれる期間(2026: 03-08〜03-29、10-25〜11-01。from 含む・to 含まない)の発表には `dst_mismatch_caution:{active:true, reason:'US_EU_DST_TRANSITION_DATES_DIFFER', from_date, to_date}`(事実のフラグ。ラベルは返す。豪州・NZ は未対応)。**パラメータ**: レジストリのパラメータセット rx-v1(暫定: 窓 1/5/15/30/60、分類窓 15/30/60、w0=2、k_small=2.0、k_pb=2.0、r_push=0.5、r_full=0.85、ρ=1.0、φ=0.25、直近 3 本の中央値、欠け足の許容 0。実イベント 13 件・独立 3 件相当で統計的に検証できていない)。既存のセットは書き換えず、変更は新しい id(再分類レポート `scripts/reclass-report.ts` で遷移を確認してから採用)。**データ権利台帳**: 権利を **生データ**(`storage`・`redistribution`)と **分析結果**(`commercialUse`・`derivedDisplay`=派生値の商用の外部表示・提供)に分けて記録し、台帳の項目に `providerName` / `termsUrl` / 各権利の `confirmedAt` / `evidenceUrl` を持つ。`eventReactionAnalysis` が必要とするのは `commercialUse` + `derivedDisplay` + `storage`(確認日・提供元名・規約 URL の記録も必要)。生データの再配布(`redistribution`)は必須にしない。生の足(candles)を返す技術チャート(`chartHistory`)だけが `redistribution` を追加で必要とする。`twelvedata_free_internal` はすべて未確認のまま(どの環境でも 403)。**`GET /entitlements`**: トップレベルに任意の **`event_reaction_analysis_enabled`**(既定 false。`PRICE_FEATURES_ENABLED` が true で台帳が確認済みのときだけ true。`technical_analysis_enabled` と同じ作り。VIEW_ADVANCED_STATS の有無とは別)を追加(項目の追加だけ)。**既存 API は変更なし**(`GET /events/{id}/strategy-analysis` は応答のバイト一致をスナップショットテストで固定)。画面設計者向けの応答の定義は fx-dev-records の `reaction_analysis_api_schema_for_designers.txt`。
- **v1.55**(2026-11-26、HQ指示「テクニカル分析 API(P2→P3 の橋渡し)」。`claude/fx-ta-api` で追加。**フラグ OFF が既定・DB 変更なし**): 新設 **`GET /fx-pairs/{fx_pair_id}/technical?timeframe=5m|15m|30m|60m|4h|1d&limit=N&indicators=sma20,ema50,rsi14,atr14,macd,bollinger,stoch`**。`data` = `{fx_pair_id, symbol, timeframe, candles:[{t(ISO 8601 UTC・足の開始),o,h,l,c}], indicators:{<名前>: 数値配列(candles と同じ長さ・同じ並び。ウォームアップ区間は null)。macd は {macd,signal,histogram}、bollinger は {middle,upper,lower}、stoch は {k,d}}, key_zones:[{kind:support|resistance|at_price(最後の終値に対する位置),lower,upper,center,touches,high_touches,low_touches,first_t,last_t}], meta}`。`indicators` の指定は任意(省略時は空)。`sma|ema|rsi|atr` + 期間 2〜400、`macd`(12,26,9)・`bollinger`(20,±2σ)・`stoch`(14,3,3)は固定、最大 8 個、重複は除く。`limit` は 1〜1500(既定 300)。指標は返す窓の中だけで計算する(最初の `期間-1` 本は null。ウォームアップ用の追加読み出しはしない)。数値は小数 6 桁に丸める。`meta` = `{timeframe, convention:'NY17', bar_count, requested_limit, applied_limit, source_row_cap_hit, source_bar_count, expected_source_bars, has_gaps, partial_last, data_source, rights_ledger:{entry_id,status:'confirmed',features,evidence_urls}}`。1d は米国東部 17:00 区切りの FX 日(夏時間は自動、日曜 17:00 の開場が月曜の足)、4h は NY 時計 17/21/01/05/09/13 区切り。4h・1d は DB に保存されていないため、保存済みの 60m 足から計算して返す(DB の `60m` とエンジンの `1h` の対応はアダプタで明示)。取得行数の上限(technical limit)は 1 リクエストあたり保存足 10,000 行(新しい順に読む。1d の `applied_limit` は最大 415)。上限で打ち切られたとき `source_row_cap_hit` が true で、4h/1d は不完全かもしれない先頭の足を捨てる。`has_gaps`/`expected_source_bars`: 週末の休場(金曜 17:00 NY〜日曜 17:00 NY)は欠損に数えず、それ以外の欠けた足だけ数える(4h/1d は各足の expectedBars と barCount の比較)。欠けた足を補間・生成することはない。`partial_last` は 4h/1d の最後の足が確定していないこと(5m〜60m の保存足は確定済みとして扱う)。**ゲートの順序**: (1) `TECHNICAL_ANALYSIS_ENABLED`(`'true'` だけが有効、既定 false)と `PRICE_FEATURES_ENABLED` の両方が true でなければ、権限・DB の確認より前に既存の `404 NOT_FOUND`(新しいコードなし)。(2) データ源の権利の台帳(`src/domain/technical/rightsRegistry.ts`。現在は `twelvedata_free_internal` で全項目 `unconfirmed`)で `chartHistory`・`technicalIndicators`・`keyZones` が、`confirmed` かつ証跡 URL つきでなければ、新設の **`403 DATA_RIGHTS_UNCONFIRMED`**(`error.missing` に足りない `データ源:権利` を列挙。DB は読まない)。理由: フラグ OFF は「機能が無い」(404)、フラグ ON で権利だけ未確認は「運用上、意図して閉じている状態」で、診断できるよう別コードにした。プラン(`FEATURE_NOT_ENTITLED`)とは別の軸。本番では台帳が未確認のため、フラグを両方 true にしても閉じたまま。(3) 入力検証は既存どおり `422 VALIDATION_ERROR`(不正な timeframe・limit・indicators・fx_pair_id)。未知の通貨ペアは `404 FX_PAIR_NOT_FOUND`。**`GET /entitlements`** に最上位の **`technical_analysis_enabled`**(bool)を追加(項目の追加だけ): 両フラグが true で、台帳が確認済みのときだけ true(= このルートが 200 を返せる)。既定 false。プラン制限は付けない(1.0 は無料のみ)。DB の変更は無し。
- **v1.54**(2026-11-26、HQ指示「日銀・ECBの会合日程の表示」): `GET /events/{id}` の `event` に、任意の項目 **`meeting`**(オブジェクト。無いときはキーごと無い)を追加(項目の追加だけ)。provider が `boj_meeting_schedule` / `ecb_meeting_schedule` の予定で、`economic_event_meetings`(service_role だけが読める)に行があるときだけ付く: `start_date`・`end_date`(会合の初日・最終日。現地の日付 `YYYY-MM-DD`)、`source_url`(公式ページ。https のみ)、`source_name`(`日本銀行` / `欧州中央銀行(ECB)`)。時刻・政策金利の値・予想・結果は無い(決定の公表時刻は未確認で、`release_datetime_precision` は `DATE_ONLY`)。表が無い・行が無い・読めない・URL が https でないときは `meeting` を付けない(詳細は今までどおり返る)。ロックした発表でも同じ(値ではない)。古い iOS は未知の項目を読み飛ばす。追加(同日): `GET /indicators` の各行と `GET /indicators/{id}` の `indicator` に、任意の **`next_release_precision`** / **`latest_release_precision`**(次回・前回の発表の `release_datetime_precision`。`DATE_ONLY` なら端末は時刻を出さない。無ければ null)と **`result_type`**(`VALUE` / `NONE`。日銀 `BOJ_RATE`・ECB `EU_ECB_RATE` は `NONE` = 結果の値が無い。端末は過去イベント比較を出さない)を追加。`latest_event` に `release_datetime_precision` を追加。`GET /indicators/{id}/events` の行は既に `release_datetime_precision` を持つ。カレンダー等の `result_type` も、この2指標は `NONE`(発表時刻を過ぎたら「公表済み」)。DB の変更は無し。
- **v1.53**(2026-11-11、HQ指示「要人発言: 本文取得と要約生成を別々の工程として扱う」。`claude/fx-speech-pipeline` で追加。migration 20261111000001): 要人発言(SpeechSummary)に **`summary_method`** を追加(項目の追加だけ)。`EXTRACTIVE_EN` = 公式の本文(英語)から文をそのまま抜き出した要約(最大3文・700字。訳さない・言い換えない・言語モデルや有料 API は使わない)。null = 工程で作った要約ではない。**`summary_status` が `FAILED` を返すようになった**(要約の工程 `npm run ingest:speech-summaries` が本文から要約を作れなかったとき。理由は DB の `summary_error` に残し、API には出さない)。`GENERATING` は今も返さない。本文の保存は、権利を確認できた発言元だけ(今は FRB。Board のサイトは public domain・出典の明記)。ECB は「著者名の付いた文書の再掲には事前の書面の許可が要る」ため本文を保存せず、`body_status` = `NOT_APPLICABLE`(URL は残す)、要約も作らない(`summary_status` は `NOT_AVAILABLE`)。**日本語の要約はまだ無い**(言語モデルが要り、有料 API の承認が要る)。**DB の列の追加が必要**(DEV への適用は承認の後)
- **v1.52**(2026-11-10、HQ指示「要人発言本文の取得・保存機能」。`claude/fx-speech-body` で追加。migration 20261110000001): 要人発言(SpeechSummary)に **`source_url`**(公式の発言ページの URL。FRB は federalreserve.gov/newsevents/speech/…、ECB は ecb.europa.eu/press/key/… の https だけ。分からなければ null)と **`body_status`**(本文の取り込みの状態: `PENDING` / `FETCHED` / `FAILED` / `NOT_APPLICABLE`)を追加(項目の追加だけ)。**本文そのものは返さない**(ECB の講演が「著者名の付いた文書」の例外に当たるかなど、再掲の権利が未確認)。本文は `npm run ingest:speech-bodies` が公式ページから取り出して `speech_events.speech_body` に保存する(推測で補わない)。あわせて、ECB の press の RSS の講演を `PUBLICATION_TIME`(v1.41。一覧・詳細に出る、相場反応・過去比較・発言前の通知の対象外)として取り込み、公式ページの URL を入れる(今までは全部 TIME_NOT_EXACT で飛ばしていたため、DEV の ECB の発言が0件だった)。インタビューは今までどおり入れない。**DB の列の追加が必要**(DEV への適用は承認の後。Backend を Render に出すのは、マイグレーションの後でないと発言の API が失敗する)
- **v1.51**(2026-11-10、HQ決定「要人発言の要約機能改善」。`claude/fx-speech-summary-status` で追加): 要人発言(SpeechSummary。`GET /speeches`・`GET /speeches/{id}` ほか、SpeechSummary を返すところ全部)に **`summary_status`** を追加(項目の追加だけ。`summary` は今までどおり)。値は `NOT_AVAILABLE`(要約が無い。要約を作る仕組みはまだ無いので、`summary` が null・空のときはこれ。発言前・中止も)・`READY`(`summary` がある)・`GENERATING`・`FAILED`(要約を作る仕組みを入れたときのための値。**今は返さない**。DB に状態の列は無い)。iOS は `status`(発言前・中止)と `summary_status` で表示を分ける(`NOT_AVAILABLE` は「この発言の要約データはありません」)。要約の中身は作らない(推測で埋めない)。DB の変更は無し
- **v1.1**(今回): APIレビューのAランク8件・Bランク7件に対するHQ方針確定(2026-09-16)を反映
  - A-1: `GET /events/{event_id}/revisions`を新設(16.1節)。Event Detail APIに改定有無を判定できる情報を追加(14章)
  - A-2: Event Detailの`related_fx_pairs`に軽量なMarket Reaction Summary(5m基準)を追加(14章)
  - A-3: Data QualityのDB↔API状態名マッピング表を明記。`NOT_ANALYZABLE`はBackendの分析可否判定により生成される旨を明記(7章)
  - A-4: `Profile.timezone`案を撤回。Home等のRequestで明示的にtimezoneを受け取る方式に変更。Account APIからtimezone項目を削除(6章・24章)
  - A-5: Currencyマスタは復活させず、静的Code→Nameマッピングで対応する方針を明記(23章)
  - A-6: `event_name`はDBに追加せず、Event検索は`EconomicIndicator.name`/`code`基準に変更。要件定義書等の`event_name`記載は変更候補として報告(23章、43章)
  - A-7: `DATA_PENDING`/`DATA_UNAVAILABLE`をError Codeから削除。200 OK + status fieldの原則を明記(4章・7章)
  - A-8: Historical Comparison APIに`timeframe=all`を追加(21章)
  - B-1: Entitlement・Endpoint対応表を追加(27.1節)
  - B-2: Reaction API `timeframe=all`のResponse形状(配列)を明記(18章)
  - B-3: Search Filterの範囲をfeatures.md/要件定義書のSource of Truthに基づき現状維持と確認(23章)
  - B-4: Historical ComparisonのeventsにPaginationを追加(21章)
  - B-5: Partial Match Search性能についてpg_trgm + GIN Index案を技術検討として明記、DB設計への変更候補として報告(23章、43章)
  - B-6: `available_timeframes`の算出条件に`release_datetime_precision`を反映するルールを明記(11.1節)
  - B-7: Backend↔Postgres接続方式について技術提案を明記(2.3節)
- **v1.2**(今回): v1.1で残課題として提示した6件(B-1/B-6/B-7/A-1/B-5/A-6/timezone)への最終回答(2026-09-16)を反映
  - B-1: Advanced Statisticsを段階的制御(`available`/`required_entitlement`/`data`)の具体的なResponse形状として確定(21.2節・27.1節)
  - B-6: `release_datetime_precision`→`available_timeframes`ルールを保守的な初期ルールとして正式確定(将来調整可能)(11.1節)
  - B-7: service_role接続 + Backend Authorizationを正式採用。7段階の処理順序を明記(2.3.1節)
  - A-1: Revision APIはEntitlement制限なし(認証済みユーザーなら取得可能)と確定(27.1節)
  - B-5: pg_trgm + GIN Index案を正式採用。対象カラムをdb-design.mdへ追記(db-design.md側の変更、本書23.2章から参照)
  - A-6: `event_name`関連は要件定義書側の変更候補として確定(要件定義書は今回も変更していない)(43章)
  - timezone: Request Parameter方式を正式採用として再確認(6章、変更なし)
- **v1.3**(今回): 全設計横断監査(H-2/M-3/L-5/L-6)での確定事項を反映(2026-09-16)
  - H-2: Homeの「最近のイベント」は当日中に`RELEASED`になったイベントを指すと定義を明確化。専用API・フィールド追加は不要と確認(12章)
  - M-3: `max_upward_pips`/`max_downward_pips`をDB保存値としてそのまま返す方式に変更(旧: API応答時に都度計算。18.1節)
  - L-5: 30章の画面対応表にSCR-010(Login)を追加。Supabase Auth SDK直接利用のためBackend Endpointなしと明記
  - L-6: `event.revision_status`がDB保存値ではなくBackendによる動的算出値であることを明記(14.3節)
- **v1.4**(今回): 設定サブ画面SCR-018〜026の正式仕様(HQ確定 2026-10-02)を反映
  - `DELETE /account`を新設。物理削除(24.3節)
  - `GET /settings`・`PATCH /settings`を新設。通知対象・表示・チャート設定の保存(24.4節・24.5節)
  - `POST /subscription/verify`を新設。StoreKit 2の署名済みTransactionをBackendで検証し購読状態を保存(25.1節)
  - Pro商品(月額・年額)とPRO Entitlement付与ルールを確定(25.2節・28章)
  - 30章の画面対応表にSCR-018〜026を追加
- **v1.5**(2026-10-05): SCR-015 アカウント情報(HQ参考画像)の実装に伴い、`GET/PATCH /account`に`display_name`・`birth_date`を追加(24.1節・24.2節)
- **v1.6**(2026-10-05): SCR-016 通知設定の作り直しと要人発言(HQ指示 2026-10-05)
  - `GET/PATCH /settings`の`notifications`を新形状に変更(24.4節・24.5節)。通知は「保存のみ」から端末内ローカル通知へ
  - `GET /notifications/upcoming`を新設(24.6節)
  - `GET /speeches`・`GET /speeches/{speech_id}`を新設(14.4節・14.5節)。Error Code `SPEECH_NOT_FOUND`を追加
  - `GET /fx-pairs`を新設(13.5節)
- **v1.7**(2026-10-06): SCR-016 通知設定に「通知しない時間帯」を追加。`GET/PATCH /settings`の`notifications`に`quiet_hours_enabled`・`quiet_start`・`quiet_end`を追加し(24.4節・24.5節)、`GET /notifications/upcoming`で該当時間帯の通知を除外する(24.6節)
- **v1.8**(2026-10-06): SCR-017 プラン・購読管理の画面実装に合わせ、`GET /subscription`のResponseに`product_id`(月額・年額の商品)を追加(25章)
- **v1.9**(2026-10-06): SCR-018 表示・地域設定 / SCR-019 チャート設定(画面番号はui-screens.mdに合わせる。30章の表は旧番号SCR-020 / SCR-021のまま)の項目を追加。`GET/PATCH /settings`の`display`に`theme`・`text_size`・`date_format`・`time_format`・`currency`・`week_start`、`chart`に`chart_type`・`show_indicators`・`indicator_ma`・`indicator_bollinger`・`indicator_macd`・`indicator_rsi`・`indicator_stochastic`・`crosshair`・`price_line`を追加(24.4節・24.5節)
- **v1.10**(2026-10-06): SCR-020 ヘルプ・お問い合わせ(画面番号はui-screens.md)のSupport APIを追加。`POST /support/requests`・`GET /support/requests`を新設(24.7節・24.8節)。問い合わせ・フィードバックを保存し、ルールとテンプレートで自動返信する(LLMは使わない)。意味のない内容・迷惑な内容には返信しない。不具合の報告はBackendがGitHub Issueとして登録する。1ユーザー1時間あたり5件を超えると`429 RATE_LIMITED`(35章)。Backend環境変数`GITHUB_ISSUES_TOKEN`・`GITHUB_ISSUES_REPO`を追加(任意、サーバーのみ)
- **v1.11**(2026-10-07): レビュー指摘の修正。`POST /support/requests`の判定ルールを調整(NFKC正規化、丁寧語・短い日本語の扱い、相場の「落ちた」や否定表現を不具合にしない、画像共有URLは件数に数えない、禁止語の誤判定の削減)、送信回数の上限を保存と同時に判定する方式に変更(同時送信で上限を超えない)、GitHub Issueで削除する個人情報にカード番号・7桁以上の数字列を追加(24.7節)。`POST /subscription/verify`のResponseに`product_id`を追加し`GET /subscription`と同じ形にそろえた(25.1節)
- **v1.13**(2026-10-08): `GET /home`の`events`の各行に`unit`(指標の単位。`economic_indicators.unit`、未登録は`null`)を追加(12章)。ホームの「予想・前回」を単位付きで表示するため
- **v1.12**(2026-10-07): SCR-026 ホーム通貨ペア編集を追加。`GET/PATCH /settings`に`home.fx_pairs`(ホームに表示する通貨ペア。最大3件・配列の順 = 表示順、`null` = 既定)を追加(24.4節・24.5節)。`GET /home`の`major_fx`は`home.fx_pairs`の通貨ペアをその順で返し、未設定なら既定の`USDJPY`・`EURUSD`・`EURJPY`を返す(12章)。`major_fx`の各行の形は変えない
- **v1.14**(2026-10-08): SCR-010 経済カレンダー(画面番号はui-screens.md)のAPIを追加。`GET /calendar`を新設(14.6節)。期間内の経済指標イベントと要人発言を1つの一覧(`items`)にまとめ、日時の昇順で返す。期間は62日以内・Paginationなし。必要なfeature_codeは`VIEW_BASIC_EVENT`(27.1節)
- **v1.15**(2026-10-08): 無料プラン(FREE)と有料プラン(PRO)の利用上限(HQ決定 2026-10-08)を追加(28.1節)。`GET /entitlements`に`plan`・`limits`と`timezone` Queryを追加(27章)。`GET /calendar`に`timezone` Queryを追加し、プランの期間外は`403 PLAN_LIMIT_EXCEEDED`(PROなら見られる場合)/ `422 VALIDATION_ERROR`(どのプランでも見られない場合)にする(14.6節)。`PATCH /settings`で無料プランの通知の重要度・通貨ペアの上限を確認する(24.5節)。`GET /notifications/upcoming`は保存済みの設定に無料プランの上限を当てはめて絞り込む(24.6節)。`GET /indicators/{id}/comparison`は過去の発表回をプランの上限件数(直近から)に絞り、`history_limit`を返す(21章)。Error Code `PLAN_LIMIT_EXCEEDED`を追加(4章)
- **v1.16**(2026-10-09): SCR-006 指標詳細の再デザイン(HQ指示 2026-10-09)。`GET /indicators`・`GET /indicators/{id}`の`indicator`に`name_en`(英語名、未登録は`null`)と`key_points`(注目される理由の短文の配列、未登録は`[]`)を追加し、`description`(概要)は日本語1〜2文とした(13章)。`GET /calendar`の各行に`indicator_id`(`INDICATOR`はイベントの指標ID、`SPEECH`は`null`)を追加し、カレンダーから指標詳細を開けるようにした(14.6節)
- **v1.17**(2026-10-09): SCR-007 イベント詳細の再デザイン(HQ指示 2026-10-09)。`GET /events/{id}`に`major_fx_reactions`(主要通貨ペアの値動き。イベントの通貨を含む通貨ペア最大4件 × `1m`・`5m`・`15m`の`pips`・`change_percent`・`analysis_status`)を追加(14.1節)。`related_fx_pairs`は変えない。必要なfeature_codeは`related_fx_pairs[].reaction`と同じく`VIEW_BASIC_EVENT`のみ
- **v1.19**(2026-10-09): `GET /events/{event_id}/reaction/chart`の表示範囲を時間足ごとに(1m 前後15分・5m 前後60分・15m 前後3時間)。Responseに`window_from` / `window_to`を追加
- **v1.18**(2026-10-09): SCR-008 相場反応詳細の「一般的な見方」(HQ決定 2026-10-09)。`GET /indicators`・`GET /indicators/{id}`の`indicator`に`market_view_above`(結果が予想を上回ったときの一般的な見方)・`market_view_below`(下回ったとき)を追加(13.2節)。人が書いた日本語1文の定型文(AI生成ではない)で、未登録は`null`
- **v1.20**(2026-10-13): SCR-005 指標一覧の次回発表(HQ指示 2026-10-13)。`GET /indicators`の各行と`GET /indicators/{id}`の`indicator`に`next_release_datetime`(次回発表日時。現在以降で最も早い`status = SCHEDULED`のEvent、無ければ`null`)・`next_event_id`(そのEventのID、無ければ`null`)・`latest_release_datetime`(最新の`status = RELEASED`のEventの発表日時、無ければ`null`。次回発表が無いときの表示用)を追加(13.2節)。`GET /indicators`の`sort`に`next_release`(次回発表の昇順、次回発表が無い指標は後ろ、同じなら名前順)を追加(13.1節)。既定の並び順(`name`)は変えない
- **v1.21**(2026-10-13): 指標の一覧画面の表示名(HQ指示 2026-10-13)。`GET /indicators`の各行と`GET /indicators/{id}`の`indicator`に`display_name`(一覧画面の表示名。例: `消費者物価指数（CPI）`・`FOMC政策金利`。HQの表示名ルール(indicator-display-names.md)に従って人が登録した短い名前、未登録は`null`)を追加(13.2節)。同じ名前をどの画面でも使えるよう、`GET /calendar`の`INDICATOR`の行(14.6節、`SPEECH`は`null`)と`GET /home`の`events`(12章)にも`display_name`を追加。`name`・`title`・`indicator_name`は変えない
- **v1.22**(2026-10-13): 指標の表示名をすべての画面に(HQ指示 2026-10-13)。v1.21の`display_name`(`economic_indicators.display_name`、未登録は`null`)を次にも追加: `GET /events/{event_id}`の`event`(14.1節)、`GET /events/{event_id}/history`の`event`(20章)、`GET /indicators/{indicator_id}/comparison`の`indicator`(21章、timeframe単一指定・`all`の両方)、`GET /notifications/upcoming`の各`items`(24.6節、`INDICATOR`のみ。`SPEECH`は`null`)、`GET /search`の`indicators`の各行と`events`の各行(23章)。`GET /indicators/{indicator_id}/events`の各行は指標名を持たないため追加しない。`name`・`title`・`indicator_name`は変えない
- **v1.24**(2026-10-13): 要人の公式写真(HQ指示 2026-10-13「FRBは公式写真で、そのほかは頭文字と機関の色で」)。`speakers.photo_url`(text, null可)を追加し、`GET /speeches`・`GET /speeches/{id}`の`speaker`に`photo_url`(string|null)を追加。入れてよいのは自由に使える公式写真だけ(FRB理事の公式写真は米国政府の著作物でパブリックドメイン)。null の要人はアプリが名前の頭文字と機関の色で表示する
- **v1.23**(2026-10-13): アプリ内の通知一覧(HQ指示 2026-10-13「おすすめの通知仕様」、notification-inbox-spec.md 6章)。`GET /notifications`(24.9節。`GET /notifications/upcoming`と同じ条件で選んだ通知のうち通知時刻を過ぎたものをサーバーに記録して返す。`order=desc|asc`・`kind`、`{ items, unread_count }`)、`POST /notifications/{id}/read`(24.10節、`{ id, read_at }`)、`POST /notifications/read-all`(24.11節、`{ updated }`)を追加。テーブル`notification_inbox`(一意制約`(user_id, kind, target_id, trigger)`、保存期間 INDICATOR/SPEECH/SYSTEM 30日・RATE_ALERT/CALENDAR_UPDATE 7日)と、期限切れを消す日次ジョブ`npm run jobs:cleanup-notifications`を追加。`GET /notifications/upcoming`は変えない
- **v1.26**(2026-10-14): 過去イベント比較の表(HQ指示 2026-10-14の参考画像)。`GET /indicators/{indicator_id}/comparison`の`events[]`に`pips_by_timeframe`(`{"1m", "5m", "15m"}`、値は number|null。選んだ`timeframe`に関係なく常に付く)を、`indicator`に`country_code`・`currency_code`・`unit`を追加。統計(`stats`/`stats_by_timeframe`)は従来どおり選んだ時間足だけで計算する
- **v1.25**(2026-10-13): 要人の写真を自前で配信。federalreserve.gov の利用条件(特に断りがなければパブリックドメインで許可なく複製・配布可、出典として FRB を示す。リンクは可だがフレーム内表示は不可)に従い、直リンクをやめて Backend が複製を配信する。`GET /api/v1/speaker-photos/{file}`(14.7節。**認証なし**、`Cache-Control: public, max-age=86400`)を追加。`speakers.photo_url`は`null` / 絶対URL / key`speaker-photos/<file>`のいずれかを持ち、APIは常に**絶対URL**(key は`${PUBLIC_BASE_URL}/api/v1/speaker-photos/<file>`。環境変数`PUBLIC_BASE_URL`が未設定ならリクエストの`protocol://host`)か`null`で返す(`GET /speeches`・`GET /speeches/{id}`の`speaker.photo_url`)。`GET /calendar`の各行に`speaker_photo_url`(SPEECHは発言者の写真、INDICATORと写真の無い要人は`null`)を追加。FRB理事会の現メンバーに合わせ、パウエル氏の役職を「FRB理事」に直し、ケビン・ウォーシュ(FRB議長)・フィリップ・ジェファーソン(FRB副議長)・ミシェル・ボウマン(FRB副議長（金融監督担当）)・マイケル・バー(FRB理事)・リサ・クック(FRB理事)を追加(Migration `20261013000004_frb_speakers_self_hosted_photos.sql`)。写真を入れるのは FRB の要人だけ(ほかの機関は利用条件が未確認のため`null`)。`GET /home`は要人発言を返さないため変更なし(UIスクリーンショット用モックの`speeches`の各行には`speaker_photo_url`を追加)。`GET /search`は要人を返さないため変更なし

- **v1.27**(2026-10-15): ホームの要人発言と、レートアラート・カレンダー更新の通知(notification-inbox-spec.md 7章・8章)。`GET /home`に`speeches`(直近7日の発言済み(`DELIVERED`)の要人発言、新しい順・最大3件。UIスクリーンショット用モックと同じ形。値動きの`reaction_*`はデータが無いため`null`)を追加(12章)。`GET /rate-alerts`・`POST /rate-alerts`・`DELETE /rate-alerts/{id}`を追加(24.12〜24.14節。有効なアラートの上限 FREE 1件・PRO 10件、28.1節)。`GET /notifications`は、本人の有効なレートアラートを最新の価格で判定して`RATE_ALERT`の行を、直近7日の予定の変更(日時の変更・中止)から`CALENDAR_UPDATE`の行を記録する(24.9節)。テーブル`rate_alerts`・`event_schedule_changes`(DBトリガーで記録)と、全員分を判定するジョブ`npm run jobs:evaluate-rate-alerts`を追加
- **v1.28**(2026-10-15): 要人発言の値動き(HQ指示 2026-10-15)。`GET /speeches/{id}`に`reactions`(発言者の通貨を含む主要ペア最大4件 × 発言前の価格と`1m`・`5m`・`15m`の`pips`。発言済み(`DELIVERED`)の発言だけ、それ以外は`[]`)を追加(14.5節)。`GET /speeches/{id}/reaction`(14.8節、`GET /events/{id}/reaction`と同じ形)・`GET /speeches/{id}/reaction/chart`(14.9節、`GET /events/{id}/reaction/chart`と同じ形・同じ表示範囲)・`GET /speakers/{speaker_id}/comparison`(14.10節、要人ごとの過去の発言の比較。上限は`history_events_max`)を追加。要人発言の値動きは保存せず、`fx_prices`の1分足から**API応答時に計算する**(14.11節。保存テーブル・ジョブは追加しない。18.1節の「pips系はDB保存値を返す」は経済指標イベントのみの方針)。価格が無い値は`null`(`DATA_UNAVAILABLE`)で、補った値は返さない。Error Code `SPEAKER_NOT_FOUND`(404)を追加
- **v1.29**(2026-10-15): データ取得の正確さの仕組み(data-sources.md、db-design.md v4.15)。**Endpoint・Response の形は変えない。** (1) Ingestion Worker が検証・公式統計との照合で保留にした経済指標の値(`ingestion_staged_values`)はどのAPIも返さない。保留中のイベントは `data_status` = `DATA_PENDING`・`snapshot` = `null`(7.3節)。(2) 2つ目の取得元と合わなかった1分足(`fx_prices.verification_status = UNVERIFIED`)は、チャート(`/reaction/chart`)・最新価格(`GET /home` の major_fx、レートアラートの判定)・要人発言の値動き(14.11節)で使わない。欠けた足と同じ扱いで、補わない(必要な値は `null` / `DATA_UNAVAILABLE`)
- **v1.30**(2026-10-16): FREEの機能の付与(HQ指示 2026-10-16)。**Endpoint・Response の形は変えない。** これまでFREEの機能(`VIEW_BASIC_EVENT` / `VIEW_HISTORICAL` / `VIEW_MARKET_REACTION`)は`entitlements`の行が無いと使えず、その行を入れる処理がどこにも無かったため、登録したばかりのユーザーが`GET /speeches`・`GET /calendar`・`GET /events/{id}`などで`403 FEATURE_NOT_ENTITLED`になっていた。全ユーザーが持つ機能を`default_entitlements`(db-design.md v4.16 3.3.1節)に置き、ユーザーの有効な機能 = 有効な`entitlements`の行 + そのユーザーの行が無い`default_entitlements`の機能、とした。同じfeature_codeの`entitlements`の行があれば、有効・無効・期限切れのどれでもそちらが優先する(27章・28章)。`GET /entitlements`の`features`は既定の機能も含み、アルファベット順
- **v1.31**(2026-10-22): 「次の発表」の表示の修正(HQ指示 2026-10-22。BLS・FOMC の未来の予定を登録する前に必要)。未来の予定が何件も入ると、新しい順の先頭がいちばん先の予定(翌年の12月など)になり、指標の詳細・お気に入り・イベントの詳細の「次の発表」や、`latest_event`・イベントの検索の先頭に出ていたため。
  - 13.3: Query に`order`(`asc` / `desc`)を追加。省略時は`status=SCHEDULED`なら`asc`(近い予定が先)、それ以外は`desc`(新しい発表が先、これまでどおり)。アプリは「次の発表」を`status=SCHEDULED&from=<現在>&order=asc&limit=1`(イベントの詳細は`limit=2`で、表示中のイベントを除く)で求め、受け取った行も端末側で現在以降に絞る(予定が無いときに、過去の発表や取り込み待ちの行を「次の発表」にしない)
  - 13.2: `latest_event`は`release_datetime`が現在以前で最も新しいEvent(状態は問わない)。未来の予定は含めない
  - 23: Event 検索の並びを、各指標の次の予定(1指標1件、近い順)→ 現在より前の Event(新しい順)に変更。2件目以降の未来の予定は返さない
  - 発表の履歴(`status=RELEASED`など)の並び順、13.1 の`next_release_datetime`(もともと現在以降の最も早い予定)は変えない
- **v1.32**(2026-10-22): 暫定の予定(HQ承認 2026-10-22 Task 3「FOMCの公式日程」)。`GET /calendar`の各行(14.6節)と`GET /events/{event_id}`の`event`(14.1節)に`is_provisional`(boolean)を追加。`economic_events.is_provisional`(db-design.md v4.17 3.5節、Migration `20261022000002_economic_events_provisional.sql`)の値で、予定の日時がまだ公式に確定していない(暫定)なら`true`。`SPEECH`の行は常に`false`。今のところ`true`になるのはFOMCの日程表(data-sources.md 15章)の暫定の会合だけ。APIは応答を作る時点で「DBの値が`true`**かつ**日時が今より先」のときだけ`true`を返す(過ぎた会合は、DBの値を直す前でも`false`。`src/domain/provisional.ts`の`effectiveIsProvisional`を`GET /calendar`・`GET /events/{id}`の両方で使う。`GET /home`は`is_provisional`を返さない)。iOSは`true`の行に「予定（暫定）」と表示し、項目が無い古いBackendでは`false`として扱う。項目の追加だけで、既存の項目・並び順・絞り込みは変えない。**既知の制約**(14.6節): FOMCの行は発表後も`SCHEDULED`・`DATA_PENDING`のままで、値・値動き・過去の結果は自動では入らない。**この項目を読むコードを、Migration より先にデプロイしてはいけない**(dev-environment.md 12章)
- **v1.33**(2026-10-22): 無料プランの「過去の発表」制限(HQ判断 2026-10-21/22、28.2節)。FREEは指標ごとに発表済み(`RELEASED`)の直近3回(`release_datetime`の新しい順、同時刻は`id`の昇順)だけ値を見られ、それより古い発表は「ロック」(値を`null`にして`locked: true`・`required_plan: "PRO"`)。PROは変更なし。`GET /indicators/{id}/events`(13.3節)・`GET /home`(12章)の各イベントと`GET /events/{id}`(14.1節)の`event`に`locked`・`required_plan`を追加し、一覧には`past_release_limit`を追加。ロックされた発表の`GET /events/{id}/revisions`・`/history`・`/reaction`・`/reaction/chart`は`403 PLAN_LIMIT_EXCEEDED`(`required_plan: "PRO"`)。`GET /entitlements`の`limits`に`past_releases_max`を追加(27章・28.1節)。過去イベント比較(21章)の件数(FREE 5・PRO 20)は変えず、使う発表の数え方を「RELEASE snapshotのある`RELEASED`、`release_datetime`の新しい順・同時刻は`id`の昇順」に揃えた。アプリ利用者がSupabaseに直接つないで値を読めないよう、市場の値を持つ5テーブルの`anon`・`authenticated`の権限をすべて取り消した(db-design.md v4.18 6章)。古いアプリ(ビルド17/18)が詳細画面を開けるよう、ロックされた発表の`event.revision_status`は固定値`NONE`、各reactionの`analysis_status`は固定値`NOT_ANALYZABLE`で返す(`null`にしない、14.1節)。過去イベント比較(21章)は件数(FREE 5・PRO 20)を変えず、FREEでロックされる発表の行は値・pipsを`null`にして`locked: true`で返し、統計・件数はロックされていない発表だけで計算する(`past_release_limit`を追加)。`fx_prices`と取り込みの運用データの表(`ingestion_logs`・`ingestion_staged_values`・`official_observations`)も`anon`・`authenticated`から直接読めないようにした(db-design.md v4.18 6章)。要人発言は対象外のままで、近くの発表の影響を値動きから推測できる可能性があることを既知の制約とした(14.9節の後・21章・28.2節)。FREEで見られる一番古い発表(ひとつ前の発表がロックされているもの)は、その結果にあたる`previous`と、前回の改定・解説も隠し、`previous_locked: true`を付ける(28.2節。一覧・ホーム・詳細・履歴・改定・比較)
- **v1.34**(2026-10-23): 要人発言の鮮度(HQ承認 2026-10-23)。`GET /home`に任意の`speeches_status`(`window_days` / `last_success_at` / `stale`)を追加(12章)。ホームの「直近の要人発言」が0件のとき、「直近7日間に発言が無い」のか「取得できていない」のかをアプリが言い分けるため。**`speeches`の中身・形は変えない。** 判定は品質レポート第9章(dev-environment.md 14章)の「取得の失敗」と同じ関数を使う
- **v1.35**(2026-10-25): 過去イベント比較・イベント詳細に前月比・前年比を併記(HQ指示 2026-10-25「過去イベント比較の表も前月と前年必要だと思う」)。`GET /indicators/{indicator_id}/comparison`の`events[]`、`GET /events/{event_id}`・`GET /events/{event_id}/history`の`snapshot`に`secondary_value_kind`(`"MOM_PCT"`等、副指標が無い指標は`null`)・`secondary_forecast`・`secondary_actual`・`secondary_previous`を追加(21章・14章・20章)。米国CPIは本来の値(`actual`等)がYoY%(前年比)なので、これに加えてMoM%(前月比)を`secondary_*`として追加した — 新しい外部データ源は増やさず、既に取得しているBLS公式系列(CUUR0000SA0)を別の変換で計算しただけ(data-sources.md参照)。副指標が設定されていない指標(米国CPI以外、2026-10-25時点で全て)は常に`null`
- **v1.36**(2026-10-26): 前月比などの副指標(v1.35、`secondary_*`)にも、無料プランの「過去の発表」制限(v1.33、28.2節)をかける(HQ指示 2026-10-26「前月比機能とFREE制限をセットで統合する」)。ロックした発表では`secondary_forecast`・`secondary_actual`・`secondary_previous`を`null`にし、前回を隠す発表(`previous_locked: true`)では`secondary_previous`も`null`にする(ひとつ前の、ロックされた発表の副指標の実績にあたるため)。`secondary_value_kind`(値の種類)は残す。対象は`GET /events/{event_id}`の`snapshot`・`GET /events/{event_id}/history`の`snapshot`・`GET /indicators/{indicator_id}/comparison`の`events[]`の3か所(一覧`/indicators/{id}/events`とホームは`secondary_*`を返さないので変わらない)。比較の統計は前から pips だけを使うので変わらない。PRO は変わらない。あわせて、ロックした発表の`GET /events/{id}`の`event`にも`is_provisional: false`(v1.32)を入れ、ロックしていない発表と応答の形を揃えた
- **v1.37**(2026-10-26): 過去イベント比較・要人ごとの過去比較の FREE の件数(`history_events_max`)を 5 → **3** にした(大野さん決定 2026-10-26。過去の発表の制限「直近3回」(28.2節)と揃える)。PRO は 20 のまま。**Endpoint・Response の形は変えない**。`GET /entitlements`の`limits.history_events_max`も FREE は 3 を返す。FREE の比較の行は直近3回だけになるので、ロックされた行は原則出なくなる(値の無い RELEASED の発表がある指標では、ロックの数え方の違いで1行出ることがある。28.2節)
- **v1.38**(2026-10-27、HQ判断「ECBの告知」): 要人発言の項目(`GET /speeches`・`GET /speeches/{id}`・`GET /home` の `speeches`・`GET /calendar` の SPEECH)に **`attribution`** を追加(項目の追加だけ。既存の項目は変えない)。形は `{ source, source_url, notice }` または `null`。ECB の要人は `notice` に ECB の規約が求める「ECB のウェブサイトで無料で入手できます」の文、FRB の要人は出典だけ(`notice: null`)、それ以外は `null`。経済指標の項目(カレンダーの INDICATOR)は今は常に `null`。iOS の表示は未実装(A の担当)。domain/attribution.ts
- **v1.39**(2026-10-28、HQ判断「ECB告知API」): **`attribution`** を、要人ごとの過去比較と通知の API にも追加(項目の追加だけ。既存の項目は変えない。形は v1.38 と同じ `{ source, source_url, notice }` または `null`)。`GET /speakers/{id}/comparison` は応答の最上位に1つ(要人の機関から)。`GET /notifications/upcoming` の各項目: SPEECH は要人の機関から、INDICATOR は `null`。`GET /notifications`(通知一覧)の各項目: SPEECH は発言の要人の機関から、要人発言の CALENDAR_UPDATE は変更の記録(`event_schedule_changes`)から発言を引いてその要人の機関から、それ以外(INDICATOR・経済指標の変更・RATE_ALERT・SYSTEM)と、発言・変更の記録が見つからない行は `null`。通知一覧の行には機関を保存していないので、読むたびに引く(migration なし)。引くのは主キーでの2種類の問い合わせ(変更の記録・発言の機関)だけで、行ごとには引かない(N+1 なし)。id は100件ごとに分けて読む。iOS の表示は未実装(A の担当)。
- **v1.40**(2026-10-28、HQ判断「ECB週間予定・告知APIの追加対応」B): ① `GET /speeches` の既定の一覧は **SCHEDULED・DELIVERED だけ**を返す(`meta.total` も同じ条件)。`include_cancelled=true` で中止(CANCELLED)の行も返す(中止の履歴)。`true`/`false` 以外は 422。DB の行は消さない。② `GET /speeches/{id}` は変えない(中止の行も返す)。③ 通知一覧(`GET /notifications`)の各項目に **`speech_id`** を追加: SPEECH は target_id と同じ、要人発言の CALENDAR_UPDATE(日時の変更・中止)は変更の記録から引いた発言の id、それ以外は `null`(中止の発言はカレンダーから消えるため、中止の通知から詳細を開くのに使う。iOS は未対応)。④ 受信箱の本文: **ECB の要人発言**(発言前の通知・日時の変更・中止)だけ、末尾に「（出典：ECB）」を付ける。FRB・経済指標の本文は変えない。告知の全文は通知先の詳細(`attribution.notice`)で出す(本文に全文が必要かは未確認)。この変更の前に作られた受信箱の行の本文は変えない
- **v1.41**(2026-10-28、HQ判断「ECB週間予定・告知APIの追加対応」。`claude/fx-ecb-weekly` で追加。settings への統合のときは `claude/fx-ecb-attribution-apis` の v1.38〜v1.40 の後に並べる): 要人発言の項目(`GET /speeches`・`GET /speeches/{id}`)に **`statement_time_precision`**(`EXACT` / `PUBLICATION_TIME`)を追加(項目の追加だけ)。`EXACT` = 発言の予定の時刻(今までの行はすべて)、`PUBLICATION_TIME` = 公開の時刻しか分からない(ECB の週間予定のポッドキャスト。題名の種別のラベルは「ポッドキャスト」)。`PUBLICATION_TIME` の発言は、一覧・詳細・カレンダーには出すが、相場反応は計算しない(`reactions` は空、`/reaction` は `NOT_ANALYZABLE`)、要人ごとの過去比較に入れない、発言前の通知(`/notifications/upcoming`・通知一覧の発言の通知)にしない。DB は `speech_events.time_precision`(migration 20261028000001、既定 `EXACT`)
- **v1.42**(2026-10-28、HQ指示「経済指標・要人発言の表示不足を解消する」、設計は 2026-10-27 の予定だけのデータの案。`claude/fx-calendar-result-type` で追加。settings への統合のときは v1.38〜v1.41 の後に並べる): `GET /calendar` の各項目に **`result_type`**(INDICATOR: `VALUE` / `NONE`、SPEECH: `null`)と **`data_status`**(INDICATOR: 詳細の API と同じ `READY` / `DATA_PENDING` / `DATA_UNAVAILABLE`、SPEECH: `null`)、`GET /home` の `events` と `GET /notifications/upcoming` の各項目に `result_type` を追加(項目の追加だけ)。`NONE` = 結果の値が出ない予定(今は FOMC議事要旨だけ。コードの設定 `domain/resultType.ts`、DB は変えない)。表示の目安: VALUE で発表時刻の後・DATA_PENDING =「結果待ち」(値を推測で埋めない)、NONE で発表時刻の後 =「公表済み」(結果の欄を出さない)。FOMC の会合は VALUE(金利の値の取り込みまでは発表後も「結果待ち」)。受信箱の本文: NONE の予定は「公表の N 分前です(… 公表・重要度 …)」(「発表」と書かない)。iOS の表示は未実装(A の担当)
- **v1.43**(2026-10-30、HQ承認・HQ判断「ユーロ圏経済指標 第1弾」。`claude/fx-eurostat-indicators` で追加): ユーロ圏の経済指標 **`EU_HICP`**(HICP 前年比の速報値)・**`EU_UNEMPLOYMENT_RATE`**(失業率、季節調整済み)を追加(migration 20261030000001、国 `EU`・通貨 `EUR`、関連ペア EURUSD 1・EURJPY 2)。取得元は Eurostat(キー不要)。発表時刻は 11:00(ルクセンブルク時間)を **`APPROXIMATE`** で持つ(公表時刻を明記した公式の文が無いため。1分足の相場反応は出さない)。予想(`forecast`)は常に `null`(Eurostat は予想を出さない)。経済指標の **`attribution`** を、Eurostat の指標だけに付ける(それ以外の指標は今までどおり `null`): `GET /calendar` の INDICATOR、`GET /events/{id}` の `event.attribution`(過去の発表の制限でロックされても出典は返す)、`GET /indicators/{id}` の最上位の `attribution`。形は v1.38 と同じ `{ source: "Eurostat（欧州連合統計局）", source_url: "https://ec.europa.eu/eurostat", notice: "Eurostat の公表データをもとに作成しています。Eurostat は本アプリでの利用について責任を負いません。" }`(文言は実装候補で、規約の要件を満たすかは未確定)。通知(`GET /notifications/upcoming`・`GET /notifications`)・`GET /home`・過去比較・検索の指標の項目は変えない(通知仕様の変更は別の承認)。iOS の表示は未実装(A の担当)
- **v1.44**(2026-10-30、HQ判断「P1-1 段階1」。`claude/fx-reaction-state` で追加): 相場反応の各時間枠に、任意の項目 **`reaction_state`**(`CALCULATED` / `NOT_DUE` / `NOT_CALCULATED` / `null`)と **`retry_scheduled`**(boolean または `null`)を追加(項目の追加だけ。**`analysis_status` の値と意味は変えない** — 行が無ければ今までどおり `DATA_PENDING`)。対象: `GET /events/{id}` の `related_fx_pairs[].reaction`・`major_fx_reactions[].reactions[]`、`GET /events/{id}/reaction` の各時間枠(`timeframe=all`)と1つの時間枠。`CALCULATED` = `event_price_reactions` に行がある(結果は `analysis_status`)、`NOT_DUE` = まだ計算できない(発表前、`SCHEDULED`、または発表から N 分が経っていない)、`NOT_CALCULATED` = 計算できる時刻を過ぎたが行が無い(ジョブがまだ計算していない。**行が無いことだけで「取得できない」とはしない**)、`null` = 対象外(精度で分析しない時間枠 = `NOT_ANALYZABLE`、または中止の発表)。`retry_scheduled` は `NOT_CALCULATED` のときだけ true / false で、相場反応のジョブが自動で見る範囲(発表から `repairHorizonDays` = 7日、ジョブと同じ `release_datetime >= now − 7日`)の中か。ジョブが実際に動く予定は意味しない(「取得中」の根拠にしない)。ロックされた発表(過去の発表の制限)の応答には付けない。過去比較(`/historical`)は保存済みの行だけを返すので付けない。domain/reactionState.ts。iOS の表示: `NOT_DUE`「発表後に表示」、`NOT_CALCULATED`「未計算」、`CALCULATED` は今までの状態の表示
- **v1.45**(2026-11-02、HQ指示「APPROXIMATE時刻の相場反応表示対応」。`claude/fx-reaction-precision` で追加。v1.44(P1-1 の `reaction_state`)の後に settings へ統合した): `GET /events/{id}/reaction`(`timeframe=all` の最上位と、1つの時間枠の応答)と `GET /events/{id}/reaction/chart` に **`release_datetime_precision`**(`EXACT` / `APPROXIMATE` / `DATE_ONLY` / `UNKNOWN`)を追加(項目の追加だけ。値はイベントの保存済みの精度そのまま。計算・保存・`analysis_status` は変えない)。`APPROXIMATE` のとき、反応は概算の発表時刻を起点に計算した値で、チャートの `release_datetime` も概算(iOS は値動きの詳細に注記「発表の時刻は概算(約HH:mm)です。値動きは概算の時刻を起点に計算しています。」を出し、チャートの発表の印に「約」を付ける)。`GET /events/{id}` は以前から `release_datetime_precision` を返すので変えない
- **v1.46**(2026-11-02、HQ指示「統合と表示桁数の実装」。`claude/fx-value-decimals` で追加): 経済指標の値を返す応答に、任意の項目 **`value_decimals`**(整数または `null`)を追加(項目の追加だけ。値は変えない — **保存値・応答の `actual`・`forecast`・`previous`・`secondary_*`・`old_value`・`new_value` は丸めない**)。BLS から取る%の指標(US_CPI・US_CORE_CPI・US_UNEMPLOYMENT_RATE・US_AVG_HOURLY_EARNINGS・US_PPI・US_CORE_PPI)は **1**(BLS の公表の桁)。それ以外は `null`(Eurostat などほかの取得元には当てはめない。NFP・JOLTS(千人)も `null` — iOS の「18.0万人」の表示が公表の桁と同じ)。決め方は `domain/valueDecimals.ts`。付ける場所: `GET /home` の `events[]`、`GET /events/{id}` の `event`(ロックした発表でも出す。値ではない)、`GET /events/{id}/history` の `event`、`GET /events/{id}/revisions` の `data[]`、`GET /indicators/{id}/events` の `data[]`、`GET /indicators/{id}/comparison` の `indicator`(`timeframe=all` も)。iOS は `value_decimals` があれば、その桁に**0から遠い側へ**丸めて末尾の0も出す(3.0245 →「3.0%」)。丸めて0なら符号を付けない(-0.0 →「0.0」)。前回比・予想との差は、表示の桁に丸めた値どうしで計算する(結果3.74・前回3.36 →「+0.3」)。項目が無い・`null` なら今までの表示のまま(古いBackendでも読める)
- **v1.47**(2026-11-05、HQ承認「FOMC政策金利の実データ取り込み」案A。`claude/fx-fomc-policy-rate` で追加): `GET /events/{id}` の `event` に、任意の項目 **`policy_rate`**(オブジェクトまたは `null`)を追加(項目の追加だけ)。FOMC の会合(指標 `US_FOMC`)で、政策決定が記録されたときだけ値が入る: `target_range_lower`・`target_range_upper`(フェデラルファンド金利の**誘導目標レンジの下限・上限**、%。1つの金利に変換しない)、`announced_at`(政策の発表日時、ISO 8601)、`effective_date`(新しいレンジが有効になった日、`YYYY-MM-DD`、ニューヨークの日付)、`source`(取得元の名前)、`source_url`(取得した API の URL)、`fetched_at`(取得日時)。値は NY連銀 Markets Data API の EFFR の記録の `targetRateFrom`・`targetRateTo`・`effectiveDate`(EFFR の実績 `percentRate` は入れない)。保存先は専用の表 `fomc_policy_decisions`(migration 20261105000001。`event_snapshots` には入れない)。記録が無い会合・ほかの指標は `null`。ロックした発表では `null`(FOMC の会合は RELEASED にならないので、実際にはロックされない)。`policy_rate` があるときは、`event.attribution` に NY連銀の出典と告知(規約が求める告知・免責文。`domain/attribution.ts` の `NY_FED_ATTRIBUTION`)が入る。`event.status`・`data_status` は変えない(会合の行は今までどおり `SCHEDULED`・`PENDING`)。iOS は `policy_rate` があれば、結果のカードに「フェデラルファンド金利の誘導目標レンジ」と適用日を出す(EFFR の実績の値は出さない)。古いBackend(項目が無い)では今までどおり。**取り込み(`npm run ingest:fomc-policy-rate`、手動のみ)の制約**: (1) 発表から **180日** を超えて記録の無い会合は処理しない(ログの `unmatched` に `OUTSIDE_LOOKBACK` として残すだけ)。(2) DB に会合の予定の行(US_FOMC、provider `fomc_schedule`)が無い会合は対象にならない(予定の取り込みは過ぎた会合を作らない)。(3) 一度記録した値は、NY連銀が後から改定しても自動では変えない(行は不変。`revisionIndicator` は見ない)。(4) 会合への結びつけは「発表日(ニューヨーク)より後の最初の `effectiveDate` の記録」。それが発表から **7日以内** で、次の会合の発表日より前のときだけ使う。発表日とその記録の間に値の読めない記録があれば使わない(`FIRST_RECORD_UNREADABLE`)。翌営業日の記録が API に無い(読めない記録でもない)ときは、7日以内のその次の記録を使う。取得元は `GET /api/rates/unsecured/effr/search.json?startDate=…&endDate=…`(記録の無い一番古い会合の翌日〜今日を1回で取る)
- **v1.49**(2026-11-09、HQ指示「P0：既存計算の修正」。`claude/strategy-analysis-p0-fixes` で追加): `GET /api/v1/events/{event_id}/strategy-analysis` の修正。既存の項目の名前・型は変えない(追加だけ)。(1) `sell_the_fact` は発表時刻が `EXACT` の発表だけで判定する(`APPROXIMATE`・`DATE_ONLY`・`UNKNOWN` は `null`。1分の値動きが作られないのに15分だけで判定されて件数に入っていたため)。意味は「好結果なのに15分後に通貨安」(初動は問わない)。(2) `releases[].sell_the_fact_after_initial_rise` と `summary.sell_the_fact_after_initial_rise`(`{ occurred, samples }` または `null`)を追加: 「好結果で初動(1分後)は通貨高、その後15分後には通貨安」。条件は `sell_the_fact` と同じに加えて1分後の値が要る。初動が通貨高でなかった(横ばいを含む)発表は `false`。分母は結果が良かった発表。(3) 通貨ペア: 使えるのは有効(`fx_pairs.is_active`)で指標の通貨を含むペアだけ(値動きはそのペアにしか計算されない)。`fx_pair_id` がそれ以外(存在しない・無効・指標の通貨を含まない)なら 404 `FX_PAIR_NOT_FOUND`(以前は通貨を含まないペアでも 200 で全部 `null`)。省略時は指標の関連の通貨ペアのうち使えるものを、`priority` → 主要ペアの順(`MAJOR_FX_PAIR_ORDER`)→ `symbol` で並べた先頭(以前は同じ `priority` の並びが決まっていなかった)。使えるペアが無ければ `fx_pair: null, analysis: null`。(4) `fx_pair_id` の形式チェックをほかのルートと同じ `z.guid()` にした(以前の `z.string().uuid()` は RFC の版まで確かめるため、seed の通貨ペアの id が 422 になっていた)。DB の変更は無し
- **v1.48**(2026-11-06、HQ指示「Pro イベント別トレード戦略分析」。`claude/pro-event-strategy-analysis` で追加): **`GET /api/v1/events/{event_id}/strategy-analysis`**(任意の `fx_pair_id`。省略時は指標の関連の通貨ペアの優先度1)を追加。機能 `VIEW_BASIC_EVENT` が必要。分析は Pro の機能(`VIEW_ADVANCED_STATS`)で、持っていなければ 403 にせず `{ available: false, required_entitlement: "VIEW_ADVANCED_STATS", fx_pair: null, analysis: null }`(高度な統計と同じ段階的な開示)。持っていれば `{ available: true, fx_pair: { fx_pair_id, symbol }, analysis }`。`analysis` は同じ指標の、この発表より前の RELEASED の直近5回(新しい順)の保存済みの値動き(`event_price_reactions` の 1m・15m・60m、`data_status = AVAILABLE` だけ)と RELEASE スナップショットから数える(`domain/eventStrategyAnalysis.ts`): `status`(`READY` = 1分後の値動きを比べられた発表が3回以上、足りなければ `DATA_PREPARING`)、`releases[]`(`event_id`・`release_datetime`・`forecast`・`actual`・`surprise`・`surprise_direction`・`direction_1m`(`UP`/`DOWN`/`FLAT`)・`pips_1m`・`pips_15m`・`pattern_15m`(`CONTINUATION`/`REVERSAL`)・`high_break_15m`/`low_break_15m`/`high_break_60m`/`low_break_60m`(2分目以降に最初の1分の高値・安値を抜けたか。どちらが先かは出さない)・`sell_the_fact`(結果がその通貨にとって良かった(`surprise_direction = POSITIVE`)のに、15分後にその通貨が売られた方向に動いた))、`summary`(項目ごとに、判定できた発表が3回以上あるときだけ件数。足りなければ `null`)。判定できない項目は `null`(値を作らない)。関連の通貨ペアが無い指標は `analysis: null`。売買の推奨・利益・勝率は返さない。DB の変更は無し
- **v1.51**(2026-12-24、HQ「画面で嘘をつかない」の続き): `GET /search`・`GET /indicators`・`GET /indicators/{id}`・`GET /indicators/{id}/events`・`GET /events/{id}`(ロックされた発表も)・`GET /speeches` の応答の先頭階層に`data_as_of`(追加フィールド)を追加。形・意味・キャッシュは v1.50 と同じ(予定の取り込みジョブの最後の SUCCESS のうち最も古い時刻。読めないときは`as_of: null`・`is_stale: true`で、応答は落とさない)。既存のキーは変えない。古いクライアントは無視してよく、iOS はキーが無くてもデコードできる
- **v1.50**(2026-12-23、HQ「画面で嘘をつかない」): `GET /calendar`(14.6節)と`GET /home`(12章)の応答の先頭階層に`data_as_of`(追加フィールド)を追加。`GET /market-analysis/pairs/{symbol}`の`meta.data_as_of`と同じ形(`as_of`・`is_stale`・`stale_after_hours`・`jobs`)で、予定を作る取り込みジョブ(`ingest:*-schedule(s)`、`src/domain/eventDataAsOf.ts`)の最後の SUCCESS のうち最も古い時刻。1 つでも SUCCESS が無い・ログが読めないときは`as_of: null`・`is_stale: true`(嘘をつかない)。読み取りの失敗では応答を落とさない。60 秒キャッシュ。古いクライアントは無視してよい

---

## 1. 文書情報

- プロダクト名：FX Event Analyzer
- 対象プラットフォーム：iOS / iPadOS
- Backend：Supabase / PostgreSQL
- API形式：REST API
- API Version：v1
- Base URL：`/api/v1`
- JSON形式：JSON
- 認証：Supabase Auth JWT
- DB時刻：UTC
- API時刻：ISO 8601 UTC
- JSON Field：snake_case

本API設計は、以下の設計を前提とする。

```
Requirements
↓
Overview Design
↓
Screen Detailed Design
↓
DB Detailed Design
↓
API Detailed Design
↓
Implementation
```

---

# 2. API基本方針

## 2.1 API方式

REST APIを採用する。

Base Path：`/api/v1`

例：`GET /api/v1/events/{event_id}`

## 2.2 認証

原則としてクライアント向けAPIは認証必須。

認証方式：Supabase Auth JWT

Request Header：`Authorization: Bearer <access_token>`

認証失敗：HTTP 401

## 2.3 Authorization

認証だけでなくBackend側で権限チェックを行う。

ユーザー固有データ：Profile / Subscription / Entitlement

共有市場データ：EconomicIndicator / EconomicEvent / EventRevision / EventSnapshot / EventExplanation / IndicatorFxPair / FxPair / FxPrice / EventPriceReaction

ユーザー固有データについてはSupabase RLSも利用する。

### 2.3.1 Backend↔Postgres接続方式(v1.2で確定、B-7)

**正式採用**: Backendは**service_role接続 + Backend Authorization**を使用する。RLSを無効化したことを理由にAuthorizationを省略してよい設計にはしない。**Backend Authorizationを必須とする。**

**処理順序(確定)**:

1. ClientからSupabase JWTを受信
2. BackendでJWTを検証
3. `user_id`を確定
4. Endpoint権限を確認(27.1節のEndpoint×feature_code対応表)
5. Entitlementを確認
6. BackendからPostgreSQLへアクセス(service_role接続)
7. DTOとしてResponseを返す

service_role credentialはClientへ絶対に公開しない。db-design.md 6章のRLS方針(ユーザー固有データ: 本人のみSELECT可・共有データ: 認証済み全員SELECT可、書き込みはservice_roleのみ)は、万一Backendを経由しない直接アクセスが将来発生した場合の防御としてテーブル側に維持する(RLSポリシー自体は有効なまま残すが、Backend経由の通常フローではservice_role接続によりRLSはバイパスされ、Authorization4〜5がアクセス制御の主たる境界となる)。

---

# 3. HTTP Status

| Status | 用途 |
|---|---|
| 200 | 正常取得・更新 |
| 201 | 作成成功 |
| 204 | Bodyなしの成功 |
| 400 | 不正なRequest |
| 401 | 未認証 |
| 403 | 権限不足 |
| 404 | Resource不存在 |
| 409 | Conflict |
| 422 | Validation Error |
| 429 | Rate Limit |
| 500 | Internal Server Error |
| 503 | 外部データ等のService Unavailable |

---

# 4. Error Response

すべてのAPIで基本的に以下の形式を使用する。

```json
{
  "error": {
    "code": "EVENT_NOT_FOUND",
    "message": "Event not found."
  }
}
```

## Error Code

- UNAUTHORIZED
- FORBIDDEN
- NOT_FOUND
- VALIDATION_ERROR
- CONFLICT
- RATE_LIMITED
- INTERNAL_ERROR
- SERVICE_UNAVAILABLE
- EVENT_NOT_FOUND
- INDICATOR_NOT_FOUND
- FX_PAIR_NOT_FOUND
- SPEECH_NOT_FOUND(v1.6で追加)
- SPEAKER_NOT_FOUND(v1.28で追加。404)
- SUBSCRIPTION_REQUIRED
- FEATURE_NOT_ENTITLED
- PLAN_LIMIT_EXCEEDED(v1.15で追加。403)
- DATA_RIGHTS_UNCONFIRMED(v1.55で追加。403。データ源の権利の台帳が未確認。不足は`error.missing`。テクニカル分析API(v1.55)と値動き分析API(14.12節)が返す)

**`PLAN_LIMIT_EXCEEDED`(v1.15)**: 今のプランの利用上限(28.1節)を超えるが、上のプランなら使える場合に返す。`error`に`required_plan`(使えるプラン。MVPでは常に`"PRO"`)を追加する。どのプランでも使えない値は`422 VALIDATION_ERROR`にする。

```json
{
  "error": {
    "code": "PLAN_LIMIT_EXCEEDED",
    "message": "from: the FREE plan can go back to 2026-09-01T00:00:00Z (UTC).",
    "required_plan": "PRO"
  }
}
```

**(v1.1で変更、A-7)**: `DATA_PENDING`/`DATA_UNAVAILABLE`/`ANALYSIS_NOT_AVAILABLE`をError Codeから削除した。これらは「Resourceは存在するがデータがまだ準備できていない状態」であり、HTTPエラーとしては扱わない。**HTTP 200 + Response Body内のstatus field(`data_status`/`analysis_status`等)で表現する。** 詳細は7章参照。

HTTPエラーとして扱うのは以下のケースに限定する:

- Resource不存在(`EVENT_NOT_FOUND`等)
- Authentication failure(`UNAUTHORIZED`)
- Authorization failure(`FORBIDDEN`, `SUBSCRIPTION_REQUIRED`, `FEATURE_NOT_ENTITLED`, `PLAN_LIMIT_EXCEEDED`)
- Validation error(`VALIDATION_ERROR`)
- Conflict(`CONFLICT`)
- Rate Limit(`RATE_LIMITED`)
- Server Error / Service Unavailable(`INTERNAL_ERROR`, `SERVICE_UNAVAILABLE`)

---

# 5. Pagination

一覧APIではPaginationを利用する。

Query：page / limit

Default：`limit = 20`

Maximum：`limit = 100`

Response：

```json
{
  "data": [],
  "meta": {
    "page": 1,
    "limit": 20,
    "total": 100,
    "has_next": true
  }
}
```

---

# 6. Date / Time

DBはUTCで保存する。APIもUTCで返却する。

形式：ISO 8601(例: `2026-09-12T13:30:00Z`)

一覧APIのfrom / toについては以下とする。

- from：inclusive
- to：exclusive

**(v1.1で変更、A-4)**: 「API上で日付のみが指定された場合は、対象ユーザーのtimezoneを基準に解釈し、内部ではUTCに変換する」という原則は維持するが、**timezoneの取得元をProfileへの永続化ではなく、Requestで明示的に受け取る方式に変更する。** `Profile`にtimezoneカラムは追加しない(要件定義書・概要設計書の「DB内部はUTC、表示時にクライアント側でローカル変換」という原則をそのまま維持するため)。

**原則(確定)**: サーバー側で日付のみのパラメータ(例: Homeの`date`)を解釈する必要があるEndpointは、**timezoneをRequest Query/Headerで明示的な必須パラメータとして受け取る。** Profileや他のユーザー設定から暗黙的にtimezoneを取得することはしない。

例: `GET /api/v1/home?date=2026-09-12&timezone=Asia/Tokyo`(12章参照)

---

# 7. Data Quality

市場データ・経済指標データには以下のAPI状態を使用する。

- READY
- DATA_PENDING
- DATA_UNAVAILABLE
- NOT_ANALYZABLE

## 7.1 DB↔APIマッピング(v1.1で追加、A-3)

DBの内部状態(db-design.md参照)とAPIが返す状態は、役割を分離した上で以下のように対応させる。

| DB状態(`EconomicEvent.data_status`) | API状態 |
|---|---|
| `AVAILABLE` | `READY` |
| `PENDING` | `DATA_PENDING` |
| `PARTIAL` | `DATA_PENDING` |
| `UNAVAILABLE` | `DATA_UNAVAILABLE` |

| DB状態(`EventPriceReaction.data_status`) | API状態 |
|---|---|
| `AVAILABLE` | `READY` |
| `PENDING` | `DATA_PENDING` |
| `UNAVAILABLE` | `DATA_UNAVAILABLE` |

`NOT_ANALYZABLE`はDBの`data_status`列を直接反映したものではなく、**Backend側の分析可否判定ロジック**(例: 統計計算対象外、`release_datetime_precision`が低精度で該当timeframeの分析が不可能、等)によって生成されるAPI固有の状態である。DBの`data_status`が`AVAILABLE`であっても、分析条件を満たさない場合は`NOT_ANALYZABLE`を返しうる。

## 7.2 重要ルール

「データが存在しない」と「0」は完全に別物として扱う。例えばForecastが存在しない場合：

```
forecast = null
```

以下のように0として扱ってはいけない。

```
forecast = 0  # NG
```

DATA_PENDING / DATA_UNAVAILABLE / NOT_ANALYZABLEはいずれも**HTTP 200のResponse Body内のstatus fieldとして**表現し、HTTPエラーとしては返さない(4章・7章参照)。

## 7.3 確かめる前の値は返さない(v1.29で追加)

Read API が返す経済指標の値は、`event_snapshots`(RELEASE)と `event_revisions` にあるものだけ。Ingestion Worker は検証ルールと公式統計との照合(data-sources.md 4章・6章)を通った値だけをそこに書き、通らなかった値・公式値を待つ値は `ingestion_staged_values` に置く。Read API はこのテーブルを読まないので、その間のイベントは `data_status` = `DATA_PENDING`、`snapshot` = `null`、`analysis.surprise` = `null` になる(発表済みでも `status` は `RELEASED`)。

1分足は `fx_prices.verification_status` が `UNVERIFIED`(2つ目の取得元と終値が閾値以上違う、または不自然な値)のものを使わない。チャートからは抜け、値動きの計算でその足が必要なら `DATA_UNAVAILABLE`。前後の足で補わない。

---

# 8. Backend Calculation Source of Truth

以下の計算はBackendをSource of Truthとする。

- Surprise
- Surprise Direction
- Movement
- Pips
- Change Percent
- Max Upward
- Max Downward
- Historical Statistics

iOS側でこれらを再計算して表示することを前提としない。iOSはBackendから返された計算済み結果を表示する。

---

# 9. Surprise Calculation

基本式：`Actual - Forecast`

例：Forecast = 3.0、Actual = 3.2 → Surprise = 0.2

ForecastまたはActualが存在しない場合：`surprise = null`

Surprise = 0の場合：`surprise_direction = NEUTRAL`

Positive / Negativeの意味は`EconomicIndicator.favorable_direction`を使用して判定する。`favorable_direction`によって、POSITIVE / NEGATIVE / NEUTRALを判定する。

Forecastが存在しない場合はSurprise分析対象外とし、0として扱わない。

---

# 10. Market Reaction Calculation

## 10.1 Movement

`movement = post_release_price - pre_release_price`

## 10.2 Pips

`pips = movement / pip_size`

## 10.3 Change Percent

`change_percent = movement / pre_release_price × 100`

## 10.4 Max Upward

Release前価格を基準とした期間内最大上昇幅。`max_upward = max(price - pre_release_price)`

## 10.5 Max Downward

Release前価格を基準とした期間内最大下降幅。`max_downward = min(price - pre_release_price)`

これらはBackendで計算し、DBに保存する。iOS側では再計算しない。

---

# 11. Timeframe

MVPで対応するTimeframe：1m / 5m / 15m / 30m / 60m

BEFOREというTimeframeは作らない。Release前価格は`pre_release_price`として別管理する。`EventPriceReaction`のtimeframeには、1m / 5m / 15m / 30m / 60mのみを許可する。

## 11.1 available_timeframesの算出条件(v1.2で確定、B-6)

Event Detail API(14章)が返す`available_timeframes`は、`EconomicEvent.release_datetime_precision`を考慮して算出する。**発表時刻の精度が低いイベントを、1m等の高精度な市場反応分析対象として扱わない**という概要設計書8.2節の原則を、以下のルールとして正式確定する(HQ確定、2026-09-16)。

| `release_datetime_precision` | 除外するtimeframe | 提供するtimeframe |
|---|---|---|
| `EXACT` | なし | 1m / 5m / 15m / 30m / 60m すべて |
| `APPROXIMATE` | `1m`のみ除外 | 5m / 15m / 30m / 60m |
| `DATE_ONLY` | `1m`/`5m`を除外 | 15m / 30m / 60m |
| `UNKNOWN` | `1m`/`5m`を除外 | 15m / 30m / 60m |

**これはデータ精度を踏まえた保守的な初期ルールとして扱う。** 将来的に実データを検証し、必要であれば閾値・ルールを変更可能な設計とする(固定値としてハードコードせず、設定変更で調整できる実装を推奨)。

---

# 12. API一覧

## Home

### GET /api/v1/home

Home画面に必要なデータを取得する。

Query：

- `date`(必須)
- `timezone`(必須。v1.1で必須化、A-4。IANA timezone名、例: `Asia/Tokyo`)

Response：

```json
{
  "date": "2026-09-12",
  "timezone": "Asia/Tokyo",
  "events": [],
  "major_fx": [],
  "speeches": [],
  "speeches_status": { "window_days": 7, "last_success_at": "2026-10-23T03:00:04Z", "stale": false }
}
```

Eventには以下を含む。

- event_id
- indicator_id
- indicator_name
- display_name(v1.21で追加。指標の一覧画面の表示名、13.2節。未登録は`null`)
- country_code
- currency_code
- unit(v1.13で追加。指標の単位、例: `%`・`千人`。未登録は`null`)
- importance
- release_datetime
- release_datetime_precision
- status
- data_status
- forecast
- actual
- previous
- surprise
- surprise_direction
- related_fx_pairs
- locked / required_plan(v1.33で追加、28.2節)

**過去の発表の制限(v1.33、28.2節)**: FREEでは、ロックされた`RELEASED`のイベントの`forecast`・`actual`・`previous`・`surprise`・`surprise_direction`が`null`になり、`locked: true`・`required_plan: "PRO"`が付く(日時・`status`・`data_status`・指標の情報・`related_fx_pairs`はそのまま)。それ以外のイベント(PROのすべて、SCHEDULEDなど)は`locked: false`・`required_plan: null`。Responseの一番上に`past_release_limit`(13.3節と同じ形)を追加する。

major_fxにはHomeで表示する主要FX Pairの最新情報を含める。想定項目：fx_pair_id / symbol / price / change / change_percent / timestamp。実際の価格データProviderには依存しない。

**major_fxの通貨ペアと順序(v1.12で追加、SCR-026 ホーム通貨ペア編集)**: 最大3件。

- ユーザーの`settings.home.fx_pairs`(24.4節)が設定済み：その通貨ペアを**保存した順**で返す。保存後に無効になった通貨ペアは除く(1件も残らない場合は既定と同じ)
- 未設定(`null`、または設定の行がない)：既定の`USDJPY` → `EURUSD` → `EURJPY`。既定の通貨ペアが無効な場合は、残りの有効な通貨ペアを`symbol`順で足して3件まで
- 各行の形(`fx_pair_id` / `symbol` / `price` / `change` / `change_percent` / `timestamp`)は従来と同じ。価格データのない通貨ペアは`price`等が`null`
- 価格を取得するのは表示する通貨ペア(最大3件)だけ。v1.11までは有効な通貨ペアをすべて返していた

**speeches(v1.27で追加、直近の要人発言)**: 現在時刻から7日前までに発言済み(`status = DELIVERED`)の要人発言を、`statement_datetime`の新しい順に最大3件。`date`・`timezone`には関係しない。無ければ`[]`。各行の形はUIスクリーンショット用モック(`scripts/ui-screenshot-mock-server.mjs`)と同じ：

```json
{
  "speech_id": "50000000-0000-0000-0000-000000000001",
  "country_code": "US",
  "speaker_name": "パウエルFRB理事",
  "statement_datetime": "2026-10-14T18:30:00Z",
  "headline": "政策金利の据え置きを説明し、今後の判断はデータ次第との認識を示した。",
  "organization": "FRB",
  "speaker_photo_url": "https://api.example.com/api/v1/speaker-photos/powell.jpg",
  "reaction_fx_symbol": null,
  "reaction_price_before": null,
  "reaction_price_after": null,
  "reaction_pips": null
}
```

- `speaker_name`：発言者の姓 + 役職。名前に「・」があれば最後の「・」より後(「ジェローム・パウエル」+「FRB理事」→「パウエルFRB理事」)、無ければ名前全体(「植田和男日本銀行総裁」)
- `statement_datetime`：秒精度のUTC(`Z`)
- `headline`：`summary`があればそれ、無ければ`title`
- `speaker_photo_url`：14.4節の`speaker.photo_url`と同じく絶対URLか`null`(14.7節)
- `reaction_fx_symbol` / `reaction_price_before` / `reaction_price_after` / `reaction_pips`：発言前後の値動き。要人発言の値動きのデータ(`SpeechPriceReaction`)は無いため、今は常に`null`(値を作らない)。アプリは`null`のとき値動きを出さない

**speeches_status(v1.34で追加、任意項目)**: 要人発言の取得状況。`speeches`には影響しない(0件のときの文言にだけ使う)。古いサーバーは返さないため、アプリは無くても動く。

- `window_days`：`speeches`の対象期間の日数。`7`
- `last_success_at`：取得元`frb_calendar`(FRBのカレンダー)の`ingest:speeches`の最後の`SUCCESS`の完了時刻(秒精度のUTC)。実行記録が無ければ`null`
- `stale`：`frb_calendar`の取得ができていなければ`true`。最新の実行(`started_at`が最大)が`SUCCESS`以外・エラーあり・取得件数0のとき、または最後の`SUCCESS`から18時間以上経っているとき(`SUCCESS`が一度も無い・実行記録が無いときも`true`)。品質レポート第9章の「取得の失敗」と同じ判定(`judgeSpeechFetch`)
- ECB(`ecb_press_rss`)は判定に入れない。ECB の RSS は公開時刻しか無く、仕様上`speech_events`に1件も書かない(`TIME_NOT_EXACT`)ため、ホームの要人発言の有無に関係しない。FRB と ECB を混ぜて判定しない
- `ingestion_logs`は service_role でだけ読む(RLS)。アプリには上の3項目だけを返す
- 実行記録(`ingestion_logs`)を読めなかったとき(HQ承認 2026-10-23)：`/home`は500にせず200のまま、`speeches_status`を`{ "window_days": 7, "last_success_at": null, "stale": true }`で返す(取得できているか確かめられないため、「発言なし」と取り違えさせない)。`events`・`major_fx`・`speeches`は変えない。サーバーのログには失敗の種類(エラーの名前とコード)だけを警告として残し、メッセージ・接続先・鍵は出さない

アプリ(SCR-004)の「直近の要人発言」が0件のときの表示：`stale = false` →「直近7日間の要人発言はありません」と小さく「最終更新 M/d HH:mm」(`last_success_at`があるときだけ)、`stale = true` →「要人発言の情報を更新できていません（最終更新 M/d HH:mm）」(`last_success_at`が`null`なら括弧なし)、`speeches_status`が無い →「直近7日間の要人発言はありません」のみ。日時はホームの他の日時と同じ表示設定(タイムゾーン・形式)。1件以上あるときの表示は変えない。

**「今日の注目イベント」と「最近のイベント」の扱い(v1.3で確定、H-2)**: `events`は`date`でスコープされた当日分の一覧であり、「最近のイベント」は**当日中に`status = RELEASED`になったイベント**を指す(複数日にまたがる履歴ではない)。専用APIや`recent_events`フィールドは追加せず、Clientが`events`配列を`status`(`SCHEDULED`/`RELEASED`/`CANCELLED`)で「今日の注目イベント」(主にSCHEDULED)と「最近のイベント」(RELEASED)に表示分けする。

---

# 13. Indicator API

## 13.1 GET /api/v1/indicators

経済指標一覧を取得する。

Query：q / country_code / currency_code / importance / page / limit / sort

qはIndicator name / codeの部分一致検索に使用する。

sort：`name`(既定)/ `importance` / `created_at` / `next_release`(v1.20)。`next_release`は`next_release_datetime`の昇順で、`next_release_datetime`が`null`の指標は後ろに置き、同じ日時(または両方`null`)は`name`順。Paginationは並べ替えた後に掛ける。SCR-005 指標一覧は`sort=next_release&limit=100`で呼ぶ。

各行は13.2の`indicator`オブジェクトと同じ形(`next_release_datetime` / `next_event_id` / `latest_release_datetime`を含む)。

## 13.2 GET /api/v1/indicators/{indicator_id}

経済指標詳細を取得する。

Responseには以下を含む：indicator / favorable_direction / related_fx_pairs / latest_event

`latest_event`(v1.31で明確化)：`release_datetime`が現在以前で最も新しいEvent(`id` / `release_datetime` / `status`、状態は問わない)。未来の予定は含めない。該当が無ければ`null`。

Indicator Detailでは、name / code / country / currency / importance / description / frequency / unit / source / source_url / favorable_direction などを取得可能とする。

**indicatorオブジェクトの項目(v1.16で`name_en`・`key_points`、v1.18で`market_view_above`・`market_view_below`、v1.20で`next_release_datetime`・`next_event_id`・`latest_release_datetime`、v1.21で`display_name`を追加)**: 13.1の一覧の各行と13.2の`indicator`は同じ形：

```json
{
  "id": "10000000-0000-0000-0000-000000000001",
  "code": "US_CPI",
  "name": "米国CPI(消費者物価指数)",
  "display_name": "消費者物価指数（CPI）",
  "name_en": "Consumer Price Index",
  "country_code": "US",
  "currency_code": "USD",
  "importance": "HIGH",
  "description": "消費者物価指数（CPI）は、消費者が購入するモノやサービスの価格の変動を測定する指標です。インフレの動向を示す重要な指標であり、金融政策の判断材料として注目されます。",
  "key_points": ["インフレの動向を把握できる", "金融政策への影響が大きい", "為替や株式市場に大きな影響を与える"],
  "frequency": "MONTHLY",
  "unit": "%",
  "source": "U.S. Bureau of Labor Statistics",
  "source_url": null,
  "favorable_direction": "HIGHER_IS_POSITIVE",
  "market_view_above": "米国CPIが予想を上回ると、インフレの高止まりから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。",
  "market_view_below": "米国CPIが予想を下回ると、インフレの落ち着きから利下げが意識され、ドルが売られやすいとされる。",
  "next_release_datetime": "2026-11-10T13:30:00Z",
  "next_event_id": "30000000-0000-0000-0000-000000000011",
  "latest_release_datetime": "2026-09-10T12:30:00Z"
}
```

- `display_name`(v1.21)：一覧画面の表示名(`economic_indicators.display_name`)。HQの表示名ルール(indicator-display-names.md。例: 短い日本語名はそのまま`小売売上高`、定着した略称は併記`消費者物価指数（CPI）`、政策金利は機関名を残す`FOMC政策金利`、発表区分が重要なものは`GDP（改定値）`)に従って人が登録した40文字以内の名前。SCR-005 指標一覧・SCR-010 カレンダー・ホームで指標名として表示する。未登録は`null`(画面側は`name`を表示する)。`name`(正式名)は変えない
- `name_en`(v1.16)：指標の英語名(`economic_indicators.name_en`)。SCR-006で日本語名の下に表示する。未登録は`null`
- `description`：SCR-006の「概要」。日本語1〜2文(v1.16でseedを日本語化)。未登録は`null`
- `key_points`(v1.16)：SCR-006の「注目される理由」。日本語の短文の配列(2〜4件程度、DB上の上限6件)、配列順 = 表示順。**未登録(DBの`NULL`)は`[]`で返し、`null`にはしない**
- `market_view_above` / `market_view_below`(v1.18)：一般的な見方。SCR-008で結果と予想の差に応じて表示(結果が予想を上回ったら`market_view_above`、下回ったら`market_view_below`)。実際の値動きの原因と断定する表示はしない。人が書いた日本語1文(200文字以内、AI生成ではない)。未登録は`null`(画面側で項目を出さない)
- `next_release_datetime` / `next_event_id`(v1.20)：SCR-005の次回発表。その指標の`economic_events`のうち`status = SCHEDULED`かつ`release_datetime`が現在以降で最も早いEvent(同時刻はEvent IDの小さい方)の`release_datetime`とID。該当が無ければ両方`null`。発表時刻を過ぎてもまだ`SCHEDULED`のEvent(取り込み待ち)と`CANCELLED`は次回発表にしない
- `latest_release_datetime`(v1.20)：最新の`status = RELEASED`のEventの`release_datetime`。無ければ`null`。次回発表が無い指標で「前回発表」として表示する。13.2の`latest_event`(状態を問わず、現在以前で最新のEvent。v1.31)とは別の項目
- 3項目は一覧の1ページ分をまとめて求める(指標ごとに問い合わせない)

## 13.3 GET /api/v1/indicators/{indicator_id}/events

指定Indicatorの過去・未来Event一覧を取得する。

Query：from / to / status / page / limit / sort / order(v1.31)

fromはinclusive。toはexclusive。

`order`(v1.31)：`release_datetime`の並び順。`asc` / `desc`。省略時は`status=SCHEDULED`なら`asc`(近い予定が先)、それ以外は`desc`(新しい発表が先)。それ以外の値は422(VALIDATION_ERROR)。

**「次の発表」の求め方(v1.31)**：指標の詳細(SCR-006)・お気に入り・イベントの詳細の「次の発表」は`status=SCHEDULED&from=<現在のUTC>&order=asc&limit=1`の先頭(イベントの詳細は`limit=2`で、表示中のイベントを除いた先頭)。`from`を付けるのは、発表時刻を過ぎてもまだ`SCHEDULED`の行(取り込み待ち。BLS は発表後にジョブを動かすまで、FOMC は発表後もそのまま)を「次の発表」にしないため。該当が無ければ「次の発表」は出さない(過去の発表を代わりに出さない)。13.1 の`next_release_datetime`と同じ条件。

**過去の発表の制限(v1.33、28.2節)**: 各行に`locked`・`required_plan`を追加する。FREEでロックされた`RELEASED`の行は`forecast`・`actual`・`previous`・`surprise`・`surprise_direction`が`null`(日時・`status`・`data_status`はそのまま)。`SCHEDULED`などの未発表の行はロックしない。`meta`・Paginationは変えない(ロックされた行も一覧に出て、件数に含む)。

```json
{
  "data": [
    {
      "event_id": "xxx",
      "indicator_id": "xxx",
      "release_datetime": "2026-06-10T12:30:00Z",
      "release_datetime_precision": "EXACT",
      "importance": "HIGH",
      "status": "RELEASED",
      "data_status": "READY",
      "forecast": null,
      "actual": null,
      "previous": null,
      "surprise": null,
      "surprise_direction": null,
      "locked": true,
      "required_plan": "PRO"
    }
  ],
  "meta": { "page": 1, "limit": 20, "total": 7, "has_next": false },
  "past_release_limit": { "applied": true, "max_for_plan": 3, "pro_max": null }
}
```

- `past_release_limit.applied`：呼び出しユーザーのプランに上限があるとき`true`(FREE)
- `past_release_limit.max_for_plan`：そのプランの`past_releases_max`(FREE `3`、PRO `null` = 上限なし)
- `past_release_limit.pro_max`：PROの値(`null` = 上限なし。「PROならすべての発表を見られる」の表示用)

## 13.4 GET /api/v1/indicators/{indicator_id}/fx-pairs

指定Indicatorに関連するFX Pair一覧を取得する。IndicatorとFX Pairは、IndicatorFxPairによるMany-to-Many関係とする。

Response：fx_pair_id / symbol / priority / is_active

priorityの小さいものを優先対象とする。

## 13.5 GET /api/v1/fx-pairs(v1.6で追加)

有効な通貨ペアのマスタ一覧を返す(SCR-016「対象通貨ペア」・SCR-026 ホーム通貨ペア編集(v1.12)の選択肢)。認証済みであればfeature_code不要(Indicatorsと同じ扱い)。Paginationなし、`symbol`昇順。

```json
{
  "data": [
    { "fx_pair_id": "20000000-0000-0000-0000-000000000001", "symbol": "USDJPY", "base_currency": "USD", "quote_currency": "JPY" }
  ]
}
```

---

# 14. Event API

## 14.1 GET /api/v1/events/{event_id}

特定Economic Eventの詳細を取得する。Event Detail画面の主要API。

Response：

```json
{
  "event": {
    "id": "xxx",
    "indicator_id": "xxx",
    "indicator_name": "米国CPI(消費者物価指数)",
    "display_name": "消費者物価指数（CPI）",
    "revision_status": "NONE"
  },
  "snapshot": {},
  "analysis": {
    "surprise": null,
    "surprise_direction": null
  },
  "explanation": {},
  "related_fx_pairs": [
    {
      "fx_pair_id": "xxx",
      "symbol": "USDJPY",
      "priority": 1,
      "reaction": {
        "timeframe": "5m",
        "pips": 30.0,
        "change_percent": 0.1909,
        "analysis_status": "READY"
      }
    }
  ],
  "major_fx_reactions": [
    {
      "fx_pair_id": "xxx",
      "symbol": "USDJPY",
      "reactions": [
        { "timeframe": "1m", "pips": -8.2, "change_percent": -0.0551, "analysis_status": "READY" },
        { "timeframe": "5m", "pips": -24.5, "change_percent": -0.1646, "analysis_status": "READY" },
        { "timeframe": "15m", "pips": -41.3, "change_percent": -0.2775, "analysis_status": "READY" }
      ]
    }
  ],
  "available_timeframes": [
    "1m",
    "5m",
    "15m",
    "30m",
    "60m"
  ]
}
```

Event Detailでは以下を1回のAPIで取得可能とする。

- EconomicEvent
- RELEASE EventSnapshot
- Surprise
- 最新EventExplanation
- Related FX Pair(軽量なMarket Reaction Summary込み、下記14.2参照)
- Available Timeframe
- 改定の有無を判定できる情報(下記14.3参照)

Movement Chart等の比較的重いデータ、および特定timeframe・特定ペアの詳細Reaction、全revision履歴は別APIで取得する。

**`event.is_provisional`(v1.32で追加)**: 予定の日時がまだ公式に確定していない(暫定)なら`true`、それ以外は`false`(`economic_events.is_provisional`が`true`で、かつ`release_datetime`が今より先のときだけ`true`。14.6節と同じ判定)。

**過去の発表の制限(v1.33、28.2節)**: `event`に`locked`・`required_plan`を追加する。ロックされた発表でも`403`にはせず、同じ形で値だけを隠して返す。

- `event.locked: true`・`event.required_plan: "PRO"`。`event.revision_status`は固定値`"NONE"`(実際の改定の有無に関係なく常に同じ値。下記「古いアプリとの互換」)
- `snapshot`：`forecast`・`actual`・`previous`・`surprise`・`surprise_direction`が`null`(`unit`・`source`・`source_url`・`captured_at`はそのまま。snapshotが無ければ従来どおり`null`)
- `analysis`：`surprise`・`surprise_direction`が`null`
- `explanation`：`null`
- `related_fx_pairs[].reaction`・`major_fx_reactions[].reactions[]`：`pips`・`change_percent`が`null`、`analysis_status`は固定値`"NOT_ANALYZABLE"`(通貨ペアの一覧と`timeframe`はそのまま)
- `available_timeframes`・日時・`status`・`data_status`・指標の情報はそのまま
- ロックされていなければ`event.locked: false`・`event.required_plan: null`で、従来と同じ

**古いアプリとの互換(v1.33、HQ指示 2026-10-22)**: ビルド17/18のアプリは`event.revision_status`(`NONE` / `REVISED`)と`analysis_status`(`READY` / `DATA_PENDING` / `DATA_UNAVAILABLE` / `NOT_ANALYZABLE`)を`null`にできない型で読むため、`null`を返すと詳細画面全体が読み込みエラーになり、お気に入りに入れたロックされた発表も一覧から消える。そこでロックされた発表ではこの2つを古いアプリの値の中の固定値(`NONE`・`NOT_ANALYZABLE`)で返す。常に同じ値なので、隠した改定の有無・データの状態は分からない。**クライアントは`locked`を先に見て、`locked: true`のときはこの2つを表示や判断に使わない。** 古いアプリでは、値が「--」で表示され(鍵の印は出ない)、相場反応詳細などの子のAPIは`403 PLAN_LIMIT_EXCEEDED`を知らないため一般的なエラー表示になる

**`event.display_name`(v1.22で追加)**: 指標の一覧画面の表示名(13.2節の`display_name`、未登録は`null`)。画面は`display_name`を指標名として表示し、`null`なら`indicator_name`(正式名)を表示する。`indicator_name`は変えない。

**`major_fx_reactions`(v1.17で追加)**: SCR-007「主要通貨ペアの値動き(pips)」の表。行 = 通貨ペア、列 = `1m`・`5m`・`15m`。「通貨ペアを選択して詳細を見る」で選んだ行の`fx_pair_id`・`symbol`でSCR-008 相場反応詳細(18章)を開く。

**`snapshot.secondary_value_kind`/`secondary_forecast`/`secondary_actual`/`secondary_previous`(v1.35で追加)**: 21章参照。副指標が設定されていない指標(米国CPI以外)は常に`null`。

- 対象の通貨ペア：有効な(`is_active`)通貨ペアのうち、基軸通貨または決済通貨がイベントの通貨(`currency_code`)と同じもの。最大4件
- 並び順：指標の`related_fx_pairs`に含まれるペアを`priority`順で先に、残りは固定の主要順(`USDJPY`・`EURUSD`・`GBPUSD`・`AUDUSD`・`USDCHF`・`USDCAD`・`EURJPY`・`GBPJPY`・`AUDJPY`・`CADJPY`)、それ以外は`symbol`順
- イベントの通貨を含む通貨ペアが1件もない場合は、`related_fx_pairs`の通貨ペア(`priority`順、最大4件)を返す。どちらもなければ`[]`
- `reactions`は常に`1m`・`5m`・`15m`の3件(この順)。値は`event_price_reactions`の保存値で、14.2節の`reaction`・18章と同じ(10章の計算式)。発表前・価格データがないときは`pips`・`change_percent`が`null`で`analysis_status`が`DATA_PENDING`。`release_datetime_precision`で対象外のtimeframe(11.1節)は`NOT_ANALYZABLE`
- feature_code：`related_fx_pairs[].reaction`と同じく`VIEW_BASIC_EVENT`のみ(`VIEW_MARKET_REACTION`は不要)。SCR-008で使う`GET /events/{id}/reaction`は従来どおり`VIEW_MARKET_REACTION`が必要

## 14.2 related_fx_pairsのMarket Reaction Summary(v1.1で追加、A-2)

`related_fx_pairs`の各要素に、基本情報(fx_pair_id / symbol / priority)に加えて軽量な`reaction`オブジェクトを含める。

- `reaction.timeframe`: MVPでは`5m`固定(主要timeframeとして採用)
- `reaction.pips`
- `reaction.change_percent`
- `reaction.analysis_status`: `READY` / `DATA_PENDING` / `DATA_UNAVAILABLE` / `NOT_ANALYZABLE`(7章参照)

詳細なOHLC Chartや全timeframeの詳細Reactionは、既存の`GET /events/{id}/reaction`・`GET /events/{id}/reaction/chart`を利用する(18章・19章)。これにより、Event Detail画面で複数FX Pairの反応を1回のAPI取得で表示できる。

## 14.3 改定状態の判定情報(v1.1で追加、A-1)

`event.revision_status`として、以下のいずれかを返す。

- `NONE`: 改定なし
- `REVISED`: 1件以上の改定が存在する

**算出方法(v1.3で明記、L-6)**: `revision_status`はDBに保存された列ではなく、`EventRevision`の存在有無(`event_id`に紐づく行数)からBackendが都度動的に算出する値である。RELEASE Snapshotの値自体は一切変更しない。

詳細な改定履歴(誰が・いつ・どの値を、等)が必要な場合は、16.1節の`GET /events/{event_id}/revisions`を別途呼び出す。Event Detail API自体には改定履歴の全件を含めない(Responseの肥大化を避けるため)。

## 14.4 GET /api/v1/speeches(v1.6で追加)

要人発言の一覧(HQ指示 2026-10-05)。必要なfeature_code：`VIEW_BASIC_EVENT`。

Query：`from` / `to`(ISO 8601。fromはinclusive、toはexclusive) / `importance`(`LOW` / `MEDIUM` / `HIGH`) / `currency`(発言者の通貨、ISO 4217の英大文字3桁) / `page` / `limit`。`statement_datetime`降順。

Response：`{ "data": SpeechSummary[], "meta": { page, limit, total, has_next } }`

```json
{
  "speech_id": "50000000-0000-0000-0000-000000000001",
  "speaker": {
    "speaker_id": "40000000-0000-0000-0000-000000000001",
    "name": "ジェローム・パウエル",
    "title": "FRB理事",
    "organization": "FRB",
    "country_code": "US",
    "currency_code": "USD",
    "photo_url": "https://api.example.com/api/v1/speaker-photos/powell.jpg"
  },
  "title": "FOMC後の記者会見",
  "summary": "政策金利の据え置きを説明し、今後の判断はデータ次第との認識を示した。",
  "statement_datetime": "2026-09-17T18:30:00+00:00",
  "importance": "HIGH",
  "status": "DELIVERED"
}
```

- `summary`：出典に基づく事実の要約。未発言・未作成は`null`
- `status`：`SCHEDULED` / `DELIVERED` / `CANCELLED`
- `speaker.photo_url`(v1.24、v1.25で絶対URLに統一)：要人の公式写真の**絶対URL**、無ければ`null`(アプリは頭文字と機関の色で表示)。14.7節

## 14.5 GET /api/v1/speeches/{speech_id}(v1.6で追加)

要人発言1件(SpeechSummary、14.4節と同じ形)。`speech_id`がUUID形式でなければ`422 VALIDATION_ERROR`、存在しなければ`404 SPEECH_NOT_FOUND`。必要なfeature_code：`VIEW_BASIC_EVENT`。

**reactions(v1.28で追加、主要通貨ペアの値動き)**: SpeechSummaryに`reactions`を加えて返す。発言済み(`status = DELIVERED`)の発言だけ、発言者の`currency_code`を含む有効な通貨ペア最大4件(14.11節の順)。発言前(`SCHEDULED`)・中止(`CANCELLED`)は`[]`。

```json
{
  "reactions": [
    {
      "fx_pair_id": "20000000-0000-0000-0000-000000000001",
      "symbol": "USDJPY",
      "pre_statement_price": 155.31,
      "pips": { "1m": 9.8, "5m": 21.4, "15m": 34.6 }
    }
  ]
}
```

- `pre_statement_price`：発言前の価格(14.11節)。価格が無ければ`null`
- `pips`：各時間足の`pips`(14.11節)。価格が無い・まだその時刻になっていない時間足は`null`
- 必要なfeature_codeは`GET /events/{id}`の`major_fx_reactions`と同じく`VIEW_BASIC_EVENT`のみ

## 14.6 GET /api/v1/calendar(v1.14で追加)

SCR-010 経済カレンダー(画面番号はui-screens.md)。期間内の経済指標イベントと要人発言を1つの一覧で返す。iOSは月のマス目(日ごとに重要度の色の点)と、選んだ日の一覧(時刻順)の両方をこのResponseから作る。必要なfeature_code：`VIEW_BASIC_EVENT`。

Query：
- `from` / `to`(必須。ISO 8601。fromはinclusive、toはexclusive)。`to`が`from`以前、または期間が62日を超える場合は`422 VALIDATION_ERROR`
- `importance`(任意。`LOW` / `MEDIUM` / `HIGH`。1つだけ指定。14.4節と同じ)
- `currency`(任意。ISO 4217の英大文字3桁。指標は指標の通貨、要人発言は発言者の通貨で絞り込む)
- `timezone`(任意、v1.15。IANA名。既定`UTC`)。プランの期間の上限(下記)を計算するタイムゾーン。`from` / `to`の解釈は変えない。解決できない名前は`422 VALIDATION_ERROR`

プランの期間の上限(v1.15、28.1節)。62日以内の確認の後に判定する：

- `from`が`limits.calendar_earliest_from`(27章。FREEは先月1日 00:00、PROは5年前の1月1日 00:00。いずれも`timezone`の現地時刻)より前：PROなら見られる場合は`403 PLAN_LIMIT_EXCEEDED`(`required_plan: "PRO"`)、PROでも見られない場合は`422 VALIDATION_ERROR`
- `to`が`limits.calendar_latest_to`(両プラン共通。2年後の1月1日 00:00 = 来年末まで)より後：`422 VALIDATION_ERROR`(PROでも変わらないため)
- 境界ちょうど(`from` = `calendar_earliest_from`、`to` = `calendar_latest_to`)は許可する

Paginationなし(期間の上限で件数を抑える)。

Response：`{ "from": string, "to": string, "items": CalendarItem[] }`(`from` / `to`はRequestの値をそのまま返す)

```json
{
  "kind": "INDICATOR",
  "id": "30000000-0000-0000-0000-000000000003",
  "indicator_id": "10000000-0000-0000-0000-000000000002",
  "title": "米国雇用統計(非農業部門雇用者数)",
  "display_name": "非農業部門雇用者数（NFP）",
  "speaker_name": null,
  "speaker_photo_url": null,
  "country_code": "US",
  "currency_code": "USD",
  "importance": "HIGH",
  "datetime": "2026-10-08T12:30:00+00:00",
  "datetime_precision": "EXACT",
  "status": "SCHEDULED",
  "is_provisional": false
}
```

- `kind`：`INDICATOR`(経済指標イベント)/ `SPEECH`(要人発言)
- `id`：`INDICATOR`は`event_id`(14.1節で詳細を取得)、`SPEECH`は`speech_id`(14.5節で詳細を取得)
- `indicator_id`(v1.16)：`INDICATOR`はイベントの指標ID(13.2節で指標詳細 SCR-006 を取得)、`SPEECH`は常に`null`
- `title`：`INDICATOR`は指標名、`SPEECH`は発言の題名(`speech_events.title`)。`GET /notifications/upcoming`(24.6節)と同じ付け方
- `display_name`(v1.21)：`INDICATOR`は指標の一覧画面の表示名(13.2節の`display_name`、未登録は`null`)、`SPEECH`は常に`null`
- `speaker_name`：`SPEECH`だけ。発言者の表示名。`INDICATOR`は`null`
- `speaker_photo_url`(v1.25)：`SPEECH`だけ。発言者の公式写真の絶対URL(14.7節、14.4節の`speaker.photo_url`と同じ値)。写真の無い要人と`INDICATOR`は`null`
- `country_code` / `currency_code`：`INDICATOR`は指標の値、`SPEECH`は発言者の値
- `datetime`：`INDICATOR`は`release_datetime`、`SPEECH`は`statement_datetime`
- `datetime_precision`：`INDICATOR`は`release_datetime_precision`(6章)、`SPEECH`は常に`EXACT`
- `status`：`INDICATOR`はイベントの`status`(`SCHEDULED` / `RELEASED` / `CANCELLED`)、`SPEECH`は発言の`status`(`SCHEDULED` / `DELIVERED`)。**`CANCELLED`の要人発言は返さない**
- `is_provisional`(v1.32)：`INDICATOR`は`economic_events.is_provisional`(予定の日時がまだ公式に確定していない = 暫定なら`true`)。`SPEECH`は常に`false`。いまのところ`true`になるのはFOMCの日程表の暫定の会合だけ(data-sources.md 15章。FRBの「各会合の日程は直前の会合で確認されるまで暫定」というルールと、FRBのカレンダーにまだ発表時刻が載っていない会合)。iOSは`true`の行に「予定（暫定）」と表示する。`datetime`・`status`の意味は変えない(暫定でも`status`は`SCHEDULED`)。**`datetime`を過ぎた行は常に`false`**(DBの`is_provisional`が`true`のままでも。会合が過ぎた後に「予定（暫定）」が残らないよう、応答を作る時点で判定する。`GET /events/{id}`も同じ)
- **既知の制約(FOMCの行、v1.32)**: FOMCの日程表の行(provider `fomc_schedule`)は予定だけで、**発表後も`status = SCHEDULED`・`data_status = PENDING`(`DATA_PENDING`)のまま**変わらない。政策金利の結果(実績値)・相場反応(値動きの取り込みジョブは`RELEASED`の行だけを対象にする)・過去の結果(`/history`)は**自動では入らない**。`GET /home`では発表の当日中も「これからの予定」の側に出る(iOSは`status = SCHEDULED`の行を「これから」に分けるため)。`GET /events/{id}`の`snapshot`は`null`、値動きは`DATA_PENDING`のまま
- 並び順：`datetime`昇順 → 同時刻は`INDICATOR`が先 → `id`昇順

## 14.7 GET /api/v1/speaker-photos/{file}(v1.25で追加)

要人の公式写真の画像ファイル。14.4節の`speaker.photo_url`・14.6節の`speaker_photo_url`が指す先。**認証なし**(画像の読み込みにはJWTを付けない)。Entitlementなし。

- `file`：`^[a-z0-9-]+\.(jpg|png)$`に合うファイル名だけを受け付ける(`/`・`..`・大文字などを含む名前は読まない)。合わない名前・存在しないファイルは`404 NOT_FOUND`
- Response：画像そのもの。`Content-Type`は`.jpg`が`image/jpeg`、`.png`が`image/png`。`Cache-Control: public, max-age=86400`
- ファイルは Backend の`assets/speaker-photos/`に置く。出典・取得日・利用条件は同じ場所の`SOURCES.md`

写真の扱い：

- 置くのは FRB の公式写真だけ(federalreserve.gov、2026-10-13取得)。利用条件(https://www.federalreserve.gov/disclaimer.htm)は「特に断りがなければパブリックドメインで、許可なく複製・配布できる。出典として FRB を示す」。リンクは可だがフレーム内表示は不可のため、直リンクせず複製を自前で配信する
- 写真を表示する画面では「出典: 米国連邦準備制度理事会(FRB)」を示す
- ほかの機関の要人の写真は利用条件を確かめていないので置かない(`photo_url`は`null`、アプリは頭文字と機関の色で表示)

`speakers.photo_url`(DB)からResponseの値への変換：

| DBの値 | Responseの値 |
|---|---|
| `null` | `null` |
| 絶対URL(`https://…`) | そのまま |
| `speaker-photos/<file>`(`<file>`は上の形式) | `${base}/api/v1/speaker-photos/<file>`。`base`は環境変数`PUBLIC_BASE_URL`(末尾の`/`は除く)、未設定ならリクエストの`protocol://host` |
| それ以外 | `null`(壊れたリンクを返さない) |

## 14.8 GET /api/v1/speeches/{speech_id}/reaction(v1.28で追加)

要人発言の値動き(既知の制約は14.9節の後)。**`GET /events/{event_id}/reaction`(18章)と同じQuery・同じ形**(アプリは同じデコーダーを使う)。`event_id`には`speech_id`、`pre_release_price`には発言前の価格(14.11節)が入る。必要なfeature_code：`VIEW_MARKET_REACTION`。

Query：`fx_pair_id`(必須、UUID) / `timeframe`(`1m` / `5m` / `15m` / `30m` / `60m` / `all`、省略時`all`)

- `timeframe=all`(省略時)：`{ event_id, fx_pair_id, pre_release_price, reactions: [...] }`。`reactions`は`1m`・`5m`・`15m`・`30m`・`60m`の5件、各要素は`timeframe` / `post_release_price` / `movement` / `pips` / `change_percent` / `max_upward` / `max_downward` / `max_upward_pips` / `max_downward_pips` / `analysis_status`
- 単一の`timeframe`：`{ event_id, fx_pair_id, timeframe, pre_release_price, post_release_price, movement, pips, change_percent, max_upward, max_downward, max_upward_pips, max_downward_pips, analysis_status }`
- `analysis_status`：発言前(`SCHEDULED`) = `DATA_PENDING`、中止(`CANCELLED`) = `NOT_ANALYZABLE`(どちらも数値はすべて`null`)。発言済みは、発言時刻 + N分がまだ来ていなければ`DATA_PENDING`、発言前の価格かN分後の価格が無ければ`DATA_UNAVAILABLE`(数値は`null`)、そろっていれば`READY`。要人発言には時刻の精度(`release_datetime_precision`)が無いため、`EXACT`と同じ扱い
- Error：`speech_id`・`fx_pair_id`がUUID形式でない・`timeframe`が不正 → `422 VALIDATION_ERROR`。発言が無い → `404 SPEECH_NOT_FOUND`。通貨ペアが無い → `404 FX_PAIR_NOT_FOUND`

## 14.9 GET /api/v1/speeches/{speech_id}/reaction/chart(v1.28で追加)

要人発言のチャート。**`GET /events/{event_id}/reaction/chart`(19章)と同じQuery・同じ形・同じ表示範囲**。`event_id`には`speech_id`、`release_datetime`には`statement_datetime`が入る。必要なfeature_code：`VIEW_MARKET_REACTION`。

Query：`fx_pair_id`(必須、UUID) / `timeframe`(必須、`1m` / `5m` / `15m` / `30m` / `60m`)

Response：`{ event_id, fx_pair_id, timeframe, release_datetime, window_from, window_to, prices: [{ timestamp, open, high, low, close, volume }] }`。表示範囲は発言時刻を基準に19章と同じ(`1m`前後15分・`5m`前後60分・`15m`前後3時間・それ以外は前30分〜後60分)。`prices`は`fx_prices`にある足だけ(補った足は返さない)。発言の状態に関係なく、範囲内にある実際の足を返す。

**既知の制約(v1.33、HQ判断 2026-10-22)**: 要人発言は無料プランの「過去の発表」制限(28.2節)の対象外。発言の時刻がロックされた経済指標の発表の近くにあると、14.8節の値動き・14.9節のチャート・この比較のpipsに、その発表の前後の動きが含まれるため、**市場の値動きから発表の影響を推測できる可能性がある**。発表の値(結果・予想・前回)はここからは分からない(21章の残課題)。

## 14.10 GET /api/v1/speakers/{speaker_id}/comparison(v1.28で追加)

要人ごとの過去の発言の比較(過去イベント比較(21章)の要人発言版)。その要人の**発言済み(`DELIVERED`)**の発言を`statement_datetime`の新しい順に、プランの`history_events_max`件(FREE 5件・PRO 20件、28.1節)まで。必要なfeature_code：`VIEW_HISTORICAL`(21章と同じ)。

Query：`fx_pair_id`(UUID、省略時はその要人の通貨の1件目のペア(14.11節の順)。該当するペアが無ければ`fx_pair_id`・`symbol`は`null`、`pips_by_timeframe`はすべて`null`)

```json
{
  "speaker": {
    "speaker_id": "40000000-0000-0000-0000-000000000001",
    "name": "ジェローム・パウエル",
    "title": "FRB理事",
    "organization": "FRB",
    "country_code": "US",
    "currency_code": "USD",
    "photo_url": "https://api.example.com/api/v1/speaker-photos/powell.jpg"
  },
  "fx_pair_id": "20000000-0000-0000-0000-000000000001",
  "symbol": "USDJPY",
  "events": [
    {
      "speech_id": "50000000-0000-0000-0000-000000000001",
      "title": "FOMC後の記者会見",
      "statement_datetime": "2026-09-17T18:30:00+00:00",
      "importance": "HIGH",
      "pips_by_timeframe": { "1m": 9.8, "5m": 21.4, "15m": 34.6 }
    }
  ],
  "history_limit": { "applied": 1, "max_for_plan": 20, "pro_max": 20 }
}
```

- `speaker.photo_url`：14.4節と同じ(絶対URLか`null`)
- `pips_by_timeframe`：14.11節の計算の`1m`・`5m`・`15m`の`pips`。価格が無ければ`null`
- `history_limit`：21章と同じ意味(`applied` = 実際に使った発言の件数 = min(発言済みの件数, `max_for_plan`))
- ページングは無い(最大でも`history_events_max`件)。統計は返さない
- Error：`speaker_id`・`fx_pair_id`がUUID形式でない → `422 VALIDATION_ERROR`。要人が無い → `404 SPEAKER_NOT_FOUND`。指定した通貨ペアが無い → `404 FX_PAIR_NOT_FOUND`

## 14.11 要人発言の値動きの計算(v1.28で追加)

経済指標イベントの値動き(`event_price_reactions`、Ingestion Workerが書く)と違い、要人発言の値動きは**保存しない**。14.5節・14.8節・14.10節は、応答のたびに`fx_prices`の**1分足**(`timeframe = '1m'`)から計算する(`src/domain/speechReactions.ts`)。保存用のテーブル・ジョブは追加していない(発言は経済指標より少なく、1回の応答で読む足は通貨ペアあたり最大75本のため)。

- 足の`timestamp`は足の始まり(db-design.md 3.11節)なので、1分足は`timestamp` + 1分に終わる。**「時刻Xの価格」= Xに終わる1分足(`timestamp` = X − 1分)の終値**(seedの経済指標イベントと同じ: 12:30の発表 → 発表前 = 12:29の足の終値、1m = 12:30の足の終値)
- **発言前の価格**(`pre_statement_price` / `pre_release_price`)：`statement_datetime`以前に終わった最後の1分足の終値。発言の15分より前に終わった足は使わない(無ければ`null`)
- **N分後の価格**(`post_release_price`)：`statement_datetime` + N分に終わる1分足の終値。その足が無ければ`null`(前後の足で補わない)
- `movement` = N分後 − 発言前、`pips` = `movement` ÷ pip_size(**円が後ろの通貨ペア(…JPY)は0.01 = ×100、それ以外は0.0001 = ×10000**)、`change_percent` = `movement` ÷ 発言前 × 100(10章と同じ式)
- `max_upward` / `max_downward`(と`_pips`)：発言時刻からN分後までに終わる1分足の高値・安値の、発言前の価格との差の最大・最小(10.4・10.5節と同じ定義)
- 丸め：`pips`系は0.1(実際の気配の最小単位)、価格・`movement`系は小数6桁、`change_percent`は小数4桁
- 発言済み(`DELIVERED`)の発言だけ数値を出す。`analysis_status`は14.8節
- **通貨ペアの選び方**(14.5節・14.10節の省略時)：有効な(`is_active`)通貨ペアのうち、発言者の`currency_code`を含むもの。順番は`USDJPY`・`EURUSD`・`GBPUSD`・`AUDUSD`・`USDCHF`・`USDCAD`・`EURJPY`・`GBPJPY`・`AUDJPY`・`CADJPY`(14.1節の主要ペアの順)・`EURGBP`・`EURCHF`・`CHFJPY`・`NZDUSD`・`NZDJPY`・`EURAUD`、それ以外は通貨ペア名の順。最大4件。例：USD → USDJPY・EURUSD・GBPUSD・AUDUSD、JPY → USDJPY・EURJPY・GBPJPY・AUDJPY、EUR → EURUSD・EURJPY・EURGBP…

## 14.12 GET /api/v1/events/{event_id}/reaction-analysis(v1.56で追加、v1.57で価格点の条件を追加)

発表後の1分足の終値の動きを、窓ごとに**記述的に**分類して返す(価格の予測・売買の助言ではない)。応答のたびに`fx_prices`の1分足と`event_price_reactions`から計算し、ラベルは保存しない。パラメータセットは`rx-v1`(暫定、`meta.param_set_status` = `PROVISIONAL`)。DB変更なし・新しいエラーコードなし。コード: `src/routes/reactionAnalysis.ts`、`src/schemas/reactionAnalysis.ts`、`src/domain/reactionClassification/*`、`src/authorization/reactionAnalysis.ts`、`src/domain/technical/rightsLedger.ts`。

**Request**: Path `event_id`(UUID形式)。Query `fx_pair_id`(任意、UUID形式。省略時は`strategy-analysis`と同じ既定ペア = 指標の関連ペアのうち`priority`昇順→主要ペアの順→`symbol`順の先頭)。他のQuery項目は無視する。認証は`Authorization: Bearer <Supabase JWT>`。

**処理の順**(上で打ち切り。下は実行されない):

1. 認証(Bearer)なし・無効 → `401 UNAUTHORIZED`
2. `PRICE_FEATURES_ENABLED`が`false` → `404 NOT_FOUND`(DBを読まない)
3. データ権利台帳が feature `eventReactionAnalysis` を確認済みでない → `403 DATA_RIGHTS_UNCONFIRMED`(静的な台帳でDBを読まない。迂回フラグなし)
4. `VIEW_BASIC_EVENT`なし → `403 FEATURE_NOT_ENTITLED`
5. `VIEW_ADVANCED_STATS`なし → `200`で`available:false`(下記「available:falseの応答」。価格・イベントのテーブルは読まない。このときは`event_id`の入力検証もしない)
6. `event_id`・`fx_pair_id`がUUID形式でない → `422 VALIDATION_ERROR`
7. イベントが無い → `404 EVENT_NOT_FOUND`
8. `fx_pair_id`が無い・無効・指標の通貨を含まない → `404 FX_PAIR_NOT_FOUND`
9. 使えるペアが1つも無い指標 → `200`(`fx_pair:null`、`windows:[]`、`history:{windows:[]}`、`reference`/`baseline`/`initial`は`null`、`selectable_pairs:[]`、`dst_mismatch_caution`・`meta`・`market_event`はオブジェクト。`meta.price_points_included`も付く)

データ不足(1分足なし・欠け・基準変動なし)はHTTPエラーにせず、窓ごとの`classification_status` = `UNDETERMINED`と`reason`で表す(7章と同じ方針)。

**エラー**: `403 DATA_RIGHTS_UNCONFIRMED`の不足一覧は**`error.missing`**(`error`オブジェクト直下。`detail`というキーは無い)。形は`{ "error": { "code": "DATA_RIGHTS_UNCONFIRMED", "message": "...", "missing": ["twelvedata_free_internal:commercialUse", ...] } }`。`missing`の要素は`<sourceId>:<right>`、台帳のエントリが0件なら`<sourceId>:*`、`providerName`・`termsUrl`が未記録なら`<sourceId>:providerName`・`<sourceId>:termsUrl`も入る。`422`の`message`は`"<path>: <問題>; ..."`の連結。`404 NOT_FOUND`は`{ "error": { "code": "NOT_FOUND", "message": ... } }`。

**権利の条件**(`src/domain/technical/rightsLedger.ts`の`REQUIRED_RIGHTS`、台帳は`src/domain/technical/rightsRegistry.ts`の`twelvedata_free_internal`):

- このルートが開く条件(3の権利ゲート): **`commercialUse` + `derivedDisplay` + `storage`**が、それぞれ`confirmed`・証跡URLつき・確認日(`YYYY-MM-DD`)つき、かつエントリに`providerName`・`termsUrl`が記録されていること。`redistribution`は要らない。
- **価格点**(各窓の`close_price`と`reference.pre_release_price`)を返す条件: 台帳の全エントリで **`externalDisplay`**が`confirmed`(証跡URLと確認日つき)。ルートの権利ゲートには含まれない(`externalDisplay`が未確認でも200で分析結果を返す)。判定は静的な台帳だけで、環境変数・Query・ヘッダでは切り替えられない。
- 参考(別のAPI): 生のローソク足を返す`chartHistory`(テクニカル分析API、v1.55)は、`externalDisplay` / `storage` / `history` / `userLimit`に加えて**`redistribution`**が要る。
- 台帳の現在の既定は全項目`unconfirmed`なので、このAPIは`403 DATA_RIGHTS_UNCONFIRMED`のまま。

**Response**(`data`ラッパーなし。`strategy-analysis`と同じ。キーと順序は固定):

| キー | 型・内容 |
|---|---|
| `event_id` | string(uuid) |
| `available` | boolean |
| `required_entitlement` | `"VIEW_ADVANCED_STATS"` \| null(`available:false`のときだけ値あり) |
| `event` | `{ indicator_id, indicator_code, name, country_code, currency_code, release_datetime, release_datetime_precision }`。`release_datetime`はミリ秒つきUTC(`"...:00.000Z"`)。`release_datetime_precision`は`EXACT` / `DATE_ONLY` / `APPROXIMATE` / `UNKNOWN`。`EXACT`でないと分類しない |
| `fx_pair` | `{ fx_pair_id, symbol, pip_size }`。`pip_size`は`symbol`が`JPY`で終われば0.01、それ以外0.0001。全てのpipsはこの値での換算 |
| `selectable_pairs` | `[{ fx_pair_id, symbol, is_default }]`(分析できるペア。既定ペアの順) |
| `market_event` | `{ group_key, independent_market_events:1, indicator_count, co_released_indicators:[{indicator_id, indicator_code}], label_shared }`。同じ提供元・同じEXACTの時刻の指標は同じ価格経路・同じラベルを共有する。`group_key`は束ねられないとき`null`。`label_shared` = `indicator_count > 1` |
| `meta` | 下記 |
| `dst_mismatch_caution` | `{active:false}` または `{active:true, reason:'US_EU_DST_TRANSITION_DATES_DIFFER', from_date, to_date}`(`from_date`を含み`to_date`を含まない。`YYYY-MM-DD`。発表のUTC日付が、米国と欧州/英国で夏時間の切替日がずれる期間に入るときtrue。2026年: 03-08〜03-29、10-25〜11-01。2027年: 03-14〜03-28、10-31〜11-07。オーストラリア・ニュージーランドは未対応) |
| `reference` | `{ pre_release_price?, pre_release_bar_closed_at }`。`pre_release_price`は発表時刻ちょうどに終わる1分足の終値(P0。その足が無ければ`null`、古い足で代用しない)で、`meta.price_points_included`が`true`のときだけキーが存在する。`pre_release_bar_closed_at`は常にキーがあり、P0があれば`release_datetime`と同じ時刻、無ければ`null` |
| `baseline` | `{ kind:'MAX_OWN_TYPICAL_NY', source:'MAX_OWN_TYPICAL'\|'OWN_ONLY'\|'NONE', sigma_pips, sigma_own_pips, sigma_typical_pips (number\|null), typical_session_count, clock_mismatch_sessions, pre_window_overlaps:[overlap item] }`。sigma = max(発表前60分の値, 同じNY時刻の過去セッションの値)。`pre_window_overlaps[].offset_minutes`は負 |
| `initial` | `{ window_minutes:2, signed_pips, direction:'UP'\|'DOWN'\|'FLAT'\|null, z0 }`(最初の2分。窓の値とは別) |
| `windows` | 下記。`minutes` = 1, 5, 15, 30, 60の固定順5要素 |
| `history` | 下記。15・30・60分窓だけ |

`meta`: `param_set_id`(`'rx-v1'`)、`param_set_status`(`'PROVISIONAL'`\|`'VALIDATED'`)、`params_hash`(`sha256:<64hex>`)、`params`(`windows` [1,5,15,30,60]、`classified_windows` [15,30,60]、`w0`、`k_small`、`k_pb`、`r_push`、`r_full`、`rho`、`phi`、`end_median_bars`、`missing_bars_tolerated_in_window`、`eps`、`borderline_tolerance`、`baseline{...}`、`overlap{min_importance}`、`history{max_samples, min_determined}`)、`classifier_version`、`data_source`(`'twelvedata_free_internal'`)、`bars_as_of`(ISO UTC\|null)、`computed_at`、`time_basis`(`{event_times:'UTC', baseline_clock:'America/New_York'}`)、**`price_points_included`**(boolean。価格点を返したか。常に付く。使えるペアが無い200でも付く)、`rights_ledger`(`{entry_id, provider_name (string\|null), terms_url (string\|null), status:'confirmed', features:['eventReactionAnalysis'], confirmed_at ('YYYY-MM-DD'\|null), evidence_urls:[...]}`。`confirmed_at`・`evidence_urls`は必要な3権利だけから作り、`externalDisplay`の証跡は含まない)、`history_limits`(`{max_samples:10, min_required:3}`)。この順。

`windows[]`:

- `minutes`: 1 | 5 | 15 | 30 | 60
- `data_status`: `AVAILABLE` | `UNAVAILABLE` | `DATA_PENDING`(既存の`event_price_reactions`の行の状態。行が無い・行が`PENDING`は`DATA_PENDING`)
- `pips` / `high_pips` / `low_pips` / `range_pips`(number\|null。既存の`event_price_reactions`と同じ値。`range_pips` = `high_pips` − `low_pips`)
- `close_price`(number\|null): **`meta.price_points_included`が`true`のときだけキーが存在する**。`false`のときはキーごと無い(`null`ではない。1・5分の参考窓を含む全窓)。`true`で`data_status`が`AVAILABLE`以外の窓は`null`。丸めない。
- `classification_status`: `CLASSIFIED` | `UNDETERMINED` | `REFERENCE_ONLY` | `PENDING`
- `label`: `CONTINUATION` | `PULLBACK` | `FULL_RETRACE` | `REVERSAL` | `UNDETERMINED` | `null`
- `reason`: string\|null
- `evidence`: object\|null(`CLASSIFIED`のときだけ。`initial_z` / `peak_offset_pips` / `worst_pullback_pips` / `worst_pullback_ratio` / `final_offset_pips` / `final_retracement_ratio` / `final_offset_in_noise_units` / `borderline`。頂点・谷の時刻は含まない)
- `overlap`: `{ has_overlap, items:[{ kind:'EVENT'|'SPEECH', id, name?, datetime, currency, importance:'MEDIUM'|'HIGH', offset_minutes, time_uncertain }] }`(窓 (T, T+n] に入る、ペアの通貨のどちらかの、重要度MEDIUM以上の別の予定・要人発言。中止と同時発表グループの発表は除く。1・5分窓にも返る)

`classification_status`との対応: `CLASSIFIED` = label は4分類のどれか・reason `null`・evidence あり。`UNDETERMINED` = label `UNDETERMINED`・reason あり・evidence `null`。`REFERENCE_ONLY` = label `null`・reason あり・evidence `null`。`PENDING` = label・reason・evidence すべて`null`(窓の終わり + 確定待ち2分が未到来)。**1分窓・5分窓は常に`REFERENCE_ONLY`**(値は返すが分類しない。1分窓は`WINDOW_TOO_SHORT`、5分窓は`WINDOW_EXCLUDED_BY_PARAMS`。非EXACTの発表でも変わらない)。**15・30・60分窓**が`CLASSIFIED` / `UNDETERMINED` / `PENDING`のどれか(非EXACTは`PENDING`より優先して`UNDETERMINED`/`RELEASE_TIME_NOT_EXACT`)。

`reason`(`UNDETERMINED`、判定順): `RELEASE_TIME_NOT_EXACT`(1分足は読まない)/ `NO_PRICE_DATA`(経路全体 = P0の足から発表後60分までの61点が1点も無い。窓ごとの範囲ではない)/ `MISSING_BARS`(窓内に欠けた足が1本でもある。補間しない)/ `BASELINE_UNAVAILABLE`(基準変動が作れない。発表前60分の有効な1分終値変化が40本未満、またはσ<=0)/ `NO_INITIAL_MOVE` / `SMALL_INITIAL`。`REFERENCE_ONLY`の`reason`: `WINDOW_TOO_SHORT` / `WINDOW_EXCLUDED_BY_PARAMS`。

丸め: `pips`系(`pips` / `high_pips` / `low_pips` / `range_pips` / `signed_pips`と`evidence`の`*_pips`)は小数2桁。比率・z系・sigma系・`shares`は小数4桁。`close_price`・`pre_release_price`は丸めない。

`history`: `{ windows:[{ minutes (15|30|60), status:'OK'|'INSUFFICIENT_SAMPLE'|'NO_HISTORY', sample_count, min_required:3, max_samples:10, determined_count, undetermined_count, undetermined_by_reason:{<reason>:n}, overlap_count, class_counts:{CONTINUATION,PULLBACK,FULL_RETRACE,REVERSAL}, shares (null または各0〜1), dominant_label (null または4分類), samples:[{event_id, release_datetime, label, reason, has_overlap}] }] }`。標本 = 同じ指標・同じペア・同じ窓の、この発表より前の`status='RELEASED'`かつ`EXACT`の発表(新しい順に最大10)。`sample_count`が0 → `NO_HISTORY`、判定できた標本が3以上 → `OK`、それ以外 → `INSUFFICIENT_SAMPLE`。`shares`と`dominant_label`は`OK`のときだけ値が入る(最多が同数なら`dominant_label`は`null`)。1分足が無い過去の発表も標本に数える(`UNDETERMINED`/`NO_PRICE_DATA`)。現在の発表が非EXACTなら過去標本を読まず`NO_HISTORY`。`history_events_max`(28.1節)は使わない。

**価格点の有無の2つの形**(v1.57): `meta.price_points_included` = `true`のとき `reference`は`{pre_release_price, pre_release_bar_closed_at}`、各窓に`close_price`あり。`false`のとき `reference`は`{pre_release_bar_closed_at}`だけ、各窓に`close_price`なし。`pips`・`high_pips`・`low_pips`・`range_pips`・ラベル・`evidence`・過去比較・基準変動は、どちらの場合も同じ値。

**available:falseの応答**(`VIEW_ADVANCED_STATS`なし): `event_id`(入力値のまま)と`required_entitlement:"VIEW_ADVANCED_STATS"`以外は、`event` / `fx_pair` / `market_event` / `meta` / `dst_mismatch_caution` / `reference` / `baseline` / `initial` / `history` = `null`、`selectable_pairs` = `[]`、`windows` = `[]`。

**Entitlements**: `GET /entitlements`(27章)の最上位に **`event_reaction_analysis_enabled`**(bool、既定`false`)。`PRICE_FEATURES_ENABLED`が`true`で、台帳が`eventReactionAnalysis`を確認済みのときだけ`true`(= このルートが権利ゲートまで通る)。`VIEW_BASIC_EVENT`・`VIEW_ADVANCED_STATS`の有無とは別なので、`true`でも200で開けるとは限らない(`VIEW_BASIC_EVENT`なし → 403、`VIEW_ADVANCED_STATS`なし → `available:false`)。

---

# 15. Event Snapshot

Event分析では、`EventSnapshot(snapshot_type = RELEASE)`をSource of Truthとする。Release時点の以下の値を保持する：Forecast / Actual / Previous / Unit / Source / Source URL。

RELEASE SnapshotはImmutableとする。後からRevisionが発生してもRelease Snapshotを書き換えない。これにより、「発表時点で市場が知ることができた情報」を後から再現できるようにする。

---

# 16. Event Revision

後から改定された値はEventRevisionで管理する。Release時点の値と改定後の値を明確に区別する。EconomicEventにmutableな`revised_previous`を追加しない。

Revisionが発生した場合はEventRevisionに、field_name / old_value / new_value / effective_at / source / created_at などを記録する。Event分析の基準値はあくまでRELEASE Snapshotとする。

## 16.1 GET /api/v1/events/{event_id}/revisions(v1.1で新設、A-1)

指定Eventの改定履歴一覧を取得する。FEAT-045「Revised Previous表示」に対応するAPI。

Query：page / limit(5章のPagination規約に準拠。改定件数は通常少数のためdefault limitで十分な想定)

Response：

```json
{
  "data": [
    {
      "revision_id": "xxx",
      "event_id": "xxx",
      "field_name": "PREVIOUS",
      "old_value": 3.1,
      "new_value": 3.3,
      "effective_at": "2026-10-05T00:00:00Z",
      "source": "BLS revision release",
      "created_at": "2026-10-05T01:00:00Z"
    }
  ],
  "meta": {
    "page": 1,
    "limit": 20,
    "total": 1,
    "has_next": false
  }
}
```

UI表示時は必ず「改定後」等のラベルを付し、Release Snapshotの値と明確に区別すること(概要設計書v1.6 5.5節のUI表示ルールに準拠)。本APIはRELEASE Snapshotの値を変更しない、参照専用のEndpointである。

---

# 17. Event Explanation

EventExplanationはVersion管理する。MVPではAIによる自由形式の説明ではなく、公式情報に基づく事実ベースのSummary / Sourceを提供する。

Event Detail APIでは最新Versionを返す。最新Versionの判定：event_idごとの最大version とする。created_atだけを基準に最新版を判定しない。

将来的にExplanation履歴APIを追加可能とする。MVPでは履歴取得APIは提供しない。

---

# 18. Event Reaction API

## GET /api/v1/events/{event_id}/reaction

指定EventのMarket Reactionを取得する。

Query：fx_pair_id / timeframe

timeframe：1m / 5m / 15m / 30m / 60m / all

### 18.1 Response形状(v1.1で明確化、B-2)

**timeframeを単一値で指定した場合**(例: `timeframe=5m`)、Responseは単一オブジェクトを返す：

```json
{
  "event_id": "xxx",
  "fx_pair_id": "xxx",
  "timeframe": "5m",
  "pre_release_price": 157.123,
  "post_release_price": 157.423,
  "movement": 0.300,
  "pips": 30.0,
  "change_percent": 0.1909,
  "max_upward": 0.350,
  "max_downward": -0.100,
  "max_upward_pips": 35.0,
  "max_downward_pips": -10.0,
  "analysis_status": "READY"
}
```

**`timeframe=all`を指定した場合**、Responseは`reactions`キーを持つ配列形式を返す：

```json
{
  "event_id": "xxx",
  "fx_pair_id": "xxx",
  "pre_release_price": 157.123,
  "reactions": [
    {
      "timeframe": "1m",
      "post_release_price": 157.200,
      "movement": 0.077,
      "pips": 7.7,
      "change_percent": 0.049,
      "max_upward": 0.080,
      "max_downward": -0.010,
      "max_upward_pips": 8.0,
      "max_downward_pips": -1.0,
      "analysis_status": "READY"
    }
  ]
}
```

`pre_release_price`は全timeframeで共通のため配列の外側(トップレベル)に1つだけ持たせ、各timeframe固有の値(`post_release_price`/`movement`/`pips`等)のみを`reactions`配列の各要素に含める(冗長なデータ重複を避ける)。

`analysis_status`を使用し、Event自体のstatusとは区別する(7章参照、200 OK + status field方式)。

**`max_upward_pips`/`max_downward_pips`の算出方針(v1.3で確定、M-3)**: これらは`EventPriceReaction`テーブルにDB保存された値をそのまま返す。通常の`pips`列と同様にIngestion Worker側で算出・保存し、**API応答時に`pip_size`を用いて都度計算する設計は採用しない**(pips系カラムの保存方針を統一するため)。db-design.md 3.12節参照。

---

# 19. Event Reaction Chart API

## GET /api/v1/events/{event_id}/reaction/chart

Chart表示用の価格データを取得する。

Query：fx_pair_id / timeframe

Chart Window(v1.19で時間足ごとに変更、HQ指示 2026-10-09)：発表時刻を基準に、`1m`は前後15分(初動)、`5m`は前後60分(短期の流れ)、`15m`は前後3時間(全体の流れ)。それ以外の`timeframe`は従来どおりRelease前30分 + Release後60分。Responseに`window_from` / `window_to`(表示範囲、ISO 8601)を含め、Clientはこの範囲で横軸を描く。データが存在する範囲だけ`prices`に入り、足りない分を補った架空の足は返さない

ResponseにはChart描画に必要なOHLCデータを含める。想定項目：timestamp / open / high / low / close / volume。

Release時刻をChart上のEvent Markerとして表示できるデータ構造とする。Chart APIはEventPriceReactionそのものではなく、チャート描画に必要なFxPriceデータを返す。

---

# 20. Historical Event API

## GET /api/v1/events/{event_id}/history

過去Eventの詳細を取得する。Historical Event Detail画面で使用する。

以下を取得できる：Release Snapshot / Forecast / Actual / Previous / Surprise / Explanation / Market Reaction / Related FX Pair / Indicator ID

Release時点のSnapshotを使用して過去イベントを再現する。Historical Event DetailからIndicator Detailへ遷移できるよう、`indicator_id`を必ず返す。

`event`は`id`・`indicator_name`・`display_name`(v1.22で追加。13.2節の`display_name`、未登録は`null`)・`release_datetime`・`importance`。

---

# 21. Historical Comparison API

## GET /api/v1/indicators/{indicator_id}/comparison

指定Indicatorの過去Eventを比較する。

Query：

- fx_pair_id
- timeframe(1m / 5m / 15m / 30m / 60m / all。**v1.1で`all`追加、A-8**)
- from / to
- page / limit(**v1.1で追加、B-4**。default = 20、max = 100。Statisticsはページング対象外)

**過去の発表回の上限(v1.15、28.1節)**: 使う過去の発表回(`RELEASED`)は、直近から`history_events_max`件(FREE 3件(v1.37。それまでは5件)・PRO 20件)だけ。`stats` / `stats_by_timeframe`・`total_events`・`analyzable_events`・`events`・`meta.total`はすべてこの件数の中で数える(上限より後のページは`events: []`)。Responseに`history_limit`を追加する(timeframe単一指定・`all`の両方)：

```json
{
  "history_limit": { "applied": 5, "max_for_plan": 5, "pro_max": 20 }
}
```

- `applied`：実際に使った過去の発表回の件数(= min(発表済みの件数, `max_for_plan`))
- `max_for_plan`：呼び出しユーザーのプランの上限
- `pro_max`：PROの上限(「PROなら20回分」の表示用)

`GET /events/{event_id}/history`(20章)は1回分の発表を返すAPIで、過去の発表回の一覧を使わないため、上限の対象外(変更なし)。ただしv1.33から、その発表が28.2節でロックされていれば`403 PLAN_LIMIT_EXCEEDED`。

**v1.33(HQ判断 2026-10-22)**: 件数(当時は FREE 5回・PRO 20回。v1.37 で FREE は3回)は変えない(28.2節の「直近3回」とは別の上限)。使う発表は「RELEASE snapshotのある`RELEASED`の発表」で、並びは`release_datetime`の新しい順・同時刻は`id`の昇順。統計に使う発表と`events`の一覧は必ず同じ条件・同じ順で数える(以前はsnapshotの無い発表を片方だけが数え得た)。`GET /speakers/{speaker_id}/comparison`(14.10節)も件数は変えない。

**返す項目(v1.33)**: `events`の各行は`event_id`・`release_datetime`・`forecast`・`actual`・`previous`・`surprise`・`surprise_direction`・`pips_by_timeframe`(`1m`・`5m`・`15m`のpips)・`locked`・`required_plan`だけ。解説・改定・`change_percent`・最大上昇/下落などの値動きの詳細は返さない。

**過去の発表の制限(v1.33、HQ指示 2026-10-22「比較機能からFREE制限を迂回できないこと」)**: 件数(FREE 5・PRO 20)は行数の設定としてそのまま。FREEでは、28.2節と同じ規則(DB関数`visible_released_event_ids`、指標ごとに`RELEASED`の直近3回)でロックされる発表の行を、一覧(13.3節)と同じ形で返す。

- ロックされた行：`forecast`・`actual`・`previous`・`surprise`・`surprise_direction`が`null`、`pips_by_timeframe`は3つのキーを残して値がすべて`null`、`locked: true`・`required_plan: "PRO"`。`event_id`・`release_datetime`はそのまま(一覧と同じく日時は隠さない)。ロックされていない行は`locked: false`・`required_plan: null`
- 行は除かずに返す：行数の設定(5回)と一覧(13.3節)の見え方を揃え、隠した行があることを画面で示せるようにするため。日時は一覧でも見えるので、行を残しても新しく分かることはない
- `stats` / `stats_by_timeframe`・`advanced_statistics`・`total_events`・`analyzable_events`は、ロックされていない行だけで計算する(ロックされた発表の値動きはDBから読まない)。平均・最大・最小・件数から隠した値を逆算できない
- `meta`(Pagination)と`history_limit`は行数(ロックされた行を含む)で数える。どちらも値を含まない
- Responseの一番上に`past_release_limit`(13.3節と同じ形)を追加する
- PROは変更なし(ロックしない)
- 直近にRELEASE snapshotの無い`RELEASED`の発表があると、ロックはそれも数えるため、比較の5行のうちロックされていない行が3行より少なくなることがある(値が見えすぎることは無い)

**前回値(v1.33、HQ指示 2026-10-22)**: 3回目の`previous`は4回目の`actual`(またはその改定値)なので、FREEでは28.2節「前回を隠す発表」のとおり`null`・`previous_locked: true`にする(比較の行も同じ)。統計は`previous`を使わない。

**残課題・既知の制約(v1.33、HQ判断 2026-10-22「要人発言の仕様は変えない」)**: 要人発言は28.2節の制限の対象外(要人発言の一覧・詳細・値動き・チャート・話者の比較は従来どおり)。**市場の値動きから発表の影響を推測できる可能性がある**。要人発言のチャート(14.9節。1分足は発言の前後15分、5分足は前後60分、15分足は前後3時間)と値動き(14.8節。発言から1〜60分後)は為替の足を返すため、発言がロックされた発表の近くにあると、その発表の前後の値動きが見える(例: FOMCの声明の30分後の議長会見、日銀の決定の後の総裁会見、米国の8:30 ETの指標と同じ日の午前の講演)。発表の値(結果・予想・前回)は要人発言からは分からない。

`indicator`は`id`・`code`・`name`・`display_name`(v1.22で追加。13.2節の`display_name`、未登録は`null`)。timeframe単一指定・`all`の両方で同じ形。

### 21.1 Response(timeframe単一指定時)

```json
{
  "indicator": { "id": "xxx", "code": "US_CPI", "name": "米国CPI(消費者物価指数)", "display_name": "消費者物価指数（CPI）" },
  "fx_pair": {},
  "timeframe": "5m",
  "total_events": 20,
  "analyzable_events": 18,
  "stats": {
    "average_movement": 0.21,
    "average_pips": 21.0,
    "max_movement": 0.55,
    "min_movement": -0.30,
    "upward_count": 12,
    "downward_count": 6,
    "no_change_count": 0
  },
  "advanced_statistics": {
    "available": true,
    "required_entitlement": null,
    "data": {
      "average_absolute_movement": 0.28,
      "average_absolute_pips": 28.0
    }
  },
  "events": [],
  "meta": {
    "page": 1,
    "limit": 20,
    "total": 20,
    "has_next": false
  }
}
```

### 21.2 Response(timeframe=all指定時、v1.1で追加、A-8)

`stats`/`advanced_statistics`と`events`内の各要素をtimeframeごとに配列化する。18.1節のReaction APIと同様の考え方で、各eventオブジェクトの中に`reactions: []`(1m〜60mの反応)を持たせる:

```json
{
  "indicator": { "id": "xxx", "code": "US_CPI", "name": "米国CPI(消費者物価指数)", "display_name": "消費者物価指数（CPI）" },
  "fx_pair": {},
  "total_events": 20,
  "analyzable_events": 18,
  "stats_by_timeframe": [
    { "timeframe": "1m", "stats": {}, "advanced_statistics": { "available": true, "required_entitlement": null, "data": {} } },
    { "timeframe": "5m", "stats": {}, "advanced_statistics": { "available": true, "required_entitlement": null, "data": {} } }
  ],
  "events": [
    {
      "event_id": "xxx",
      "release_datetime": "2026-09-12T13:30:00Z",
      "forecast": 3.0,
      "actual": 3.2,
      "previous": 3.1,
      "surprise": 0.2,
      "surprise_direction": "POSITIVE",
      "secondary_value_kind": "MOM_PCT",
      "secondary_forecast": null,
      "secondary_actual": 0.1,
      "secondary_previous": 0.2,
      "reactions": [
        { "timeframe": "1m", "pips": 7.7, "change_percent": 0.049, "analysis_status": "READY" }
      ]
    }
  ],
  "meta": {}
}
```

これにより、SCR-006(1m〜60mの反応を含む一覧表示)を不要なAPI連打なしで取得できる。

### 21.3 Advanced Statisticsの段階的制御(v1.2で確定、B-1)

Advanced Statistics全体を403で拒否するのではなく、**`VIEW_HISTORICAL`を持つユーザーであれば`stats`(Basic Statistics)は常に取得可能**とし、`VIEW_ADVANCED_STATS`を持たないユーザーには`advanced_statistics`オブジェクト自体は返しつつ、中身を以下のように制御する。

**`VIEW_ADVANCED_STATS`を持たない場合**:

```json
{
  "advanced_statistics": {
    "available": false,
    "required_entitlement": "VIEW_ADVANCED_STATS",
    "data": null
  }
}
```

**`VIEW_ADVANCED_STATS`を持つ場合**:

```json
{
  "advanced_statistics": {
    "available": true,
    "required_entitlement": null,
    "data": {
      "average_absolute_movement": 0.28,
      "average_absolute_pips": 28.0
    }
  }
}
```

`available: false`は「データが存在しない」のではなく「Entitlement不足で見られない」ことを意味し、Clientはこれを明確に区別して表示する(例: 「Proで解放」バナー等)。この区別を必須のResponse契約とする。

分析不能EventはStatisticsから除外する。ただし`total_events`と`analyzable_events`は分けて返す。これにより、「過去20回あるが、分析可能なのは18回」という状態をUI上で表現できる。

---

# 22. Historical Statistics

Statisticsでは以下を扱う。

- average_movement
- average_absolute_movement
- average_pips
- average_absolute_pips
- max_movement
- min_movement
- max_pips
- min_pips
- upward_count
- downward_count
- no_change_count

Direction判定：pips > 0 → upward、pips < 0 → downward、pips = 0 → no_change

DATA_PENDING / DATA_UNAVAILABLE / NOT_ANALYZABLEはStatisticsに含めない。StatisticsはBackendで計算する。

---

# 23. Search API

## GET /api/v1/search

MVPでは横断検索を提供する。

Query：q / type / page / limit(**v1.1で確認、B-3: 現状のtype以外の追加Filterは、features.md/要件定義書に具体的な要求記載がないため追加しない**)

type：all / indicator / event / fx_pair / currency

### 23.1 検索対象(v1.1で修正、A-5・A-6)

**Indicator**: `EconomicIndicator.name` / `EconomicIndicator.code`

**Event**(v1.1で修正、A-6): ~~event name~~ → `EconomicIndicator.name` / `EconomicIndicator.code`(Eventは`indicator_id`経由でIndicatorに紐づくため、Indicator名・コードを検索基準とする)。加えて`release_datetime`等の日付属性による絞り込みを想定する。**`EconomicEvent`に独立した`event_name`カラムは存在しないため、これへの直接検索は行わない。** 要件定義書5.2節等に残る`event_name`の記載は43章「他ドキュメントへの変更候補」で報告する。

**FX Pair**: `FxPair.symbol`

**Currency**(v1.1で修正、A-5): `currency_code`(DB上のSource of Truth)に加え、**アプリケーション側の静的なCode→Nameマッピング**(例: `USD → US Dollar`、`JPY → Japanese Yen`、`EUR → Euro`)を用いてcurrency nameでも検索可能にする。DBに`currencies`マスタテーブルは追加しない。将来Currency情報が大幅に増える場合のみマスタテーブル化を再検討する。

MVPでは部分一致検索。Full Text SearchはMVP対象外。

**Eventの並び(v1.31)**：① 該当した各指標の次の予定(`status = SCHEDULED`かつ`release_datetime`が現在以降で最も早いもの、1指標1件)を近い順、② `release_datetime`が現在より前のEvent(状態は問わない)を新しい順、の順に`limit`件まで返す。2件目以降の未来の予定と、未来の`CANCELLED`は返さない(未来の予定が先頭を埋めないため)。

**表示名(v1.22で追加)**: `indicators`の各行(`id`・`code`・`name`・`display_name`・`country_code`・`currency_code`)と`events`の各行(`id`・`indicator_id`・`indicator_name`・`display_name`・`release_datetime`・`status`)に`display_name`(13.2節、未登録は`null`)を返す。検索対象は変えない(`display_name`では検索しない)。

### 23.2 Search Index方針(v1.2で確定、B-5)

**pg_trgm + GIN Indexを正式採用する。** 部分一致検索(`ILIKE '%…%'`)は標準のB-tree Indexでは効率的に利用できないため、以下のカラムに`pg_trgm`拡張によるGIN Indexを追加する方針を確定した。

| テーブル.カラム | 目的 |
|---|---|
| `EconomicIndicator.name` | Indicator検索(23.1節) |
| `EconomicIndicator.code` | Indicator検索(23.1節) |
| `FxPair.symbol` | FX Pair検索(23.1節) |

`currency_code`は静的マッピングによる検索(DBクエリ不要)のためIndex対象外。`event`検索は`EconomicIndicator.name`/`code`のIndexを経由するため、`EconomicEvent`側への追加Indexは不要。

**この変更はdb-design.mdへの追記対象であり、本ラウンドでdb-design.md v4.1として反映した(DB Migrationは未実施、ドキュメント上の追記のみ)。** 詳細はdb-design.md 7章「Index一覧」参照。

---

# 24. Account API

## 24.1 GET /api/v1/account

現在のユーザー情報を取得する。

Response：

- user_id
- display_name(v1.5で追加。未設定は`null`)
- birth_date(v1.5で追加。`YYYY-MM-DD`の暦日、タイムゾーンなし。未設定は`null`)
- created_at
- updated_at

ProfileはSupabase Authのユーザー作成時には作られないため、GET/PATCHとも先にProfileを作成(既存なら何もしない)してから処理する。

**(v1.1で変更、A-4)**: `timezone`をResponseから削除した。timezoneはProfileに永続化せず、必要なEndpoint(Home等)でRequestごとに明示的に受け取る方式に変更したため(6章参照)。

## 24.2 PATCH /api/v1/account

Account情報を更新する。

Body(v1.5、いずれも省略可・送ったフィールドのみ更新。未知のフィールドは`422 VALIDATION_ERROR`):

- display_name: 1〜200文字(前後の空白は除去)、または`null`で未設定に戻す
- birth_date: `YYYY-MM-DD`の実在する日付で1900-01-01〜今日(UTC)、または`null`

Responseは24.1節と同じ形。

**(v1.1で変更、A-4)**: `timezone`の更新機能を削除した。Account APIはDBの`Profile`テーブルに実在するカラムのみを更新対象とする。

Email / PasswordはSupabase Auth側で管理する。Backend APIから直接Auth情報を変更しない。

## 24.3 DELETE /api/v1/account(v1.4で追加)

ログイン中のユーザーを**物理削除**する(SCR-026、HQ確定 2026-10-02)。

- Supabase Authのユーザー(`auth.users`)をAdmin APIで削除し、`profiles`以下(`subscriptions` / `entitlements` / `user_settings`)はFKのON DELETE CASCADEで同時に削除される(db-design.md §7)
- Response：`204 No Content`
- App Storeの自動更新サブスクリプションはAppleが管理するため本APIでは解約されない。iOS側の削除画面で、事前にApp Storeで解約するよう案内する
- 削除後、iOSはローカルのセッションを破棄してサインアウトする

## 24.4 GET /api/v1/settings(v1.4で追加)

ユーザー設定を取得する(SCR-016 通知設定 / SCR-018 表示・地域設定 / SCR-019 チャート設定。30章の表では旧番号SCR-020 / SCR-021)。初回アクセス時はDBの既定値で行を作成して返す。

```json
{
  "notifications": {
    "push": true,
    "indicators": true,
    "speeches": true,
    "fx_pairs": null,
    "importances": ["HIGH", "MEDIUM"],
    "lead_minutes": 5,
    "quiet_hours_enabled": false,
    "quiet_start": "23:00",
    "quiet_end": "07:00"
  },
  "display": {
    "language": "ja",
    "region": "JP",
    "timezone": "Asia/Tokyo",
    "theme": "SYSTEM",
    "text_size": "STANDARD",
    "date_format": "YYYY/MM/DD",
    "time_format": "24H",
    "currency": "JPY",
    "week_start": "MONDAY"
  },
  "chart": {
    "default_fx_pair_symbol": null,
    "default_timeframe": "5m",
    "chart_type": "CANDLE",
    "show_indicators": true,
    "indicator_ma": true,
    "indicator_bollinger": false,
    "indicator_macd": true,
    "indicator_rsi": false,
    "indicator_stochastic": false,
    "crosshair": true,
    "price_line": true
  },
  "home": {
    "fx_pairs": null
  },
  "updated_at": "2026-10-02T00:00:00Z"
}
```

- `notifications`(v1.6で全面変更、SCR-016 通知設定、HQ指示 2026-10-05)：iOSは本設定に基づく24.6節の結果から**端末内のローカル通知**を予約する。旧方針「MVPは通知対象の保存のみ・Push送信なし」(HQ確定 2026-10-02)は本指示で置き換え。Backendからのリモートpush送信・デバイストークン管理は引き続き行わない
  - `push`：プッシュ通知(全体のON/OFF)。`false`なら他の項目に関わらず通知しない
  - `indicators`：重要な経済指標の通知 / `speeches`：要人発言の通知
  - `fx_pairs`：対象通貨ペア(`fx_pairs.symbol`の配列)。`null` = すべての通貨ペア
  - `importances`：通知する重要度(`HIGH` / `MEDIUM` / `LOW`の1件以上)。Responseは常に`HIGH`→`MEDIUM`→`LOW`の順
  - `lead_minutes`：通知タイミング。`0`(発表時) / `5` / `10` / `15` / `30` / `60`(分前)
  - `quiet_hours_enabled` / `quiet_start` / `quiet_end`(v1.7で追加)：通知しない時間帯。既定はOFF・`23:00`〜`07:00`。時刻は`"HH:MM"`(24時間制、`00:00`〜`23:59`)で、`display.timezone`の現地時刻として扱う。`quiet_start`を含み`quiet_end`を含まない`[quiet_start, quiet_end)`。`quiet_end < quiet_start`は日付をまたぐ(既定の23:00〜07:00)。`quiet_start = quiet_end`は抑止なし。適用は24.6節
  - 旧フィールド`pre_release` / `result` / `favorites` / `min_importance`は削除(既存値の移行はdb-design.md §3.14)
- `display.language`：`ja` / `en`、`display.region`：ISO 3166-1 alpha-2、`display.timezone`：IANA timezone名。Home等のRequestに渡すtimezoneの既定値としてiOSが利用する(6章の「Requestで明示的に受け取る」方針は変更しない)
- `display`の表示項目(v1.9で追加、SCR-018 表示・地域設定)。値は以下の列挙のみ(大文字小文字も一致)
  - `theme`：テーマ。`SYSTEM`(端末の設定に従う) / `DARK` / `LIGHT`。既定は`SYSTEM`
  - `text_size`：文字サイズ。`SMALL` / `STANDARD` / `LARGE`。既定は`STANDARD`
  - `date_format`：日付の表示形式。`YYYY/MM/DD` / `YYYY-MM-DD` / `MM/DD/YYYY` / `YYYY年M月D日`。既定は`YYYY/MM/DD`
  - `time_format`：時刻の表示形式。`24H`(24時間制) / `12H`(12時間制)。既定は`24H`
  - `currency`：表示通貨。`JPY` / `USD` / `EUR` / `GBP` / `AUD` / `CAD` / `CHF` / `NZD`。既定は`JPY`
  - `week_start`：週の始まり。`SUNDAY` / `MONDAY`。既定は`MONDAY`
  - いずれもiOSの表示に使う設定値で、Backendの他APIのResponse(日時はISO 8601のまま等)は変えない
- `chart.default_fx_pair_symbol`：`fx_pairs.symbol`または`null`、`chart.default_timeframe`：`1m` / `5m` / `15m` / `30m` / `60m`
- `chart`の表示項目(v1.9で追加、SCR-019 チャート設定)
  - `chart_type`：チャートの種類。`CANDLE`(ローソク足) / `LINE`(ライン) / `BAR`(バー)。既定は`CANDLE`
  - `show_indicators`：テクニカル指標を表示するか(全体のON/OFF)。既定は`true`。`false`なら`indicator_*`の値に関わらず表示しない(`indicator_*`の値は保持する)
  - `indicator_ma`(移動平均線、既定`true`) / `indicator_bollinger`(ボリンジャーバンド、既定`false`) / `indicator_macd`(MACD、既定`true`) / `indicator_rsi`(RSI、既定`false`) / `indicator_stochastic`(ストキャスティクス、既定`false`)：各テクニカル指標の表示
  - `crosshair`：クロスヘア(十字カーソル)の表示。既定は`true`
  - `price_line`：現在値ラインの表示。既定は`true`
- `home`(v1.12で追加、SCR-026 ホーム通貨ペア編集)
  - `fx_pairs`：ホームの主要通貨ペア欄に表示する通貨ペア(`fx_pairs.symbol`の配列、1〜3件)。配列の順 = 表示順。`null` = 既定(`USDJPY`・`EURUSD`・`EURJPY`の順)。設定例：`{ "fx_pairs": ["USDJPY", "EURUSD", "EURJPY"] }`。`GET /home`での使い方は12章
  - 選択肢は13.5節`GET /fx-pairs`の一覧

## 24.5 PATCH /api/v1/settings(v1.4で追加)

ユーザー設定を部分更新する。Bodyは24.4節と同じ構造で、**送ったフィールドのみ**更新する。未知のフィールドは`422 VALIDATION_ERROR`。存在しない`default_fx_pair_symbol`も`422`。Responseは更新後の24.4節と同じ形。

`notifications`のValidation(v1.6)。違反はいずれも`422 VALIDATION_ERROR`：

- `importances`：1件以上。重複は除去して保存する
- `fx_pairs`：`null`、または1件以上・重複なしの配列。`fx_pairs`テーブルに存在しない(または無効な)symbolを含む場合は`422`
- `lead_minutes`：`0` / `5` / `10` / `15` / `30` / `60`以外は`422`
- `quiet_hours_enabled`：真偽値のみ(v1.7)
- `quiet_start` / `quiet_end`：`"HH:MM"`(`00:00`〜`23:59`、時・分とも2桁)以外は`422`。`"7:00"`・`"24:00"`・秒付き`"23:00:00"`も`422`。`quiet_start = quiet_end`は許容する(抑止なし)(v1.7)

`display` / `chart`のValidation(v1.9)。違反はいずれも`422 VALIDATION_ERROR`で、Body全体を保存しない：

- `display.theme` / `text_size` / `date_format` / `time_format` / `currency` / `week_start`、`chart.chart_type`：24.4節の列挙以外は`422`。小文字(`"dark"`・`"24h"`等)や`null`も`422`
- `chart.show_indicators` / `indicator_ma` / `indicator_bollinger` / `indicator_macd` / `indicator_rsi` / `indicator_stochastic` / `crosshair` / `price_line`：真偽値のみ。`"true"`・`1`・`null`は`422`

`home`のValidation(v1.12)。違反はいずれも`422 VALIDATION_ERROR`で、Body全体を保存しない：

- `home.fx_pairs`：`null`、または1〜3件・重複なしの配列。空配列・4件以上・重複は`422`。`fx_pairs`テーブルに存在しない(または無効な)symbolを含む場合も`422`(`notifications.fx_pairs`と同じ確認)
- `home: { "fx_pairs": null }`で既定に戻す。`home`を送らない場合は保存済みの値を変えない

プランの上限(v1.15、28.1節)。上記のValidation(`422`)の後に判定し、違反は`403 PLAN_LIMIT_EXCEEDED`(`required_plan: "PRO"`)で、Body全体を保存しない。**送ったフィールドだけ**確認する(保存済みの値が上限より広くても、送らなければエラーにしない)。PROは制限なし：

- FREEの`notifications.importances`：`["HIGH"]`のみ。`MEDIUM` / `LOW`を含むと`403`
- FREEの`notifications.fx_pairs`：1件の配列のみ。`null`(すべての通貨ペア)・2件以上は`403`

## 24.6 GET /api/v1/notifications/upcoming(v1.6で追加)

ローカル通知の予約対象を返す(SCR-016、HQ指示 2026-10-05)。呼び出しユーザーの保存済み設定(24.4節)で絞り込む。必要なfeature_code：`VIEW_BASIC_EVENT`。

Query：

- `from`(任意、ISO 8601。既定: 現在時刻)
- `to`(任意、ISO 8601。既定: `from` + 7日)
- `to <= from`、または期間が14日を超える場合は`422 VALIDATION_ERROR`

Response：

```json
{
  "lead_minutes": 5,
  "items": [
    {
      "kind": "SPEECH",
      "id": "50000000-0000-0000-0000-000000000004",
      "title": "経済見通しに関する講演",
      "display_name": null,
      "speaker_name": "ジェローム・パウエル",
      "importance": "HIGH",
      "scheduled_at": "2026-10-14T16:00:00Z",
      "notify_at": "2026-10-14T15:55:00Z",
      "country_code": "US",
      "currency_code": "USD",
      "related_fx_pairs": ["EURUSD", "USDJPY"]
    }
  ]
}
```

- `kind`：`INDICATOR`(`id` = `economic_events.id`、`title` = 指標名) / `SPEECH`(`id` = `speech_events.id`、`title` = 発言タイトル)
- `display_name`(v1.22で追加)：INDICATORは指標の一覧画面の表示名(13.2節の`display_name`、未登録は`null`)、SPEECHは常に`null`。`title`(指標の正式名)は変えない
- `speaker_name`：SPEECHのみ。INDICATORは`null`
- `scheduled_at`：`release_datetime` / `statement_datetime`。`notify_at` = `scheduled_at` − `lead_minutes`。いずれも秒精度のUTC(`Z`、小数秒なし)
- `related_fx_pairs`：INDICATOR = `indicator_fx_pairs`のsymbol(priority順)、SPEECH = 発言者の通貨をbaseまたはquoteに含む有効な`fx_pairs`のsymbol(symbol順)

抽出ルール(Backend実装: `src/domain/notifications.ts`)：

1. `push = false`なら`items`は空
2. `indicators = true`なら経済指標、`speeches = true`なら要人発言を対象にする
3. `status = SCHEDULED`のみ。経済指標は`release_datetime_precision = EXACT`のみ(時刻が確定していないものは「N分前」を決められないため)
4. `importance`が`importances`に含まれること
5. `fx_pairs`が`null`でなければ、`related_fx_pairs`と1件以上共通すること
6. `notify_at >= from`かつ`scheduled_at <= to`
7. `quiet_hours_enabled = true`なら、`notify_at`を`display.timezone`(IANA名。解決できない場合は`Asia/Tokyo`)の現地時刻に直した値が`[quiet_start, quiet_end)`に入る項目を除外する(v1.7)。判定は`scheduled_at`ではなく`notify_at`で行う。`quiet_start = quiet_end`なら除外しない
8. `notify_at`昇順、最大60件(iOSのローカル通知予約上限64件に余裕を持たせる)。上限は上記の除外後に適用する

プランの上限(v1.15、28.1節)。4・5の判定の前に、保存済みの`importances` / `fx_pairs`へ呼び出し時点のプランの上限を当てはめる(PROの間に保存した広い設定が、FREEに戻った後も効かないようにするため。保存済みの値は書き換えない)：

- FREEの`importances`：`HIGH`だけ残す。`HIGH`を含まない場合は`["HIGH"]`として扱う
- FREEの`fx_pairs`：保存済みの先頭1件だけ使う。`null`(すべての通貨ペア)は`["USDJPY"]`として扱う
- PROは保存済みの値をそのまま使う

## 24.7 POST /api/v1/support/requests(v1.10で追加)

お問い合わせ・フィードバックを送信する(SCR-020 ヘルプ・お問い合わせ)。認証済みであれば全ユーザーが利用でき、特定feature_codeを要求しない。送信内容はすべて`support_requests`(db-design.md §3.17)に保存し、ルールとテンプレートで自動返信する(LLMは使わない。Backend実装: `src/domain/support.ts`)。

Request：

```json
{
  "kind": "INQUIRY",
  "category": "NOTIFICATION",
  "body": "通知が届く時間を変更できますか?",
  "app_version": "1.0.0",
  "os_version": "iOS 18.0",
  "device_model": "iPhone16,1"
}
```

- `kind`(必須)：`INQUIRY`(お問い合わせ) / `FEEDBACK`(ご意見・ご要望)
- `category`(必須)：`ACCOUNT` / `BILLING` / `NOTIFICATION` / `CHART` / `DATA` / `BUG`(不具合の報告) / `OTHER`。FEEDBACKのiOSは`OTHER`を送る
- `body`(必須)：前後の空白を除いて1〜2000文字。保存・返却は前後の空白を除いた値
- `app_version` / `os_version` / `device_model`(任意、各100文字以内、`null`可)：不具合調査用の端末情報。空文字は`null`として保存する。個人を特定する情報は送らない
- 上記以外のフィールドは`422 VALIDATION_ERROR`。意味のない内容は`422`にせず受け付ける(下記の判定で返信しない)

Response：`201 Created`

```json
{
  "id": "0d6f3c2e-5b1a-4c8e-9f4e-2a7b6c1d9e01",
  "kind": "INQUIRY",
  "category": "NOTIFICATION",
  "body": "通知が届く時間を変更できますか?",
  "status": "REPLIED",
  "reply_body": "お問い合わせありがとうございます。通知の対象や時間は、設定画面の「通知設定」から変更できます。通知が届かない場合は、iPhoneの「設定」アプリ > 通知で、本アプリの通知が許可されているかもご確認ください。",
  "replied_at": "2026-10-06T03:00:00Z",
  "created_at": "2026-10-06T03:00:00Z"
}
```

- `status`：`REPLIED`(返信あり) / `ESCALATED`(不具合として登録・返信あり) / `IGNORED`(返信しない)
- `reply_body` / `replied_at`：`IGNORED`は`null`。iOSは`IGNORED`のとき「受け付けました」とだけ表示する
- `replied_at` / `created_at`：秒精度のUTC(`Z`、小数秒なし)
- 判定結果(`classification`)とGitHub Issueの情報はクライアントに返さない

判定(上から順に最初に当てはまったもの。`kind`に関わらず同じルール)：

| 判定 | 条件 | status | 返信 |
|---|---|---|---|
| `SPAM` | URLだけの本文 / URLが3件以上(画像共有サービス`imgur.com`・`drive.google.com`・`photos.app.goo.gl`・`gyazo.com`のURLは数えない。v1.11) / 禁止語(暴言・広告の定型語の短いリスト)を含む。英語の汚い言葉(shit等)は、ほかにほとんど内容がない場合かURLと一緒の場合だけ。「氏ね」は直前がカタカナ・漢字でない場合だけ(「パウエル氏ねぇ」は対象外)(v1.11) | `IGNORED` | なし |
| `NONSENSE` | 5文字未満(かな・漢字を含む場合は2文字未満。「返金希望」等は対象外。v1.11) / 文字(かな・漢字・英字等)を含まない(数字・記号・絵文字のみ) / 1種類の文字が80%以上(「ああああああ」等) / 英字のみでキーボード連打とみなせる(「asdfghjkl」等、子音6文字以上の連続またはキー配列の並び。`GBPCHF`等の通貨コードの組み合わせは対象外(v1.11)) | `IGNORED` | なし |
| `BUG` | `category = BUG`(利用者が選んだ場合は常に)、または本文に不具合の語(落ちる / クラッシュ / 不具合 / バグ / エラー / フリーズ / 強制終了 / 固まる / 動かない / 表示・反映されない / 起動しない / ログインできない / 読み込めない / 開かない / crash / bug / error / freeze。v1.11で丁寧語・過去形(「表示されません」「落ちます」等)も対象。英語は単語単位)を含む。ただし「不具合ではない」「エラーが出ないように」等の否定・回避の表現と、直前に相場の語(円・ドル・レート等)がある「落ちた」は数えない(v1.11) | `ESCALATED` | 不具合受付のテンプレート + GitHub Issue作成 |
| `VALID` | 上記以外 | `REPLIED` | INQUIRYは`category`ごとのテンプレート、FEEDBACKはご意見用のテンプレート |

返信テンプレート(日本語・2〜4文)：

- `ACCOUNT`：設定画面の「アカウント情報」「アカウント削除」を案内
- `BILLING`：プランの支払いはApp Storeのサブスクリプションで管理され、解約・変更はiPhoneの「設定」アプリ > Apple ID > サブスクリプションから行う旨を案内
- `NOTIFICATION`：設定画面の「通知設定」と、端末の通知設定(本アプリの通知の許可)を案内
- `CHART`：設定画面の「チャート設定」を案内
- `DATA`：表示している値の出典と、発表直後の反映について案内
- `OTHER`：受付のお礼と、よくある質問の案内
- FEEDBACK：「ご意見ありがとうございます。…今後の改善の参考にさせていただきます。」
- BUG：「不具合のご報告ありがとうございます。開発チームで確認し、修正対象として登録しました。…」

GitHub Issue(`BUG`のみ)：

- Backend環境変数`GITHUB_ISSUES_TOKEN`(GitHubのトークン)・`GITHUB_ISSUES_REPO`(`owner/name`)が両方設定されている場合だけ、`POST https://api.github.com/repos/{GITHUB_ISSUES_REPO}/issues`で作成する。未設定なら作成しない(保存・返信は通常どおり)
- タイトル：`[アプリ不具合報告] ` + 本文先頭40文字。ラベル：`bug`、`from-app`
- 本文：受付ID(`support_requests.id`)・種別・カテゴリ・アプリバージョン・OS・端末と、本文。**`user_id`・メールアドレスは含めない**。本文と端末情報をNFKC正規化したうえで、メールアドレス・電話番号(日本の形式。`(03)1234-5678`も)・カード番号(空白・ハイフン区切りを含む)・7桁以上の数字列を`[削除済み]`に置き換えてから送る(v1.11)
- 作成に失敗しても(GitHubの障害・トークン不正等)利用者へのResponseは`201`のまま。ログに記録し、`status = ESCALATED`、Issue番号・URLは`null`のままとする
- **`GITHUB_ISSUES_TOKEN`はBackend(サーバー)だけに設定し、iOSアプリには含めない**。対象リポジトリのIssues書き込みだけを許可したfine-grained tokenを推奨する

送信回数の上限：1ユーザーにつき直近1時間で5件まで(`support_requests`の行数で判定。`IGNORED`も数える)。超えた場合は`429 RATE_LIMITED`(保存しない)。v1.11: 件数の確認と保存はDB関数`insert_support_request`(db-design.md §3.17)で1トランザクションとして行い、同じユーザーの同時送信でも上限を超えない。上限を超えた送信ではGitHub Issueも作成しない。

## 24.8 GET /api/v1/support/requests(v1.10で追加)

呼び出しユーザー本人の送信履歴を新しい順に最大50件返す(SCR-020)。他ユーザーの行は返さない。

Response：

```json
{
  "data": [
    {
      "id": "0d6f3c2e-5b1a-4c8e-9f4e-2a7b6c1d9e01",
      "kind": "INQUIRY",
      "category": "NOTIFICATION",
      "body": "通知が届く時間を変更できますか?",
      "status": "REPLIED",
      "reply_body": "お問い合わせありがとうございます。…",
      "replied_at": "2026-10-06T03:00:00Z",
      "created_at": "2026-10-06T03:00:00Z"
    }
  ]
}
```

各要素は24.7節のResponseと同じ形。Paginationなし。

## 24.9 GET /api/v1/notifications(v1.23で追加)

アプリ内の通知一覧(ホームの通知ベル → 通知一覧、notification-inbox-spec.md)。サーバーに記録した呼び出しユーザー本人の通知を返す。必要なfeature_code：`VIEW_BASIC_EVENT`(24.6節と同じ)。

Query：

- `order`(任意):`desc`(既定、`notify_at`の新しい順) / `asc`(古い順)。同じ`notify_at`は記録した順
- `kind`(任意):`INDICATOR` / `SPEECH` / `RATE_ALERT` / `CALENDAR_UPDATE` / `SYSTEM`。`items`だけを絞り込む
- それ以外の値は`422 VALIDATION_ERROR`

Response：

```json
{
  "items": [
    {
      "id": "6f1c0a3e-2d4b-4c1a-9e7f-3b2a1c0d9e8f",
      "kind": "INDICATOR",
      "target_id": "3a000000-0000-0000-0000-000000000001",
      "trigger": "LEAD_5",
      "lead_minutes": 5,
      "title": "日本CPI(消費者物価指数)",
      "body": "発表の5分前です（10/16 8:30発表・重要度 高）",
      "display_name": "消費者物価指数（CPI）",
      "speaker_name": null,
      "country_code": "JP",
      "importance": "HIGH",
      "scheduled_at": "2026-10-15T23:30:00Z",
      "notify_at": "2026-10-15T23:25:00Z",
      "read_at": null,
      "expires_at": "2026-11-14T23:25:00Z"
    }
  ],
  "unread_count": 1
}
```

- `id`：通知一覧の行のID(24.10節で使う)。イベントのIDは`target_id`
- `kind` / `target_id`：`INDICATOR`は`economic_events.id`、`SPEECH`は`speech_events.id`(24.6節の`id`)、`RATE_ALERT`(v1.27)は`rate_alerts.id`(24.12節)、`CALENDAR_UPDATE`(v1.27)は`event_schedule_changes.id`。`SYSTEM`はまだ作られない(将来用)
- `trigger`：通知の種類。発表の何分前か(`lead_minutes`)が N のとき`LEAD_N`、0のとき`AT_RELEASE`。`RATE_ALERT`は`CROSSED`、`CALENDAR_UPDATE`は`RESCHEDULED`(日時の変更)/ `CANCELLED`(中止)
- `lead_minutes`：`trigger`から求めた何分前か(`AT_RELEASE` = 0)。それ以外の`trigger`(システム通知など)は`null`
- `title`：24.6節の`title`(指標の正式名・発言のタイトル)。`display_name`・`speaker_name`も24.6節と同じ(INDICATORの`speaker_name`、SPEECHの`display_name`は`null`)
- `body`：本文。アプリのローカル通知と同じ書き方で、時刻は`display.timezone`(解決できない場合は`Asia/Tokyo`)。「発表の5分前です（M/d H:mm発表・重要度 高）」、0分前は「まもなく発表です（…）」、SPEECHは「発表」が「発言」
- `scheduled_at` / `notify_at` / `read_at` / `expires_at`：秒精度のUTC(`Z`、小数秒なし)。`read_at = null`は未読
- `expires_at` = `notify_at` + 保存期間(INDICATOR / SPEECH / SYSTEM 30日、RATE_ALERT / CALENDAR_UPDATE 7日。Backend実装: `src/domain/notificationInbox.ts`の`NOTIFICATION_RETENTION_DAYS`)
- `unread_count`：期限切れでない未読の件数。`kind`では絞り込まない(通知ベルのバッジ用)
- Paginationなし(保存期間で件数が限られるため)

呼び出しのたびに次の順で処理する：

1. **記録**：24.6節の抽出ルール(通知設定・プランの上限・`lead_minutes`・通知しない時間帯)で選んだ通知のうち、`notify_at <= 現在時刻`かつ期限切れでないものを`notification_inbox`に入れる。24.6節との違いは次のとおり
   - `status`は`SCHEDULED`に加えて発表済み(`RELEASED`)・発言済み(`DELIVERED`)も対象(5分前に通知した指標は、一覧を開くころには発表済みのことが多いため)。`CANCELLED`は対象外
   - 60件の上限なし
   - さかのぼるのは保存期間(30日)まで、かつ通知設定を最後に保存した時刻(`user_settings.updated_at`)まで。初めて使う人や`lead_minutes`を変えた人に、受け取る設定ではなかった過去の通知を並べないため
   - 同じ`(kind, target_id, trigger)`の行があれば何もしない(重複しない)。`LEAD_5`と`AT_RELEASE`は別の行
   - `push = false`のときは記録しない(記録済みの行は返す)。下の`RATE_ALERT`・`CALENDAR_UPDATE`も同じ
   - **`RATE_ALERT`(v1.27)**：呼び出しユーザーの有効なレートアラート(プランの上限の件数まで、古い順)を最新の価格(24.12節)で判定し、`ABOVE`は価格 >= `target_price`、`BELOW`は価格 <= `target_price`なら行を入れて、アラートを`is_active = false`・`triggered_at` = 現在時刻にする。行は`target_id` = アラートのID、`trigger` = `CROSSED`、`title`「USD/JPY が 155.00 を上回りました」/「…を下回りました」、`body`「現在 155.42（アラート: 155.00 以上）」/「…以下）」、`importance` = `HIGH`、`notify_at` = 現在時刻、`scheduled_at`・`country_code`・`display_name`・`speaker_name` = `null`、`lead_minutes` = `null`
   - **`CALENDAR_UPDATE`(v1.27)**：`changed_at`が直近7日(かつ`user_settings.updated_at`以降)の`event_schedule_changes`のうち、イベントが上の抽出ルールの通知設定(種類ごとのオンオフ・重要度・通貨ペア・プランの上限、指標は`EXACT`のみ)を満たすもの。`lead_minutes`・通知しない時間帯は使わない。行は`target_id` = 変更のID、`trigger` = `change_type`、`title`「日本の消費者物価指数（CPI）の発表日時が変更されました」/「…の発表が中止されました」(指標は国名 + `display_name`、未登録なら正式名。発言は12章の`speaker_name`と同じ「パウエルFRB理事」+「の発言日時が変更されました」/「の発言が中止されました」)、`body`「発表日時 10/16 8:30 → 10/17 8:30（重要度 高）」/ 中止は「10/16 8:30の発表は行われません（重要度 高）」(時刻は`display.timezone`)、`importance` = イベントの重要度、`scheduled_at` = 変更後の日時(中止は変更前)、`notify_at` = `changed_at`。`display_name` / `speaker_name` / `country_code`は`INDICATOR` / `SPEECH`と同じ
2. **期限切れの削除**：呼び出しユーザーの`expires_at <= 現在時刻`の行を消す
3. **返す**：`expires_at > 現在時刻`の行だけを返す

設定を変えても記録済みの行は変わらない。発表時刻が変わったイベントは、記録済みの行の時刻のまま残り、変更は別の`CALENDAR_UPDATE`の行で知らせる(v1.27)。

**テーブル`event_schedule_changes`**(v1.27、`supabase/migrations/20261015000002_event_schedule_changes.sql`)：予定の変更の記録。DBのトリガーが書く(`economic_events`の`release_datetime`・`speech_events`の`statement_datetime`が変わったとき、または`status`が`CANCELLED`になったとき。変更前が`SCHEDULED`のイベントだけ)。

| 列 | 型 | 内容 |
|---|---|---|
| `id` | uuid | 主キー |
| `kind` | text not null | `INDICATOR` / `SPEECH`(CHECK) |
| `target_id` | uuid not null | `economic_events.id` / `speech_events.id`(FKなし。消えたイベントの変更は使わない) |
| `change_type` | text not null | `RESCHEDULED` / `CANCELLED`(CHECK) |
| `old_datetime` | timestamptz not null | 変更前の日時 |
| `new_datetime` | timestamptz | 変更後の日時(`CANCELLED`は`null`) |
| `changed_at` | timestamptz not null | 既定`now()` |

- RLS：`economic_events`と同じ共有データ(認証済みならSELECT可、書き込みはトリガーのみ)
- 7日を過ぎた行は日次ジョブ`npm run jobs:cleanup-notifications`が消す

**テーブル`notification_inbox`**(`supabase/migrations/20261013000002_notification_inbox.sql`)：

| 列 | 型 | 内容 |
|---|---|---|
| `id` | uuid | 主キー(`gen_random_uuid()`) |
| `user_id` | uuid not null | `profiles(id)`、`on delete cascade` |
| `kind` | text not null | `INDICATOR` / `SPEECH` / `RATE_ALERT` / `CALENDAR_UPDATE` / `SYSTEM`(CHECK) |
| `target_id` | text not null | イベントIDなど |
| `trigger` | text not null | `LEAD_5` / `AT_RELEASE` など |
| `title` | text not null | 見出し |
| `body` | text | 本文 |
| `display_name` / `speaker_name` / `country_code` / `importance` | text | 24.6節の同名の項目 |
| `scheduled_at` | timestamptz | 発表・発言の時刻 |
| `notify_at` | timestamptz not null | 通知の時刻 |
| `read_at` | timestamptz | 既読にした時刻(未読は`null`) |
| `expires_at` | timestamptz not null | `notify_at` + 保存期間 |
| `created_at` | timestamptz | 既定`now()` |

- 一意制約`(user_id, kind, target_id, trigger)`、インデックス`(user_id, expires_at)`と`(expires_at)`
- RLS：本人は自分の行だけSELECT可。書き込みはBackend(service_role)だけ(`user_settings`と同じ形)
- 期限切れの削除(全員分)：SQL関数`delete_expired_notification_inbox()`(削除件数を返す。service_roleのみ実行可)を、日次ジョブ`npm run jobs:cleanup-notifications`(`src/jobs/cleanupNotifications.ts`、ビルド後は`node dist/jobs/cleanupNotifications.js`)がcronから呼ぶ。成功で終了コード0、失敗で1

## 24.10 POST /api/v1/notifications/{id}/read(v1.23で追加)

通知一覧の1件を既読にする(行を開いたとき)。Authentication Required / Entitlementなし。Request bodyなし。

Response：

```json
{ "id": "6f1c0a3e-2d4b-4c1a-9e7f-3b2a1c0d9e8f", "read_at": "2026-10-15T23:40:12Z" }
```

- 何度呼んでもよい。既読の行は最初の`read_at`のまま返す
- 他のユーザーの行・存在しない行・期限切れの行は`404 NOT_FOUND`。`id`がUUIDでなければ`422 VALIDATION_ERROR`

## 24.11 POST /api/v1/notifications/read-all(v1.23で追加)

呼び出しユーザーの期限切れでない未読をすべて既読にする(「すべて既読」)。Authentication Required / Entitlementなし。Request bodyなし。

Response：

```json
{ "updated": 2 }
```

- `updated`：既読にした件数(未読が無ければ0)。他のユーザーの行は変えない

## 24.12 GET /api/v1/rate-alerts(v1.27で追加)

呼び出しユーザーのレートアラート(通貨ペアの価格が決めた値を上回った・下回ったら通知一覧に入れる。notification-inbox-spec.md 7章)。Authentication Required / Entitlementなし。

Response：

```json
{
  "items": [
    {
      "id": "abababab-abab-abab-abab-000000000001",
      "fx_pair_id": "20000000-0000-0000-0000-000000000001",
      "symbol": "USDJPY",
      "direction": "ABOVE",
      "target_price": 156,
      "is_active": true,
      "triggered_at": null,
      "created_at": "2026-10-13T06:00:00Z"
    }
  ],
  "limit": { "max_for_plan": 1, "pro_max": 10 }
}
```

- `items`：通知済み(`is_active = false`)も含め、作った順(古い順)。Paginationなし
- `symbol`：`fx_pairs.symbol`(`/fx-pairs`と同じ`USDJPY`形式)
- `direction`：`ABOVE`(価格 >= `target_price`で通知) / `BELOW`(価格 <= `target_price`で通知)
- `target_price`：number
- `is_active`：まだ通知していない。通知すると`false`になり、`triggered_at`に通知した時刻が入る(1回だけ通知する)
- `triggered_at` / `created_at`：秒精度のUTC(`Z`)
- `limit.max_for_plan`：今のプランで持てる有効なアラートの数(FREE 1・PRO 10、28.1節)。`limit.pro_max`：PROの数

**価格と判定**：価格は`fx_prices`の最新の行(`timestamp`が最も新しい行、時間足は問わない)の`close`で、`GET /home`の`major_fx`の`price`と同じ。価格の無い通貨ペアは通知しない。判定は`GET /notifications`(本人の分、24.9節)と、ジョブ`npm run jobs:evaluate-rate-alerts`(全員分。`src/jobs/evaluateRateAlerts.ts`、ビルド後は`node dist/jobs/evaluateRateAlerts.js`。価格の取り込みのたびにcronで動かす。成功で終了コード0、失敗で1)が行う。どちらも`push = false`のユーザーは判定しない(アラートは有効なまま)。有効なアラートがプランの上限より多いユーザー(PROからFREEに戻った人)は、古い順に上限の件数だけ判定する。

**テーブル`rate_alerts`**(`supabase/migrations/20261015000001_rate_alerts.sql`)：

| 列 | 型 | 内容 |
|---|---|---|
| `id` | uuid | 主キー |
| `user_id` | uuid not null | `profiles(id)`、`on delete cascade` |
| `fx_pair_id` | uuid not null | `fx_pairs(id)`、`on delete cascade` |
| `direction` | text not null | `ABOVE` / `BELOW`(CHECK) |
| `target_price` | numeric(12, 6) not null | 0より大きい(CHECK) |
| `is_active` | boolean not null | 既定`true` |
| `triggered_at` | timestamptz | 通知した時刻(未通知は`null`)。通知済みは`is_active = false`(CHECK) |
| `created_at` / `updated_at` | timestamptz not null | 既定`now()` |

- RLS：本人は自分の行だけSELECT可。書き込みはBackend(service_role)だけ(`user_settings`と同じ形)

## 24.13 POST /api/v1/rate-alerts(v1.27で追加)

レートアラートを作る。Authentication Required / Entitlementなし。

Request：

```json
{ "fx_pair_id": "20000000-0000-0000-0000-000000000001", "direction": "ABOVE", "target_price": 156.0 }
```

Response：`201`で、作った1件(24.12節の`items`の1件と同じ形。`is_active: true`、`triggered_at: null`)

- `fx_pair_id`がUUIDでない・有効な通貨ペアでない、`direction`が`ABOVE` / `BELOW`以外、`target_price`が0以下・1,000,000以上・数値でない：`422 VALIDATION_ERROR`
- 有効なアラートがすでにプランの上限(FREE 1件・PRO 10件)ある：FREEは`403 PLAN_LIMIT_EXCEEDED`(`required_plan: "PRO"`)、PROは`422 VALIDATION_ERROR`(4章・28.1節)。通知済みのアラートは数えない
- 判定はValidation(`422`)の後にプランの上限(`403`)

## 24.14 DELETE /api/v1/rate-alerts/{id}(v1.27で追加)

レートアラートを消す(通知済みも消せる)。Authentication Required / Entitlementなし。

Response：`204`(Bodyなし)

- 他のユーザーのアラート・存在しないアラートは`404 NOT_FOUND`。`id`がUUIDでなければ`422 VALIDATION_ERROR`
- 記録済みの通知一覧の`RATE_ALERT`の行は消えない

---

# 25. Subscription API

## GET /api/v1/subscription

現在のSubscription状態を取得する。

Response：plan / status / started_at / expires_at / product_id

`product_id`(v1.8で追加)：購読中のApp Store商品(25.2節の月額・年額)。SCR-017で「月額 / 年額」と価格を出すのに使う。FREEは`null`。

Plan：FREE / PRO

Status：ACTIVE / CANCELED / EXPIRED / TRIAL

有効な(ACTIVE / TRIAL、または期限内のCANCELED)行がない場合は`plan: FREE`、他項目`null`を返す(404にはしない)。

## 25.1 POST /api/v1/subscription/verify(v1.4で追加)

StoreKit 2で購入・復元した購読をBackendで検証し、保存する(SCR-019、HQ確定 2026-10-02)。

処理の流れ：

1. iOSはStoreKit 2で購入する。購入時の`appAccountToken`にSupabaseのuser idを設定する
2. iOSは`Transaction.jwsRepresentation`(と取得できれば`RenewalInfo.jwsRepresentation`)をBackendへ送る
3. BackendがAppleの署名を検証する(下記)
4. 検証済みの購読状態を`subscriptions`へ保存し、PRO Entitlementを同期する(1トランザクション)
5. iOSは本APIまたは`GET /subscription` / `GET /entitlements`の結果でPro機能の可否を判断する(StoreKitの端末上の状態は使わない)

Request：

```json
{
  "signed_transaction": "<JWS>",
  "signed_renewal_info": "<JWS, 任意>"
}
```

Response：`GET /subscription`と同じ形(plan / status / started_at / expires_at / product_id)。`product_id`はv1.11で追加。

署名検証(オフライン、Apple App Store Server Libraryと同等)：

- JWSヘッダー`alg = ES256`、`x5c`の証明書チェーンが**Backendに固定したApple Root CA - G3**に連なること(`x5c`内のRootは信用しない)
- 中間証明書・リーフ証明書にAppleのマーカー拡張(1.2.840.113635.100.6.2.1 / 1.2.840.113635.100.6.11.1)があること
- リーフの公開鍵で署名が検証できること、`signedDate`時点で各証明書が有効であること

Payload検証：

- `bundleId`が本アプリ、`type = Auto-Renewable Subscription`、`productId`がPro商品(25.2節)であること → 違反は`422`
- `appAccountToken`がリクエストユーザーのidと一致すること → 違反は`403`(他人の購入の流用を防ぐ)
- 同じ購読(`originalTransactionId`)が別ユーザーに紐付いている場合 → `409 CONFLICT`

状態の決定(26章)：取消(`revocationDate`あり)または`expiresDate`経過 → `EXPIRED`、自動更新OFF → `CANCELED`、無料トライアルの導入オファー → `TRIAL`、それ以外 → `ACTIVE`。

**APIキー・秘密鍵はiOSアプリに含めない**。本APIはAppleの公開証明書のみで検証するため、App Store Connectの鍵も不要。

MVP対象外(HQ確定)：App Store Server APIによる照会、App Store Server Notifications、OCSPによる証明書失効確認。将来、Notificationsの`signedPayload`も同じ署名検証と保存処理(`apply_app_store_subscription`)を再利用できる構造にしてある(自動更新状態・解約・更新失敗・返金の追跡)。

## 25.2 Pro商品(v1.4で追加)

自動更新サブスクリプション。Subscription Group：`FX Event Analyzer Pro`(月額・年額は同一Group内の選択肢)。App Store Connectへの商品登録はHQが行う。

| 商品 | Product ID | 価格 |
|---|---|---|
| 月額 | `com.fumaono.fxeventanalyzer.pro.monthly` | ¥980/月 |
| 年額 | `com.fumaono.fxeventanalyzer.pro.yearly` | ¥9,800/年 |

---

# 26. Subscription Status Rule

CANCELEDは、「ユーザーが継続をキャンセルした状態」を表す。CANCELEDになってもexpires_atまでは有効なEntitlementを維持できる。EXPIREDになった時点で有効なPRO Entitlementを失う。TRIALは試用期間中の状態。

実際のEntitlement判定はSubscription statusだけではなく、EntitlementをSource of TruthとしてBackendで確認する。

---

# 27. Entitlement API

## GET /api/v1/entitlements

現在ユーザーが利用可能なFeatureを取得する。

Query(v1.15)：`timezone`(任意。IANA名。既定`UTC`。解決できない名前は`422 VALIDATION_ERROR`)。`limits`の日時を計算するタイムゾーン。

Response(v1.15で`plan`・`limits`を追加。`features`は変更なし)：

```json
{
  "features": ["VIEW_BASIC_EVENT", "VIEW_HISTORICAL", "VIEW_MARKET_REACTION"],
  "plan": "FREE",
  "limits": {
    "calendar_earliest_from": "2026-08-31T15:00:00Z",
    "calendar_latest_to": "2027-12-31T15:00:00Z",
    "favorites_max": 3,
    "notification_importances": ["HIGH"],
    "notification_fx_pairs_max": 1,
    "history_events_max": 3,
    "past_releases_max": 3
  },
  "price_features_enabled": false,
  "purchases_enabled": false,
  "technical_analysis_enabled": false,
  "event_reaction_analysis_enabled": false
}
```

(例は`timezone=Asia/Tokyo`、2026-10-08に呼んだ場合)

- `features`：ユーザーが使えるfeature_code(28章「Entitlementの決め方」)。アルファベット順(v1.30)
- `plan`：`FREE` / `PRO`。判定は28.1節
- `limits`：28.1節の表の値。`calendar_earliest_from` / `calendar_latest_to`はUTCの秒精度(`Z`、小数秒なし)で、`GET /calendar`(14.6節)の`from`の下限(含む)と`to`の上限
- `favorites_max` / `notification_fx_pairs_max`：`null` = 上限なし
- `past_releases_max`(v1.33)：指標ごとに値を見られる過去の発表の回数(28.2節)。FREE `3`、PRO `null` = 上限なし
- `notification_importances`：通知に使える重要度(`HIGH`, `MEDIUM`, `LOW`の順)
- サーバー全体の機能の可否を示す最上位のbool(いずれもプランや`features`とは別。`src/routes/entitlements.ts`):
  - `price_features_enabled`：`PRICE_FEATURES_ENABLED`。`false`の間、価格由来の情報を返さない
  - `purchases_enabled`：`PURCHASES_ENABLED`(既定`false`)。購入導線の表示の可否だけで、APIの挙動は変えない
  - `technical_analysis_enabled`(v1.55)：`TECHNICAL_ANALYSIS_ENABLED`と`PRICE_FEATURES_ENABLED`が両方`true`で、データ源の権利の台帳が確認済みのときだけ`true`(= `GET /fx-pairs/{fx_pair_id}/technical`が200を返せる)。既定`false`
  - `event_reaction_analysis_enabled`(v1.56)：`PRICE_FEATURES_ENABLED`が`true`で、台帳が`eventReactionAnalysis`を確認済みのときだけ`true`(= `GET /events/{event_id}/reaction-analysis`が権利ゲートまで通る。14.12節)。既定`false`。`VIEW_ADVANCED_STATS`の有無とは別(それは応答の`available`)

MVP：VIEW_BASIC_EVENT / VIEW_HISTORICAL / VIEW_MARKET_REACTION / VIEW_ADVANCED_STATS

将来：AI_ANALYSIS / SPEECH_ANALYSIS / ALERT

EntitlementはPlan名ではなくFeature単位で管理する。

`GET /entitlements`の`features`・27.1節の判定・28.1節のプランの判定は、すべて28章「Entitlementの決め方」(v1.30)の同じ機能の集合を使う。

## 27.1 Endpoint × feature_code対応表(v1.2で確定、B-1・A-1)

Backend側の各Endpointが要求するEntitlementを以下の通り確定する。満たさない場合`403 FEATURE_NOT_ENTITLED`を返す。

| 対象 | Endpoint | 必要なfeature_code |
|---|---|---|
| Event Detail | `GET /events/{id}` | `VIEW_BASIC_EVENT` |
| **Event Revision(v1.2で追加)** | `GET /events/{id}/revisions` | **Authentication Required / Entitlementなし** |
| Historical Comparison(Basic Statistics) | `GET /indicators/{id}/comparison`の`stats` | `VIEW_HISTORICAL` |
| Historical Comparison(Advanced Statistics) | `GET /indicators/{id}/comparison`の`advanced_statistics` | `VIEW_ADVANCED_STATS`(21.3節参照。403にはせず`available:false`で表現) |
| Market Reaction | `GET /events/{id}/reaction`、`GET /events/{id}/reaction/chart` | `VIEW_MARKET_REACTION` |
| Historical Event Detail | `GET /events/{id}/history` | `VIEW_HISTORICAL` |
| 要人発言(v1.6で追加) | `GET /speeches`、`GET /speeches/{id}` | `VIEW_BASIC_EVENT` |
| 要人発言の値動き(v1.28で追加) | `GET /speeches/{id}/reaction`、`GET /speeches/{id}/reaction/chart` | `VIEW_MARKET_REACTION` |
| 要人ごとの過去比較(v1.28で追加) | `GET /speakers/{speaker_id}/comparison` | `VIEW_HISTORICAL`(件数はプランの`history_events_max`、28.1節) |
| イベント値動き分析(v1.56で追加) | `GET /events/{event_id}/reaction-analysis` | `VIEW_BASIC_EVENT`(`VIEW_ADVANCED_STATS`が無ければ403にせず`available:false`。14.12節。台帳の権利ゲートが先) |
| 経済カレンダー(v1.14で追加) | `GET /calendar` | `VIEW_BASIC_EVENT` |
| 通知予約対象(v1.6で追加) | `GET /notifications/upcoming` | `VIEW_BASIC_EVENT` |
| 通知一覧(v1.23で追加) | `GET /notifications` | `VIEW_BASIC_EVENT` |
| 通知の既読(v1.23で追加) | `POST /notifications/{id}/read`、`POST /notifications/read-all` | **Authentication Required / Entitlementなし** |
| 要人の写真(v1.25で追加) | `GET /speaker-photos/{file}` | **認証なし / Entitlementなし**(14.7節) |
| レートアラート(v1.27で追加) | `GET /rate-alerts`、`POST /rate-alerts`、`DELETE /rate-alerts/{id}` | **Authentication Required / Entitlementなし**(件数はプランの上限、28.1節) |
| お問い合わせ(v1.10で追加) | `POST /support/requests`、`GET /support/requests` | **Authentication Required / Entitlementなし** |

Home / Indicators / Indicator Detail / FX Pairs(v1.6) / Search / Account / Settings / Subscription / Entitlement APIは、認証済みであれば全ユーザーがアクセス可能とし、特定feature_codeを要求しない。

**過去の発表の制限(v1.33、28.2節)**: `GET /events/{id}/revisions`・`GET /events/{id}/history`・`GET /events/{id}/reaction`・`GET /events/{id}/reaction/chart`は、上の表のfeature_codeの確認に加えて、親の発表がロックされていれば`403 PLAN_LIMIT_EXCEEDED`(`required_plan: "PRO"`)を返す。

**Event Revision APIについて(HQ確定、v1.2)**: `GET /events/{id}/revisions`はMVPではEntitlement制限を設けない。認証済みユーザーであれば取得可能とする。理由: Revisionは課金対象となる高度分析そのものではなく、イベントデータの履歴・事実情報であるため。

**Advanced Statisticsについて(HQ確定、v1.2)**: `GET /indicators/{id}/comparison`自体を403にするのではなく、`VIEW_HISTORICAL`を持つユーザーには常に`stats`(Basic Statistics)を返し、`advanced_statistics`は`VIEW_ADVANCED_STATS`の有無に応じて`available`/`required_entitlement`/`data`の3フィールドで利用可否を明示する(21.3節参照)。

---

# 28. MVP Entitlement

現在のMVP設計：

FREE：VIEW_BASIC_EVENT / VIEW_HISTORICAL / VIEW_MARKET_REACTION

PRO：VIEW_BASIC_EVENT / VIEW_HISTORICAL / VIEW_MARKET_REACTION / VIEW_ADVANCED_STATS

**Entitlementの決め方(v1.30、HQ指示 2026-10-16)**: FREEの機能はユーザーごとの行を作らず、全ユーザーが持つ機能の表`default_entitlements`(db-design.md 3.3.1節。値は`VIEW_BASIC_EVENT` / `VIEW_HISTORICAL` / `VIEW_MARKET_REACTION`)で与える。ユーザーが使える機能は次の2つを合わせたもの。

1. そのユーザーの`entitlements`の行のうち、有効な(`enabled = true`かつ期限内の)もの
2. `default_entitlements`の機能のうち、そのユーザーの`entitlements`に同じfeature_codeの行が**無い**もの

同じfeature_codeの`entitlements`の行があれば、有効・無効(`enabled = false`)・期限切れのどれでも、その行が既定より優先する。運用でユーザーごとに既定の機能を止めるときは、`enabled = false`の行を入れる。コードにはFREE/PROの名前も既定の機能の一覧も持たない(どの機能を既定にするかは`default_entitlements`のデータで決める)。登録したばかりのユーザー(`entitlements`の行が無い)はFREEの機能をすべて使え、プランは`FREE`。

~~ただし価格・正式な課金条件はBeta前に最終決定する。実際のStoreKit購入・更新・キャンセル・Receipt検証はBeta時期に実装する。~~ (v1.4で確定: 価格・商品は25.2節、購入検証は25.1節)

PRO Entitlementの付与(v1.4): `POST /subscription/verify`の保存時に、FREEとの差分である`VIEW_ADVANCED_STATS`の`entitlements`行を、購読が有効(ACTIVE / TRIAL / 期限内CANCELED)なら`enabled = true`・`expires_at = 購読のexpires_at`、EXPIREDなら`enabled = false`で更新する。

重要：課金制御をiOS側だけに依存しない。Backend側でもEntitlementを確認する(27.1節)。

## 28.1 プラン別の利用上限(v1.15で追加、HQ決定 2026-10-08)

プランの判定：有効な(`enabled = true`かつ期限内の)`VIEW_ADVANCED_STATS`を持つユーザー(28章「Entitlementの決め方」の機能の集合に含まれるユーザー)が`PRO`、それ以外の認証済みユーザーが`FREE`。`VIEW_ADVANCED_STATS`は`POST /subscription/verify`が購読の状態に合わせて付け外しする(上記)。プラン名をDBに保存する列は追加しない。

| 上限 | FREE | PRO | 使うAPI |
|---|---|---|---|
| カレンダーの過去(`calendar_earliest_from`) | 先月1日 00:00から | 5年前の1月1日 00:00から | `GET /calendar`(14.6節) |
| カレンダーの未来(`calendar_latest_to`) | 2年後の1月1日 00:00まで(= 来年末まで) | 同左 | `GET /calendar`(14.6節) |
| お気に入りの件数(`favorites_max`) | 3件 | 上限なし(`null`) | なし(お気に入りは端末内に保存。Backendは上限の値を返すだけ) |
| 通知の重要度(`notification_importances`) | `HIGH`のみ | `HIGH` / `MEDIUM` / `LOW` | `PATCH /settings`(24.5節)、`GET /notifications/upcoming`(24.6節) |
| 通知の通貨ペア(`notification_fx_pairs_max`) | 1件(`null` = すべての通貨ペアは不可。保存済みの`null`は`USDJPY`として扱う) | 上限なし(`null`) | `PATCH /settings`(24.5節)、`GET /notifications/upcoming`(24.6節) |
| 過去イベント比較の発表回(`history_events_max`) | 直近3回(v1.37。それまでは5回) | 直近20回 | `GET /indicators/{id}/comparison`(21章)、`GET /speakers/{speaker_id}/comparison`(14.10節、v1.28。要人の発言済みの発言の件数) |
| 値を見られる過去の発表(`past_releases_max`、v1.33) | 指標ごとに直近3回 | 上限なし(`null`) | `GET /indicators/{id}/events`(13.3節)、`GET /home`(12章)、`GET /events/{id}`(14.1節)と、その子の`/revisions`・`/history`・`/reaction`・`/reaction/chart`(28.2節) |
| 有効なレートアラート(`rate_alerts_max`、v1.27) | 1件 | 10件 | `POST /rate-alerts`(24.13節)、`GET /rate-alerts`の`limit`(24.12節)。`GET /entitlements`の`limits`には含めない |

- カレンダーの日時は、Requestの`timezone`(既定`UTC`)の現地時刻で計算する(「先月」「今年」もそのタイムゾーンで決める)
- 上限の値はBackendの`src/domain/planLimits.ts`だけで定義する。iOSは`GET /entitlements`の`limits`で受け取り、端末に値を持たない
- 上限を超える操作は`403 PLAN_LIMIT_EXCEEDED`(`required_plan`付き、4章)。どのプランでも許されない値は`422 VALIDATION_ERROR`

## 28.2 過去の発表の制限(v1.33で追加、HQ判断 2026-10-21/22)

- **FREE**：指標ごとに、発表済み(`status = RELEASED`)のイベントを`release_datetime`の新しい順(同時刻は`id`の昇順)に並べ、先頭の`past_releases_max`回(3回)だけ値を見られる。それより古い`RELEASED`の発表は「ロック」
- **PRO**：ロックしない(Paginationなどの上限も従来どおり)
- `SCHEDULED`・`CANCELLED`のイベントは数えず、ロックもしない
- ロックされた発表：値(`forecast`・`actual`・`previous`・`surprise`・`surprise_direction`)と、その分析(解説・改定の有無・値動き)を`null`にし、`locked: true`・`required_plan: "PRO"`を付ける。日時・`status`・`data_status`・指標の情報・`source`はそのまま。ロックされていない行は`locked: false`・`required_plan: null`
- **前回を隠す発表(v1.33、HQ指示 2026-10-22)**：発表の`previous`は、ひとつ前の発表の結果(またはその改定値)。そこで、見られる発表のうち、ひとつ前の`RELEASED`の発表がロックされているもの(= 指標ごとに直近`past_releases_max`回目で、それより古い`RELEASED`があるもの)は、`previous`を`null`にし、`previous_locked: true`を付ける。あわせて、その発表の解説(`explanation`。前回値を書いていることがある)を`null`にし、改定(`GET /events/{id}/revisions`・`revision_status`)から`PREVIOUS`の改定を除く(`ACTUAL`の改定は返す)。`actual`・`forecast`・`surprise`・`surprise_direction`・値動きはそのまま(`surprise`は予想と結果から計算し、前回は使わない)。行そのものはロックしない(`locked: false`・`required_plan: null`)。対象は一覧(13.3節)・ホーム(12章)・詳細(14.1節の`event`)・`GET /events/{id}/history`(20章の`event`)・改定(16.1節)・過去イベント比較の行(21章)。それ以外の行・PROはすべて`previous_locked: false`。発表が`past_releases_max`回以下しか無い指標では隠さない(前回値にあたる発表がDBに無いため)
- **副指標(前月比など、v1.36、HQ指示 2026-10-26)**：ロックされた発表では`secondary_forecast`・`secondary_actual`・`secondary_previous`も`null`。前回を隠す発表では`secondary_previous`も`null`(ひとつ前の、ロックされた発表の副指標の実績にあたるため)。`secondary_value_kind`は値の種類だけなので残す。`GET /events/{id}`・`/history`の`snapshot`と、`GET /indicators/{id}/comparison`の`events[]`が対象。アプリの表示も、前月比の段・列を鍵の印にする
- 対象：`GET /indicators/{id}/events`(13.3節)・`GET /home`(12章。過去の日付で表示される`RELEASED`のイベント)・`GET /events/{id}`(14.1節。403にはしない)・`GET /indicators/{id}/comparison`(21章。行は件数の設定どおり返し、ロックされた行の値を隠し、統計はロックされていない行だけで計算する。v1.33)
- 子のAPI：`GET /events/{id}/revisions`・`/history`・`/reaction`・`/reaction/chart`は、親の発表がロックされていれば`403 PLAN_LIMIT_EXCEEDED`(`required_plan: "PRO"`)
- 既知の制約(v1.33)：要人発言は対象外のため、ロックされた発表の近くの要人発言の値動き・チャート(14.8〜14.10節)から、**市場の値動きから発表の影響を推測できる可能性がある**(発表の値は分からない。21章の残課題)
- 対象外(変更なし)：要人発言、`GET /calendar`、`GET /search`、`GET /indicators`・`GET /indicators/{id}`、未発表のイベント、過去イベント比較の件数(21章、FREE 5・PRO 20)
- 上限の値は`src/domain/planLimits.ts`の`past_releases_max`だけで定義し、iOSは`GET /entitlements`の`limits.past_releases_max`と各Responseの`locked`で判断する。どの発表を見られるか・どの発表の前回を隠すかはDB関数`visible_released_event_ids`(db-design.md 6.1節、service_role専用)で計算し、PROのときは呼ばない。すべての経路が`src/authorization/pastReleaseAccess.ts`の同じ判定を使う
- アプリ利用者がSupabaseに直接つないでも値を読めないよう、`economic_events`・`event_snapshots`・`event_revisions`・`event_explanations`・`event_price_reactions`は`anon`・`authenticated`から直接読み書きできない(SELECT・INSERT・UPDATE・DELETE・TRUNCATE・REFERENCES・TRIGGERの権限を取り消し。db-design.md v4.18 6章)。ロックされた発表の前後の足から値動きを計算し直せないよう、`fx_prices`も同じく直接読み書きできない(別のMigration)。Backendはservice_roleで接続するため影響しない

---

# 29. Authentication

認証処理はSupabase Authを利用する。MVPでは独自Auth APIを作らない。Supabase Authで実施：Sign Up / Login / Logout / Password Reset / Token Refresh

Backend APIはSupabase JWTを検証する。

---

# 30. APIと画面の対応

| Screen | API |
|---|---|
| SCR-010 Login(v1.3で追加、L-5) | なし(Supabase Auth SDKを直接利用、Backend API Endpointを使用しない。29章参照) |
| SCR-001 Home | GET /home |
| SCR-002 Indicators | GET /indicators |
| SCR-003 Indicator Detail | GET /indicators/{id} |
| SCR-003 Indicator Events | GET /indicators/{id}/events |
| SCR-003 Related FX Pairs | GET /indicators/{id}/fx-pairs |
| SCR-004 Event Detail | GET /events/{id} |
| SCR-004 Revision履歴 | GET /events/{id}/revisions(v1.1で追加) |
| SCR-005 Movement Detail | GET /events/{id}/reaction |
| SCR-005 Chart | GET /events/{id}/reaction/chart |
| SCR-006 Historical Comparison | GET /indicators/{id}/comparison |
| SCR-007 Historical Event Detail | GET /events/{id}/history |
| SCR-008 Search | GET /search |
| SCR-009 Settings | GET /account |
| SCR-009 Subscription | GET /subscription |
| SCR-009 Entitlements | GET /entitlements |
| SCR-011 Account | GET /account |
| SCR-011 Account Update | PATCH /account |
| SCR-016 通知設定(v1.4で追加、v1.6・v1.7で更新) | GET /settings、PATCH /settings、GET /fx-pairs、GET /notifications/upcoming |
| SCR-019 プラン・購読管理(v1.4で追加) | GET /subscription、POST /subscription/verify |
| SCR-020 表示・地域設定(v1.4で追加) | GET /settings、PATCH /settings |
| SCR-021 チャート設定(v1.4で追加) | GET /settings、PATCH /settings |
| SCR-022〜025 ヘルプ・規約・プライバシー・アプリ情報(v1.4で追加) | なし |
| SCR-026 アカウント削除(v1.4で追加) | DELETE /account |
| SCR-020 ヘルプ・お問い合わせ(v1.10で追加。番号はui-screens.md。上のSCR-022〜025は旧番号) | POST /support/requests、GET /support/requests |
| SCR-010 経済カレンダー(v1.14で追加。番号はui-screens.md。上のSCR-010 Loginは旧番号) | GET /calendar |

---

# 31. APIとDBの責務

APIはDBの内部構造をそのまま公開しない。

DB Entity：EconomicIndicator / EconomicEvent / EventRevision / EventSnapshot / EventExplanation / IndicatorFxPair / FxPair / FxPrice / EventPriceReaction / Profile / Subscription / Entitlement / IngestionLog

APIでは画面・機能単位のDTOを返す。DBの内部カラム・内部ID・監査情報などを必要以上に公開しない。

---

# 32. Data Ingestion APIについて

外部Providerからのデータ取得・保存は、公開Client APIとは分離する。

```
External Provider
↓
Scheduler
↓
Queue
↓
Ingestion Worker
↓
Database
↓
Backend API
↓
iOS
```

MVPでは外部Provider向けのIngestion APIをクライアント公開APIとして設計しない。Worker / Service LayerからDBへ保存する。IngestionLogはClient APIから直接操作しない。

---

# 32.5 みんなの分析: フォローと「おすすめ」「フォロー中」フィード(2026-12-29)

オーナー仕様 ④-2「フォロー」・④-3「おすすめ投稿」「フォロー中のユーザー」。実装は `fx-event-analyzer-backend/src/routes/communityFollows.ts`、`src/routes/communityPosts.ts`、`src/domain/communityFollows.ts`、migration `20261229000001_community_follows.sql`。

## フォロー

`:author_id` は作者の公開 ID(`community_authors.id`。ブロックの `:user_id` と同じ)。どちらも JWT 必須。

| メソッド / パス | 内容 |
|---|---|
| `PUT /api/v1/community/follows/:author_id` | フォローする。冪等。`200 { following: true, follower_count }` |
| `DELETE /api/v1/community/follows/:author_id` | 解除する。冪等。常に可能(機能 OFF・ブロック中でも)。`200 { following: false, follower_count }` |
| `GET /api/v1/community/me/follows` | 自分がフォロー中の作者(新しい順、最大 100)と自分の数。`{ follower_count, following_count, items: [{ id, display_name, followed_at }] }` |

エラー: 自分自身 `422 CANNOT_FOLLOW_SELF` / 存在しない・退会済み(墓標)・ブロックの関係がある(どちらの向きでも)`404` / 停止・永久停止の利用者 `403 ACCOUNT_RESTRICTED`(muted は可。投票と同じ規則) / 機能 OFF `403 FOLLOW_DISABLED` / レート制限 `429 RATE_LIMITED`(`details.reason` = `MINUTE_LIMIT`(10 件/分)・`DAILY_LIMIT`(50 件/24 時間。解除して付け直しても `user_follow_log` が数える)・`FOLLOW_LIMIT`(フォロー中 100 人まで))。

- 規約への同意は要らない(投票と同じ)。許可リスト(ベータ)の制御対象は投稿の作成・編集とコメントの作成だけ(K1-1b)なので、フォローは許可リストの対象外。
- キルスイッチ(write_mode)の対象外(新しい投稿・コメントを作らない)。`communityRouteClasses.ts` で両方 `NOT_STOPPED`。止めたいときは機能フラグで OFF にする。
- ブロックすると双方向のフォローを外す(`PUT /community/blocks/:user_id` の中で `unfollow_user` を両方向に呼ぶ)。ブロック中・ブロックされている間は新しくフォローできない(`follow_user` が 404 を返す)。
- 退会(アカウント削除)では `profiles` の CASCADE で `user_follows` / `user_follow_log` の行が消える。数の集計は退会済み・墓標の作者を返さない。
- テーブル: `user_follows(follower_id, followed_id, created_at)`、`user_follow_log`(追記のみ。レート制限用)。両方 RLS 有効、anon / authenticated の権限なし(service_role のみ)。

## 作者の情報(投稿の `author`)

機能 ON のとき、投稿(一覧・詳細・保存一覧)の `author` に `follower_count` / `following_count` / `followed_by_me` が付く(`follow_author_stats` で 1 回にまとめて取得)。機能 OFF・墓標・退会済みの作者では付かない(アプリは省略可能として読む)。

## 投稿一覧のフィード `GET /api/v1/community/posts?feed=`

`feed` は `latest`(既定。新しい順)/ `following` / `recommended`。`fx_pair_id` / `event_id` / `kind` はどのフィードにも使える。`cursor` は不透明で、返ってきたフィードでだけ有効(別のフィードのものは 422)。

- `following`: フォロー中の作者の投稿だけ(新しい順、通常のカーソル)。ブロックした作者は除く。誰もフォローしていなければ空。`COMMUNITY_FOLLOW_ENABLED=false` のときは `422 FEED_DISABLED`。
- `recommended`: 下の式の順。`COMMUNITY_RECOMMENDED_ENABLED=false` のときは `422 FEED_DISABLED`。

### おすすめの順位の式(個人化なし・説明できる決定的な式)

```
engagement = 1 * like_count + 2 * comment_count + 3 * save_count
score      = engagement * 0.5 ^ (age_hours / 24)        # 半減期 24 時間
```

- 候補: 公開(`published`)で、直近 7 日(168 時間)に作られた投稿の新しい順 200 件。ブロックした作者・保留・制限中・非表示・削除済み・墓標の作者の投稿は含めない。自分の投稿は他と同じに扱う。
- 並び: `score` 降順 → 作成日時の新しい順 → `id` 降順。反応のない投稿も、反応のある投稿の後ろに新しい順で並ぶ。
- ページング: 全ページ合わせて最大 100 件。カーソルは「順位の位置」と「順位を計算した時刻」を持ち、次のページも同じ時刻で採点するので、減衰で並びが入れ替わらない。
- 使うのは各カードに出ている公開の数(いいね・コメント・保存)と作成時刻だけ。閲覧者の履歴・フォロー関係・位置情報などは使わない。

## 機能フラグ(`GET /community/me/access` の `features`)

`follow_enabled`(`COMMUNITY_FOLLOW_ENABLED`)・`recommended_enabled`(`COMMUNITY_RECOMMENDED_ENABLED`)。どちらも既定 ON で、文字列 `false` のときだけ OFF。サーバーでも強制する(上記の 403 / 422)。アプリはこの値でボタンと選択肢を出し分ける。

---

# 32.6 みんなの分析: コメントのいいね・返信・並び替え・注目価格帯・自己紹介(2026-12-31)

オーナーの新しい投稿詳細デザイン用。実装は `src/routes/communityComments.ts`、`src/routes/communityPosts.ts`、`src/domain/communityPosts.ts`、migration `20261231000001_community_comment_likes_replies.sql`。応答は追加のみ(既存のキーは変えない)。アプリは新しいキーを省略可能として読む。

## コメントの形

投稿のコメント一覧・返信一覧・作成の応答は同じ形。

```json
{
  "id": "c1…", "post_id": "p1…", "state": "PUBLISHED", "body": "同意です",
  "author": { "id": "a1…", "handle": null, "display_name": "ユーザーB", "bio": "雇用統計が得意" },
  "is_mine": false,
  "created_at": "2026-12-02T02:00:00Z",
  "parent_comment_id": null,
  "reply_count": 2,
  "like_count": 5,
  "liked_by_me": true
}
```

- `parent_comment_id`: 最上位のコメントは `null`、返信は親(最上位のコメント)の id。
- `reply_count`: **最上位のコメントだけ**(返信には付かない)。閲覧者から見える返信の数(他人の保留・ブロックした作者の返信は数えない。運営が非表示にしたもの・本人が削除したものは枠(frame)として一覧に出るので数える)。
- `like_count` / `liked_by_me`: `COMMUNITY_COMMENT_LIKES_ENABLED` が ON のときだけ(OFF では両方とも出ない)。
- 枠(frame。`MODERATED` / `UNDER_REVIEW` / `DELETED_BY_AUTHOR`)は従来どおり `{ id, state, created_at }` だけ。返信の枠には `parent_comment_id`、返信のある最上位の枠には `reply_count`(1 以上のとき)が付く。いいねのキーは付かない。親が削除・非表示でも返信は `GET /community/comments/{id}/replies` で辿れる。
- 作成(201 / 保留 202)の応答も同じ形(`reply_count: 0` は最上位の作成のとき、`like_count: 0` / `liked_by_me: false`)。

## 返信(1 階層)の形

- **投稿のコメント一覧 `GET /community/posts/{id}/comments` は最上位のコメントだけ**を返す(返信は含まない)。各コメントの `reply_count` で返信の有無が分かる。
- **返信は `GET /community/comments/{id}/replies?cursor=&limit=`**(`{id}` = 親の最上位コメント)。古い順。応答は `{ items: [コメント], next_cursor }`(`limit` 既定 10・最大 20、`sort` は受け付けない=422)。返信の `parent_comment_id` は `{id}`。ブロックした作者・他人の保留の返信は含めない。親が見えない(親や投稿が見えない・親の作者をブロックした・他人の保留)ときは 404。
- **返信の作成**は `POST /community/posts/{id}/comments` に `parent_comment_id`(uuid)を付ける。親は「同じ投稿の公開中の最上位のコメント」。`community_insert_comment` をそのまま使うので、レート制限・`comment_count`(返信も 1 件に数える)・内容フィルタ・保留・キルスイッチ(`comment.create`)は通常のコメントと同じ。
  - 親が無い・親の作者をブロックした・親の作者にブロックされた: `404`(ブロックは知らせない)。
  - 別の投稿の親・公開中でない親: `422 VALIDATION_ERROR`、`error.reason = INVALID_PARENT_COMMENT`。親が返信: `422`、`error.reason = PARENT_IS_REPLY`。`parent_comment_id` が uuid でない: `422`。
- 返信の作成と親の記録は 1 つの SQL 関数(`comment_insert_reply`)の中で行う(途中で最上位のコメントとして見えることはない)。

## コメントの並び替え `GET /community/posts/{id}/comments?sort=`

| `sort` | 並び |
|---|---|
| (なし) | 古い順(従来どおり。カーソルも従来のもの) |
| `latest` | 新しい順(`created_at` 降順 → `id` 降順) |
| `popular` | `like_count` 降順 → 新しい順 |

- `limit`(既定 10・最大 20)と `cursor` は従来どおり。**カーソルは並び替えごとに別物**で、返ってきた `sort` でだけ有効。別の `sort`(または `sort` なし)で使う・壊れたカーソル・未知の `sort`(`oldest` を含む)は `422`。
- `sort=popular` は `COMMUNITY_COMMENT_LIKES_ENABLED=false` のとき `422`(`reason = SORT_DISABLED`)。`latest` と指定なしは影響を受けない。

## コメントのいいね

| メソッド / パス | 内容 |
|---|---|
| `PUT /api/v1/community/comments/{id}/like` | いいねする。冪等。`200 { liked: true, like_count }` |
| `DELETE /api/v1/community/comments/{id}/like` | 解除する。冪等。コメントがある限り常に可能。`200 { liked: false, like_count }` |

- 投稿のいいねと同じ扱い: JWT 必須・規約への同意と作者行は不要(いいねは利用者に属する)・許可リスト(ベータ)の対象外・キルスイッチの対象外(`communityRouteClasses.ts` で `NOT_STOPPED`)。投稿のいいねと同じく、このルート専用のレート制限はない(全体の API レート制限だけ)。
- PUT の 404: コメントが無い・公開中でない(保留・非表示・削除など)・投稿が見えない・コメントの作者または投稿の作者をブロックした・コメントの作者にブロックされた。DELETE の 404 はコメントが存在しないときだけ。
- `COMMUNITY_COMMENT_LIKES_ENABLED=false`(既定 ON): PUT / DELETE とも `403 FORBIDDEN`(`reason = COMMENT_LIKES_DISABLED`)。コメントから `like_count` / `liked_by_me` が消え、`sort=popular` は 422。`GET /community/me/access` の `features.comment_likes_enabled` で分かる。
- 退会の削除(`community_erase_user`)はコメントのいいねの行を消さない(行は `profiles` の CASCADE で、アカウント削除のときに消える)。

## 注目価格帯 `focus_price_band`

投稿(一覧・詳細・保存一覧・作成・編集の応答)に任意の `focus_price_band` が付く。**値は利用者が入力した価格帯で、市場データではない**(チャート・価格の取得とは無関係)。

```json
"focus_price_band": { "low": "149.5", "high": "150.25" }
```
帯がない投稿は `"focus_price_band": null`。

- 入力(`POST /community/posts` と `PATCH /community/posts/{id}`): `{ "low": "149.500", "high": "150.25" }`。**10 進数の文字列**(数字と小数点だけ。整数部 9 桁以内・**小数 5 桁まで**。指数表記・負数・数値型は 422)。`low < high`。返すときは末尾の 0 を除いた形(`"149.500"` → `"149.5"`、`"150.0"` → `"150"`)。
- 通貨ペアが要る(`fx_pair_id` なしの帯は 422)。ペアごとの妥当な範囲: シンボルが `JPY` で終わるペアは 1〜1000、それ以外は 0.0001〜100000。範囲外は `422`(`reason = FOCUS_BAND_OUT_OF_RANGE`)、順序・形の不正は `422`(`FOCUS_BAND_INVALID`)、編集で投稿にペアがない場合は `FOCUS_BAND_REQUIRES_PAIR`。
- 作成: `POST /community/posts` の本文に `focus_price_band` を付ける(省略・`null` は帯なし)。投稿と帯は 1 つの SQL 関数(`post_insert_with_focus_band`)で同時に作る。予想つきの投稿にも付けられる。
- 編集: `PATCH /community/posts/{id}` に `focus_price_band: {low, high}`(設定・変更)または `null`(削除)。**タイトル・本文の編集と同じ規則**(自分の投稿・公開中か保留・作成から 15 分以内・予想つきは発表前まで。他人の投稿 404、期限切れ 403 `EDIT_WINDOW_EXPIRED`、編集不可 403 `POST_NOT_EDITABLE`)。帯だけの編集も `edited_at` を更新する。`title` / `body` / `focus_price_band` のどれも無い本文は 422。帯の以前の値の履歴(`post_revisions`)は残さない。
- 保存先: 別テーブル `post_focus_bands`(`post_id` 主キー、`low` / `high` は `numeric(14,5)`、CHECK `low > 0` と `low < high`)。投稿の削除(退会の全削除)で CASCADE。

## 作者の自己紹介 `bio`

- 作者オブジェクト(投稿・コメントの `author`、ランキングの行の `author`、作者プロフィールの `author`)と `GET /community/me` / `PUT /community/me` の応答に `bio`(文字列 または `null`)が付く。`community_authors.bio`(既存の列。DB の CHECK は 160 文字以下)を使い、API は **80 文字以下**(コードポイント数)。フォロー中一覧(`GET /community/me/follows`)の `items` には付けない。
- 書き込みは既存の `PUT /community/me` に `bio` を追加: 本文は `display_name` と `bio` の少なくとも一方(`{ "bio": "雇用統計とFOMCが得意です" }` だけでもよい)。前後の空白は除く。**空文字または `null` で削除**。81 文字以上・文字列でない値・未知のキーは 422。`display_name` と同じ内容フィルタ(NG ワード・URL など。ヒットは 422)を通す。名前のなりすまし語のチェック(運営・公式など)は `display_name` だけ。
- `PUT /community/me` は従来どおり `NOT_STOPPED`(キルスイッチの対象外)。

## 機能フラグ

`GET /community/me/access` の `features` に `comment_likes_enabled`(`COMMUNITY_COMMENT_LIKES_ENABLED`。既定 ON、文字列 `false` のときだけ OFF)を追加。サーバーでも強制する(上記の 403 / 422)。

## DB(migration `20261231000001_community_comment_likes_replies.sql`)

- 新しい表: `comment_likes(comment_id, user_id, created_at)`、`comment_replies(comment_id 主キー, parent_comment_id, created_at)`、`post_focus_bands(post_id 主キー, low, high, created_at, updated_at)`。すべて RLS 有効・anon / authenticated の権限なし(service_role だけ)。既存の community の表・列・関数・trigger は変更しない(`bio` は既存の列)。
- 新しい関数(`community_` で始めない): `comment_like_add` / `comment_like_remove` / `comment_like_stats` / `comment_reply_counts` / `comment_list_page` / `comment_insert_reply` / `post_insert_with_focus_band` / `post_edit_focus_band`。すべて service_role だけが実行できる。
- down 検証(`scripts/ci-verify-down.mjs`)は「public の表の総数」「表と列の指紋」「制約の指紋」から新しい 3 つの表を除く(`prediction_gradings`・`user_follows` と同じ扱い)。
- バックエンドをこの migration より先に出しても、注目価格帯の読み取りは「表が無い」エラーを無視して `null` にする(コメントのいいね・返信・並び替えは migration が必要)。

---

# 33. Provider Abstraction

外部データProviderへの依存をAPI内部に直接埋め込まない。Provider Adapterを設ける。

## EconomicDataProvider

getUpcomingEvents() / getHistoricalEvents() / getEventSnapshot()

## FXPriceDataProvider

getPrices() / getIntradayPrices()

将来的にProvider変更・追加が可能な構造とする。Provider固有のResponse形式をiOSへ直接返さない。

(v1.29)実装は `fx-event-analyzer-backend/src/ingestion/`。インターフェースは `EconomicCalendarProvider`(①)・`OfficialStatsProvider`(②、照合用)・`FxPriceProvider`(③⑤)・`SpeechScheduleProvider`(④)。取得元の一覧・利用条件は data-sources.md。

---

# 34. Caching

MVPではRedisを導入しない。基本方針：

### Cache可能

Indicator / FX Pair

### 短時間Cache

Historical Comparison

### 長時間Cacheしない

Home / Released Event / Event Reaction

Market dataは鮮度を優先する。Cacheを利用する場合でも、Data Qualityや最新値の整合性を壊さないこと。

---

# 35. Rate Limit

MVPの初期値として、通常API：60 requests / minute / user、Search：30 requests / minute / user を基準とする。

超過時：HTTP 429

お問い合わせ(`POST /support/requests`、v1.10)：1ユーザーにつき直近1時間で5件まで。超過時は`429 RATE_LIMITED`(24.7節)。

Rate Limit値は将来的に実測値に基づいて調整可能とする。

---

# 36. API Versioning

VersionをURLに含める。`/api/v1`

Breaking Changeが発生する場合は`/api/v2`を作成する。既存v1を破壊的に変更しない。

---

# 37. Security

最低限以下を実施する。

- JWT検証
- Backend Authorization
- Supabase RLS
- Rate Limit
- Request Validation
- SQL Injection対策
- 外部Provider情報の必要以上の露出禁止
- DB内部情報の直接公開禁止
- ユーザー固有データへのアクセス制御
- IDOR対策
- 不正なPagination / Filter値の拒否
- 要人の写真の配信(`GET /speaker-photos/{file}`、v1.25、14.7節)は認証なしだが、ファイル名を`^[a-z0-9-]+\.(jpg|png)$`に限り、`assets/speaker-photos/`の外は読めない
- 外部サービスの秘密情報(`SUPABASE_SERVICE_ROLE_KEY`、`GITHUB_ISSUES_TOKEN`(v1.10)等)はBackendの環境変数だけに置き、iOSアプリ・Response・ログに含めない

ユーザー固有データは必ず認証ユーザー本人のものだけを取得できるようにする。

---

# 38. Future Extension

MVPでは実装しないが、以下を追加できる構造とする。

AI Analysis / Speech Analysis / Alert / Watchlist / Community / Web Analysis Dashboard / Advanced Statistics / 複数Data Provider / Additional FX Pairs / Additional Timeframes

ただし、将来機能をMVP APIに過剰に組み込まない。

---

# 39. MVP Scope

## MUST

Home API / Indicator API / Event API / Event Snapshot / Event Revision(v1.1でAPI化) / Event Explanation / Surprise / Event Reaction / Chart / Historical Event / Historical Comparison / Search / Account / Subscription / Entitlement / Authentication integration / Data Quality / Backend calculation / Provider abstraction

## FUTURE

AI Analysis / Speech Analysis / Alert / Watchlist / Community / Web Dashboard / Advanced notification / StoreKit purchase implementation / Advanced Search / Full Text Search

---

# 40. 非対応

以下は本プロダクトのAPIでは提供しない。

自動売買 / Broker Order / Price Prediction / Trading Signal / 自動投資判断 / Broker Account操作

---

# 41. 設計原則

FX Event AnalyzerのAPI設計では、「予想と結果、その結果による相場の反応を一画面で理解する」というプロダクト価値を最優先する。特に、

```
Economic Event
↓
Forecast
↓
Actual
↓
Surprise
↓
Market Reaction
↓
Historical Comparison
```

という分析フローがAPIによって自然に実現できることを重視する。また、以下を重要原則とする。

1. Release時点の情報をSnapshotで固定する
2. 改定情報はRevisionとして別管理する(v1.1で取得APIを新設)
3. Market ReactionはBackendをSource of Truthとする
4. Missing Dataを0として扱わない
5. iOS側に重要な計算ロジックを分散させない
6. Provider固有仕様をClient APIに露出させない
7. DB構造とAPI DTOを分離する
8. ユーザー固有データはBackend Authorization + RLSで保護する
9. MVPでは必要以上に複雑なMicroservice構成を採用しない
10. 将来のWeb / AI / Subscription拡張を阻害しない
11. **(v1.1で追加)** データが未準備の状態はHTTPエラーではなく200 OK + status fieldで表現する

---

# 42. 実装前レビュー

本API設計は、実装前に以下との整合性レビューを実施する。

```
Requirements
↓
Features
↓
Overview Design
↓
Screen Detailed Design
↓
DB Detailed Design
↓
API Detailed Design
```

レビューでは以下を確認する：APIの網羅性 / APIと画面の整合性 / APIとDBの整合性 / Request・Responseの妥当性 / Error設計 / Data Quality / Snapshot・Revision / Surprise計算 / Market Reaction計算 / Historical Statistics / Search / Authentication / Authorization / RLS / Subscription / Entitlement / Pagination / Rate Limit / Security / Performance / 将来拡張性

レビューで問題が発見された場合、ClaudeがHQ承認なしに仕様変更・実装を行ってはいけない。問題がある場合は「現在の仕様/問題点/影響範囲/修正案/修正理由」の形式で報告する。

API設計確定後に実装へ移行する。

---

# 43. 他ドキュメントへの変更候補(v1.2で新設)

本書の作成にあたり、要件定義書・概要設計書・DB詳細設計書は変更していない。以下は、本書の内容と既存ドキュメントとの間で修正が必要と考えられる箇所を、変更候補として報告するものである。

### 43.1 要件定義書5.2節「event_name」(A-6、**v1.3で解決**)

要件定義書v1.4 5.2節は`event_name`をイベントの必須管理項目として記載していたが、db-design.md(EconomicEvent/EventSnapshot)にはこれに相当するカラムが存在せず、本書23.1節でもEvent検索を`EconomicIndicator.name`/`code`基準とする設計にした。**全設計横断監査(A-6)でHQが正式に反映を指示し、要件定義書v1.5 5.2節を「Indicator基準のEvent管理・検索」に整合するよう修正済み。**

### 43.2 要件定義書9.1節・概要設計書8.1節「timezone」の扱い(**v1.3で解決**)

要件定義書・概要設計書は「DB内部はUTC、表示時にクライアント側でローカル変換」という原則を定めている。本書のHome等一部APIにおける「Requestでtimezoneを明示的に受け取る」運用(6章)は、**全設計横断監査(M-5)でHQが正式に反映を指示し、概要設計書v1.6 8.1節に追記済み。**

### 43.3 db-design.md「Search Index」(B-5、反映済み)

pg_trgm + GIN Indexの追加(23.2節)は、HQ指示に基づき**db-design.md側に既に反映済み**(db-design.md v4.1、本章とは別に実施)。ドキュメント上の追記のみで、DB Migrationは実施していない。

**本章に記載していた事項はすべて解決済みとなった(2026-09-16、全設計横断監査クリーンアップ)。**

---

# 44. 『みんなの分析』ランキング・アプリの分析との比較・答え合わせ(v1.58)

オーナー仕様の未実装分(4 ユーザーランキング、6 AIとユーザーの分析比較、7 イベント終了後の答え合わせ)。認証は他の `/community/*` と同じ(JWT 必須)。**すべて GET**(書き込み経路の分類 `communityRouteClasses.ts` への追加は不要)。どの応答にも価格・pips は出さない。

## 44.1 サーバーのスイッチ(環境変数。リリース不要で切り替え)

| 変数 | 既定 | 効果 |
|---|---|---|
| `COMMUNITY_RANKINGS_ENABLED` | ON(`false` で OFF) | 人気・継続ランキング、作者の得意通貨ペア・イベント |
| `COMMUNITY_COMPARISON_ENABLED` | ON(`false` で OFF) | `GET /community/posts/{id}/comparison` |
| `COMMUNITY_GRADING_ENABLED` | OFF(`true` で ON) | 答え合わせの結果表示・分析精度ランキング。**`COMMUNITY_PREDICTIONS_ENABLED=true` も必要** |
| `COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED` | OFF(`true` で ON) | 精算の定期実行(プロセス内)。DEV のデータベースだけ |

スイッチが OFF、または migration 未適用(関数・表が無い)のときは、**200 + `status: "PREPARING"` + `reason`** を返す(500 にしない・偽のデータを作らない)。`reason` = `FEATURE_OFF` / `PREDICTIONS_OFF` / `GRADING_OFF` / `DATA_NOT_READY` / `PRICE_DATA_NOT_READY`。価格由来の読み取り(アプリ側の見通し・精算)には、さらに `PRICE_FEATURES_ENABLED`(価格権利 L17)が必要。`GET /community/me/access` の `features` は変更しない(古い iOS との互換。新しい画面は各応答の `status` で「準備中」を出す)。

## 44.2 `GET /community/rankings?type=popularity|streak|accuracy&limit=1..50`(既定 popularity・20)

応答: `{ type, status: READY|EMPTY|PREPARING, reason, min_graded, follower_data, items: [{ rank, author: {id, handle, display_name}, is_me, metrics }] }`。ブロックした作者は除く。順位は同点で同順位(1, 2, 2, 4)。

- `popularity` — 人気 = 公開中の投稿の いいね合計 + フォロワー数。`metrics` = `{ score, like_total, follower_count, post_count }`。候補は SQL `ranking_popularity_candidates`(いいね順の上位 300 人)に、フォロワー数を足して並べ替える。**フォロワーの結合点(別ブランチ `claude/fx-follow-r51`)**: view `community_follower_counts(author_id uuid, follower_count int)`(フォローされている作者ごとに 1 行)を読む。この view が無い・読めない間は全員 0 で、`follower_data = "PREPARING"`(ある間は `"AVAILABLE"`)。**このブランチは follows の表を作らない**。フォロー側の migration か、統合時の migration が同名の view を作れば、コードの変更なしで人気ランキングにフォロワーが入る(候補の選び方がいいね順なので、フォロワーが多くいいねが 0 の作者は候補に入らない。統合時に view 側で上位も候補にする拡張が必要なら `listPopularityCandidates` を変える)。
- `streak` — 継続投稿 = 連続した週(日本時間・月曜始まり)の数。今週まだ投稿が無くても、先週まで続いていれば途切れない。`metrics` = `{ current_streak, longest_streak, active_weeks }`(直近 52 週)。連続が 0 の作者は載せない。
- `accuracy` — 分析精度 = 的中 /(的中 + はずれ)。変化なし(DRAW)は分母に入れない。判定済みが `min_graded`(5)件以上の作者だけ載る。`metrics` = `{ hit_rate(%・小数 1 桁), graded, hits, misses, draws }`。**予想 ON かつ答え合わせ ON のときだけ**(それ以外は `PREPARING`)。

## 44.3 `GET /community/authors/{id}/profile`

`{ author, is_me, status, reason, stats: { post_count, follower_count|null, streak }, strengths: { pairs, events }, accuracy: { status: READY|INSUFFICIENT|PREPARING, reason, min_graded, summary } }`。`strengths` = その作者の最近の公開投稿 200 件から数えた上位 3 件(得意通貨ペア・得意イベント。`[{ key, label, post_count }]`)。`accuracy.summary` は `{ hits, misses, draws, graded, hit_rate|null }`(`hit_rate` は判定済み 5 件未満なら null)。制限中(suspended / banned)・ブロック中・存在しない作者は 404。

## 44.4 `GET /community/posts/{id}/comparison`(アプリの分析との比較)

ユーザーの見通し = 予想つき投稿の方向(上昇・下落)と評価の窓。**アプリの分析**(ルールベース。AI ではない。画面のラベルも「アプリの分析」)= 同じ指標の直近 5 回の発表について、同じ通貨ペアが発表の N 分後(N = 予想の窓)に上がった・下がった回数(保存済みの値動き `event_price_reactions` を数えるだけ。`/events/{id}/strategy-analysis` と同じ元データ・同じ標本数)。判定できた発表が 3 回以上で、60% 以上が同じ向きのときだけ方向を述べる。それ以外は方向なし(`MIXED` / `INSUFFICIENT`)。売買の推奨ではない。`market-analysis` API には方向(outlook / bias)が無いので使っていない。

応答: `{ status: READY|PREPARING|NO_USER_OUTLOOK, reason, label: "アプリの分析", note, fx_pair, event, user: { direction, direction_label, window_minutes, grounds }, app: { status: READY|MIXED|INSUFFICIENT, direction|null, samples, up, down, flat, window_minutes, grounds }|null, agreement: MATCH|DIFFER|UNKNOWN, points: [{ key: fx_pair|event|direction, label, user, app, result }], result }`。`points` が「一致する部分・異なる部分」(通貨ペア・イベントは同じ投稿なので常に MATCH、方向は `agreement`)、`user.grounds` / `app.grounds` がそれぞれの根拠。`result` は答え合わせ(44.5)の状態。予想の無い投稿は `NO_USER_OUTLOOK`、価格機能 OFF は `status: PREPARING`・`app: null`・`agreement: UNKNOWN`。公開中でない他人の投稿・ブロックした作者の投稿は 404。

## 44.5 答え合わせ(予想の結果)

- **投稿時点の予想の保存**: 既存の `post_predictions`(方向・通貨ペア・イベント・窓・サーバー時刻 `created_at`)がそのまま保存先で、UPDATE・DELETE は DB の trigger が拒否する(不変)。この変更では `post_predictions` を変更しない。
- **結果**: 表 `prediction_gradings`(1 予想に 1 行・`HIT` / `MISS` / `DRAW`・判定に使った発表時刻 `event_release_at`・`graded_at`)。UPDATE は拒否(不変)。価格・pips は保存しない。RLS 有効・ポリシーなし・anon / authenticated の権限は全て取り消し(service_role だけ)。
- **判定ルール**: 窓(15 / 30 / 60 分)に対応する保存済みの値動き(`event_price_reactions.timeframe` = `15m` / `30m` / `60m`、`data_status = AVAILABLE`、`pips` あり)の符号。UP は pips > 0 で HIT、DOWN は pips < 0 で HIT、反対は MISS、0 は DRAW。**値動きの行が無い・AVAILABLE でない・pips が無いときは何も書かない**(推測しない)。
- **読み取り時の状態**: 結果の行がある → `HIT` / `MISS` / `DRAW`。無く、窓がまだ終わっていない → `PENDING`。無く、窓が終わっている → `UNAVAILABLE`(`message: "判定できません(価格データ準備中)"`)。答え合わせ OFF のときは `PREPARING`。
- **精算ジョブ** `src/services/communitySettlement.ts`: 発表済み(`RELEASED`)・時刻 `EXACT`・窓が終わった予想で、結果の行が無いものを SQL `prediction_ungraded` で取り、`prediction_grade_insert`(`on conflict do nothing`)で書く。**冪等**(2 回流しても結果は変わらない・重複しない)。予想・答え合わせ・価格機能の 3 つのスイッチが全部 ON でなければ `SKIPPED`。価格は取得しない(保存済みの値を読むだけ)。実行方法: `npm run jobs:settle-community-predictions`(一回実行)、またはプロセス内タイマー(`COMMUNITY_SETTLEMENT_SCHEDULER_ENABLED=true`)。どちらも `assertDevTarget`(DEV の Supabase だけ)が先に通らないと動かない。**自動では有効にならない**。

## 44.6 `GET /community/me/history`(過去の分析履歴)

`{ status: READY|PREPARING, reason, min_graded, summary: {hits, misses, draws, graded, hit_rate|null}|null, items: [{ post_id, title, post_status, fx_pair, event_name, release_datetime, direction, direction_label, window_minutes, predicted_at, graded_at|null, result: { status, message } }] }`。自分の予想の新しい順 50 件。答え合わせ OFF の間は `status: PREPARING`・`summary: null`・各 `result.status = "PREPARING"`(予想の一覧は出る)。migration 未適用のときは結果なしで一覧だけ返す。

## 44.7 DB(migration `20261230000001_community_rankings_grading.sql`)

表 `prediction_gradings`、関数(すべて service_role だけ)`ranking_popularity_candidates` / `ranking_active_weeks` / `ranking_accuracy` / `ranking_author_accuracy` / `prediction_ungraded` / `prediction_grade_insert`、trigger 用 `prediction_gradings_reject_update`。関数名は `community_` で始めない(`scripts/ci-verify-down.mjs` が `community_` の関数の数を数えるため)。down 用 SQL は migration の末尾。適用は HQ(DEV)。未適用でも Backend は `PREPARING` を返して動く。`scripts/ci-verify-down.mjs` は、表の総数・既存オブジェクトの指紋から `prediction_gradings` を除くようにした。


# API詳細設計書 v1.4 END

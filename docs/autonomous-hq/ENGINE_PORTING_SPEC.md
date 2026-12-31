# 編集エンジンの移植仕様(Python 参照実装 → iOS / Swift)

最終更新: 2026-12-28(エンジン担当。Q-38 で Python 版との判断の突き合わせ(黄金の入出力と VAECore の `ParityTests`)を足した(§12)。2026-12-24: 基準のコミット: `claude/video-autoedit-q06-sports` の Q-36 時点。Q-36 で、カットの明るさの段差を書き出しで見える範囲の明るさで測るようにし、解析に明るさのます目 `bright_grid` を足した(§1・§7)。Q-35 で、実機の前の画面のレビューで iOS 版が先に変えた 3 つの値(最初のフェードイン・縦の字幕・切り抜きの拡大の上限)を Python 版にもそろえた)

Swift 版(`ios/VAECore`)が Python 版と同じ編集の判断をするための仕様。**数値は Python 版の定数そのもの**で、
変えるときは Python 側で評価(7 セット)してから両方を変える。各項目に Python の関数と、振る舞いを固定している
テスト(`personal-side-projects/video-auto-edit/tests/`)を書いた。Swift のテストは同じ入力・同じ期待値で作ると、ずれに気づける。

- 時刻はすべて秒。解析のフレームは **2 fps**(`analyze.FPS`)。フレーム i の時刻は i / 2
- 「区間」= 完成動画の 1 カット(元の動画の start〜end)。EDL の項目名は Python と同じ(`clip, start, end, dur, score, cat, speech, chapter, faces, ken_burns, exposure_gamma, crop_x, dissolve_out, reason`)
- 端末で使えないもの(CLIP・BudouX・ReazonSpeech)は、§9 に代わりの扱いを書いた

---

## 1. 解析(`vae/highlight/analyze.py`)

| 項目 | 定義 | 定数 |
|---|---|---|
| フレーム | 短辺 360 px に縮小(`SHORT`)、2 fps | `FPS=2.0` |
| 鮮明さ `sharp` | 灰色画像のラプラシアン(3×3、CV_64F)の分散 | — |
| 明るさ `bright` | 灰色画像の平均(0〜255) | — |
| 明るさのます目 `bright_grid`(Q-36) | 灰色画像を縦横 8 等分したます目ごとの平均(小数 1 桁)。上の行から、各行は左から 64 個。境目は k × 長さ // 8。8 画素より小さい画像は全部 `bright`。Swift: `ImageMetrics.brightGrid`・`FrameStats.brightGrid` | `BRIGHT_GRID=8`、`ANALYSIS_VERSION=8` |
| 動き `motion` | 前のフレームとの灰色画像の差の絶対値の平均(最初のフレームは 0) | — |
| 顔 `faces` / `face_area` | YuNet(score 0.7、NMS 0.3、top 50)の数と、顔の面積の合計 ÷ 画像の面積 | — |
| 音 `loud` | 0.5 秒ごとの RMS の dBFS(16 kHz モノラル、下限 1e-6) | — |
| 場面の種類 `cat` | CLIP の文(`CATEGORIES`、種類ごとに最大の類似度)を 100 倍して softmax | — |
| `appeal` | `APPEAL` 文との類似度の最大 − `NEGATIVE` 文との類似度の最大 | — |
| `ground_margin` | `GROUND` 文の類似度の最大 − 場面の種類の文の類似度の最大。`ground = margin > 0` | Q-16/17 |
| `text_margin` | `TEXTCARD` 文で同じ | Q-18 |

**場面(shots)** `shots_from_embeddings`: 隣のフレームとの意味の距離(1 − cos)> 0.18、または(motion > 45 かつ sharp < 150)で区切る。
直前の区切りから 2 フレーム未満なら区切らない。
テスト: `test_sharp_fast_motion_stays_one_shot_but_blurry_whip_pan_splits`

**元の動画の切り替わり(cuts)** `detect_cuts` + `hard_cuts`: ffmpeg の scene > 0.1 の時刻(0.2 秒〜長さ−0.2 秒)。
0.5 秒未満の間隔で続くものをひと続きにし、2 回以下なら最初の時刻を残す。3 回以上(速い動き)は、その範囲で隣のフレームの
cos 類似度の最小が 0.8 未満なら、その位置に最も近い時刻だけを残す(なければ捨てる)。
テスト: `test_camera_swing_is_not_mistaken_for_cuts_but_real_cuts_are_kept`、`test_a_real_cut_inside_fast_motion_is_kept`

## 2. 使えない映像(`planner.frame_unusable`、Owner 承認 Q-03・C-01)

フレームが使えない = 次のどれか:
- bright < 35 または bright > 230
- sharp < 5
- motion > 40 かつ sharp < 150(ぶれた振り回し。**鮮明なら速い動きでも使える**)
- ground かつ sharp < 150(ぼやけた床・ポケットの中。Q-16)

動画ごと: 使えるフレームの割合 < 0.3 なら動画ごと除外(`CLIP_USABLE_MIN`)。全部が除外になるときは、使える割合が最大
(同じなら明るさが 118 に近い → 平均点が高い)の 1 本だけで作り、知らせ「映像がとても暗い・ぶれている動画だけでした。いちばん見られる動画で作りました」を出す。
区間ごと: 区間の中の使えないフレームが 5 割を超える候補は使わない(`SEG_UNUSABLE_MAX`)。
テスト: `test_black_or_shaky_clip_is_dropped_but_others_kept`、`test_when_every_clip_is_unusable_the_best_one_is_used_with_a_warning`、
`test_blurry_footage_of_the_floor_is_unusable_but_sharp_ground_is_kept`、`test_sharp_fast_action_is_not_excluded_but_blurry_shaking_is`

## 3. フレームの点(`planner.frame_scores`)

**全部の動画のフレームをまとめて** z スコアにする(動画どうしを比べるため)。z(x) = (x − 平均) / (標準偏差 + 1e-6)。

```
q = 0.6 * z(log1p(sharp))
if bright < 35 or bright > 230:  q -= 1.5
if motion > 28:  q -= min(2.0, (motion - 28) / 10) * (0.2 if sharp >= 150 else 1.0)
interest = 0.9 * z(appeal) + 0.6 * CAT_WEIGHT[top]          # top = 確率が最大の種類。表に無ければ 0.6
         + Σ boost[k] * cat[k]                              # スタイルの加点(シネマ)
if faces > 0:  interest += 0.4 + min(0.6, face_area * 12) + face_boost
if loud - median(その動画の loud) > 8:  interest += 0.3
interest -= 1.5 * clip((ground_margin - 0.0) / 0.08, 0, 1)   # 地面ばかり(Q-17)
interest -= 1.5 * clip((text_margin - 0.06) / 0.06, 0, 1)    # 題字・ロゴ(Q-18)
score = q + interest
```

`CAT_WEIGHT`: scenery 1.0, night 1.0, sports 1.0, event 0.95, food 0.9, people 0.9, water 0.9, animal 0.9, nature 0.8, city 0.75, transport 0.55, indoor 0.5。
テスト: `test_blurry_shaking_still_scores_lower_than_sharp_action`、`test_sharp_footage_of_only_the_ground_is_not_treated_as_a_highlight`、
`test_a_title_card_is_not_treated_as_a_highlight`、`test_sports_and_event_are_scene_categories_weighted_as_highlights`

## 4. 候補の区間(`planner.candidates`)

1. 場面(shots)を、さらに cuts で区切る(`shot_pieces`)
2. 各ピースで、長さ n フレーム(2 秒〜`cand_max` 秒、既定 5 秒)の移動平均の最大 + 0.15 × 長さ(秒)が最大になる窓を選ぶ(`LEN_BONUS`)。
   選んだ窓の前後の残りが最大長以上なら、残りからも候補を作る(Q-09)
3. 窓に掛かる発話(VAD)を丸ごと含める(含めた長さが 9 秒以下のとき)
4. `trim_to_shot`: cuts をまたぐなら最も長い側だけ。端から 0.2 秒以内の cut は外へ寄せる。cut から 0.12 秒離す(`CUT_MARGIN`)
5. `natural_edges`: 場面の先頭・末尾まで 1.5 秒以内なら先頭・末尾まで使う。話を含むなら前に 0.5 秒、後に 0.4 秒(場面の内側で)
6. `sentence_edges`: 端が文字起こしの文(0.5 秒以上の文)の途中(文の端から 0.2 秒より内側)なら、外へ広げて文を丸ごと(前後 0.15 秒)。
   広げると 12 秒を超える・場面の外に出るなら、内側へ縮めてその文を外す(2 秒未満になるならそのまま)
7. 2 秒未満になったら場面の内側で手前に伸ばす。それでも短ければ捨てる
8. 話の無い止まった画(motion の平均 < 0.5)は中央の 2 秒だけ(`STILL_MAX_SEC`、Q-08)。動いている区間の端の止まった部分は 1 秒まで残す(`STILL_EDGE_SEC`、Q-13)
9. 候補の score = 区間のフレームの点の平均。emb = CLIP の平均(正規化)

テスト: `test_long_shot_gives_several_candidates`、`test_candidates_do_not_cross_source_cuts_and_short_pieces_are_dropped`、
`test_sentence_edges_extend_a_cut_sentence_to_its_ends`、`test_sentence_edges_drop_the_sentence_when_the_shot_ends_inside_it`、
`test_a_still_image_without_talk_is_kept_short`、`test_frozen_tail_of_moving_footage_is_not_used`、`test_natural_edges_start_at_shot_start_and_leave_lead_in`

## 5. 構成(`planner.plan`)

順番どおりに行う。

1. 使えない動画・区間を外す(§2)
2. score < −0.8 の候補を外す。ただし**各動画の最良の候補**は、欠陥(motion > 40 かつ sharp < 150、または sharp < 5)が無ければ残す
3. 重複: score の高い順に、emb の cos > 0.93(会話どうしは除く)なら低い方を捨てる。同じ動画で時間が短い方の 3 割を超えて重なるものも捨てる
4. スタイルの `max_cut`(SNS 3 秒)を超える会話なしの区間は、点の最も高い部分を残して縮める(`_trim_to_best`)
5. 目標の長さ = clip(a + b × 残った候補の合計秒, 下限, 上限)(スタイルの `target`。§6)
6. **すべての使える動画から 1 区間**(その動画の最良)。その区間の score < 0.3(`WEAK_REP`)で会話なしなら `weak_sec`(既定 3 秒)に縮める(Q-15)
7. 目標に達するまで MMR で足す: 0.75 × score − 0.25 × 3 × (選んだ区間との cos の最大)。足すのは score ≥ `fill_min`(既定 0.0)のもの。
   ただし合計が 8 秒未満のうちは下限なし。合計が目標の 0.85 以上なら、足した後に 1.15 倍を超えるものは足さない
8. 4b(Q-12/C-03): 残りの候補を score の高い順に(score < `fill_min` になったら終わり)、区間数が上限(手順 10 の式)未満で、選んだ区間との cos ≤ 0.93 なら、
   足すと目標 × 1.1 − 0.05 秒を超える分だけ、それより 0.1 以上 score の低い会話なしの区間(2 秒より長いもの)を score の低い順に 2 秒まで縮めて場所を空け、足す。
   縮められる量が足りなければ足さない。縮めずに入るものはここでは足さない(手順 7 で扱い済み)
9. 同じ動画の重なる・0.35 秒以内(会話どうしは 1.0 秒以内)の区間をつなぐ(`merge_adjacent`)
10. 区間数の上限 = max(動画の数, int(目標 / `sec_per_cut`))(既定 3 秒)。超えたら代表以外の低い順に落とす。合計 > 目標 × 1.25 でも落とす
11. 合計 > 目標 × 1.1: まず score < 0.3 の会話なしの区間を 2 秒まで縮め、まだ長ければ会話なしの区間を同じ比率で縮める(最短 2 秒、中央を残す)
12. 順番: 撮影日時 → 動画 → 開始時刻。最後の 1/4 に景色・夜景・水辺・自然があれば最後に回す。最初の 1/4 で score が最大の区間(会話なし)を先頭に
13. 章: 撮影日時が 20 分(1200 秒)を超えて離れたら新しい章
14. 拍への合わせ込み(`snap_to_beats`): 会話なしは 2 拍の倍数(最短 2 秒以上になる偶数拍)、会話ありは切り上げの拍数。場面(cuts の間)に収め、
    文の途中に掛かるなら端を寄せ直し、だめなら拍より文を優先
15. 雰囲気: 顔がある・motion > 8 の区間が 4 割超 → bright、景色・夜景が半分超 → emotional、他は calm

テスト: `test_every_clip_contributes_and_chronological_order`、`test_a_clip_with_little_to_show_is_kept_short`、
`test_a_weak_scene_is_shortened_to_make_room_for_a_better_one`、`test_filling_does_not_overshoot_the_target`、`test_segment_count_is_limited`、
`test_total_length_stays_near_target`、`test_cuts_snap_to_beats_and_speech_is_not_cut`、`test_beat_snap_stays_inside_the_shot`、
`test_beat_snap_does_not_push_an_edge_into_the_next_sentence`、`test_weak_pieces_are_not_used_just_to_fill_the_target_length`、`test_duplicate_takes_are_merged`

## 6. スタイル(`vae/highlight/styles.py`、Q-22/Q-23)

| | Vlog(既定) | SNS | シネマ |
|---|---|---|---|
| 目標の長さ (a, b, 下限, 上限) | (10, 0.3, 15, 75) | (8, 0.15, 15, 30) | (15, 0.4, 30, 90) |
| 1 区間の平均の目安 `sec_per_cut` | 3.0 | 2.0 | 4.5 |
| 会話なしの区間の上限 `max_cut` | なし | 3.0 | なし |
| 候補の最大長 `cand_max` | 5.0 | 5.0 | 8.0 |
| 足す区間の点の下限 `fill_min` | 0.0 | 1.0 | 0.0 |
| 見どころの少ない代表の長さ `weak_sec` | 3.0 | 2.0 | 3.0 |
| 加点 | なし | 顔 +0.2 | 景色・夜景 +0.5、水辺・自然 +0.4 |
| BGM の雰囲気 | 素材から | bright | emotional |
| ディゾルブ | 章の境目、0.5 秒 | なし | 動画が変わる所すべて、0.8 秒 |
| 向き | 採用した区間の長さで多い向き | 縦 1080×1920 | 多い向き |
| 向きの違う素材 | 全体を見せて余白をぼかす | 切り抜いて全面(§7) | ぼかす |
| タイトル | 左下に日付と曜日 | 出さない | 下寄りの中央に字間を空けた日付 |

BGM: bright 118 BPM、calm 92、emotional 84(`music.MOODS`)。拍 = 60 / BPM。
テスト: `test_edit_style_changes_length_tempo_and_joins`、`test_music_beat_grid`

### 6.1 アプリだけのスタイル「エネルギッシュ」(`energetic`、2026-12-31、iOS)

オーナーの「AIに再編集を依頼」の原画の 3 つ目のカード(「より鮮やかで印象的に」)のために、**iOS だけ**に足した(Python の `styles.py` には無い。
エンジンの CLI・評価には出ない)。作る前の確認のスタイル(`EditStyle.all` = vlog・sns・cinema)には入れず、できあがりから作り直すときだけ選べる。
**Q-38 の突き合わせ(§12)の対象外**(フィクスチャは 3 つのスタイルだけ。パリティのテストは変えていない)。Python に移すときは、この表の値をそのまま使う:
目標の長さ (8, 0.25, 15, 45)・`sec_per_cut` 2.5・`max_cut` 3.5・`cand_max` 5.0・`fill_min` 0.0・`weak_sec` 2.0・顔 +0.1・BGM bright・
ディゾルブなし・向きは多い向き・余白はぼかす・タイトルは Vlog と同じ。色の仕上げ(書き出しの彩度・コントラスト)は 1.20・1.08(ほかのスタイルは前からの 1.08・1.03。
Python の `render.py` の `eq=saturation=1.08:contrast=1.03` に当たる)。
同じ日に、再編集の依頼の文(「明るく」「短く」など)を端末の中の決まりで読み替える `ReeditRequest`(iOS `VAECore/ReeditRequest.swift`)も足した。
これもアプリだけで、エンジンの判断(§1〜§10)は変えていない(依頼が無いときは `planWithMusic` と同じ計画になることをテストで確かめた)。

## 7. 映像の書き出し(`vae/highlight/render.py`)

- 出力: 30 fps、短辺 1080。向きは §6
- 露出(`exposure_gamma`、Q-05): 区間の bright の平均 m が 8 以上 80 未満なら gamma = ln(m/255) / ln(105/255) を 1.0〜1.8 に収める
- カットの明るさの段差(`match_gammas`、Q-11): 区間の (平均, 始まり, 終わり) の明るさ(露出補正後)で、
  次の区間の始まり − この区間の終わりの差が 35 を超えたら、差の 0.3 ずつ両側を寄せる(1 区間 ±20 まで、平均が 40〜225 の区間だけ、
  ずらしが 1 未満なら何もしない)。gamma = ln(m/255) / ln((m+ずらし)/255) を露出の gamma に掛ける
- 段差を測る明るさ(`shown_edges`・`shown_brightness`、Q-36): 元の画面全体ではなく、**書き出しで見える範囲**の明るさ(露出補正の前、`bright_grid` から。
  ます目の中は一様とみなし、重なる面積で重み付け。ます目が無ければ `bright`)。切り抜きは先に決める(下の `crop_center`)。
  ①切り抜き: 窓 = 元の幅の (素材の高さ × 出力の幅 / 出力の高さ) / 素材の幅、左端 = `crop_x` × (1 − 窓)、高さは全部
  ②帯(切り抜かない・向きの違う素材): 帯の割合 fa = 縮めた全体の面積 / 画面の面積。余白は全面に拡大して中央を切り抜いた範囲のうち、帯に隠れる中央を除いた所の平均 − 0.08 × 255(0 未満は 0)。
  明るさ = fa × 全体 + (1 − fa) × 余白 ③同じ向きの素材(fa ≥ 0.999)は全体。横の出力に横の素材(Vlog・シネマの多く)は今までと同じ
  始まり・終わりは、区間のフレームのうち区間の元の時刻 start・end に最も近いフレーム(同じ近さなら前)。`segment_frames` の最初のフレームは start より最大 0.5 秒前で映らないため。
  Swift: `RenderPlanner.shownBrightness`・`shownEdges`・`segmentEdges(_:shown:start:end:)`・`bandBgDarken`。テスト `tests/test_q36_shown_brightness.py` 6 件 = Swift `ShownBrightnessTests` 7 件(同じ値)
- 色: 彩度 ×1.08、コントラスト ×1.03(全区間)
- フェード(Q-35): **最初は黒からフェードインしない**(`FIRST_FADE_IN_SEC = 0`。最初のコマから絵にして、写真のサムネイル・共有のプレビューを黒くしない)。最後の区間は 1.2 秒のフェードアウト(`LAST_FADE_OUT_SEC`)。
  Swift: `VideoRenderer` の最初の層の `fadeIn: 0`、`RenderPlanner.fadeOut = 1.2`(`RenderPlanner.fadeIn = 0.6` の定数は残っているが書き出しでは使わない)
- ディゾルブ(`dissolve_after`、Q-21): §6 の規則で、どちらの区間もディゾルブの長さの 2 倍以上のときだけ。前の区間をディゾルブの長さだけ長く書き出して
  次の区間の頭に重ねる(**完成の長さ・字幕の時刻は変わらない**)。元の動画が足りなければ最後のコマを伸ばす(Swift: `VideoRenderer` が最後の 1 コマを `scaleTimeRange` で伸ばす。音は伸ばさない)。元の音も同じ長さで重ねて入れ替える
- Ken Burns(`wants_ken_burns`、Q-19): 区間が 1.5 秒以上で、motion < 1.0 のフレームが 4 割以上なら、区間の終わりまでに中央へ 6% 寄る(直線)
- 切り抜き(`crop_center`、Q-23、SNS だけ): 素材が出力より横長(幅×出力の高さ > 高さ×出力の幅×1.05)で、縦いっぱいにする拡大(出力の高さ / 素材の高さ)が **2.7 倍以下**のとき(`CROP_MAX_UPSCALE`、Q-35 で 2.0 → 2.7。Swift は `RenderPlanner.cropMaxUpscale`。1080p = 1.78 倍・720p = 2.67 倍は切り抜く、540p = 3.56 倍はぼかし)。
  区間から等間隔に 5 コマで顔を探し、顔が無ければ中央。顔の左右の広がりが切り抜く幅を超えるなら切り抜かない(ぼかし)。
  窓の左端 = min(max(顔の中心(面積の重み) − 窓/2, 顔の右端 − 窓), 顔の左端) を 0〜(1 − 窓) に収め、`crop_x` = 左端 / (1 − 窓)
- ぼかし(既定): 全面に拡大して中央を切り抜き、ぼかし(boxblur 24)・明るさ −0.08 の背景に、全体を縮めて重ねる

テスト: `test_exposure_gamma_lifts_only_dark_segments`、`test_match_gammas_softens_only_large_brightness_steps`、
`test_scenes_shot_far_apart_are_joined_with_a_short_dissolve`、`test_still_picture_slowly_zooms_in_and_moving_footage_does_not`、
`test_a_shot_that_stops_partway_also_slowly_zooms`、`test_sns_crop_follows_the_face_and_falls_back_when_it_cannot`、
Q-35 の `test_q35_first_frame_is_picture_and_last_fades_out`・`test_q35_sns_crop_allows_720p_but_not_540p`(`tests/test_q35_ios_parity.py`。Swift は `Milestone5Tests.testFirstFrameIsPictureNotBlack`・`RenderAndAudioTests.testCropCenter`)

**iOS だけの書き出しの扱い(判断の値ではないので Python には無い)**: 切り抜けず帯になるときの帯の端のなじませ(`BandMask`、短辺 1080 で約 36 画素)、音楽なし(`AudioMix.mix(ambientLevel:)`)。

## 8. 音(`render.render` の後半)

- 元の音: 区間ごとに RMS を測り、会話の区間は −20 dB、それ以外は −34 dB にそろえる(増やすのは 10 倍 = +20 dB まで。RMS が −70 dB 以下なら無音として 0)。端は 20 ミリ秒で上げ下げ。ディゾルブ・J/L の重なりは直線で入れ替える
- J/L カット(`ambient_overlaps`、Q-24): 会話なし・ディゾルブなしのカットで、両方の動画に音があり元の動画に余裕があれば、前の音を 0.25 秒後まで残し、次の音を 0.25 秒前から始めて重ねる
- BGM: RMS −22 dB にそろえる。会話の区間では 12 dB 下げる(0.3 秒の移動平均でなめらかに)。終わりは min(2 秒, 全体/4) でフェードアウト
- 全体の音量(`normalize_loudness`、Q-20): 統合ラウドネス(BS.1770)を測り −16 LUFS へ(±12 dB まで)。−69 LUFS 以下(無音)は触らない
- ピーク(`limit_peaks`): −3 dBFS。2 ミリ秒ごとのブロックのピークから必要な下げ幅を求め、6 ミリ秒先まで先読み、戻しは時定数 0.15 秒
- 書き出し: AAC 192 kbps。書き出し後の True Peak が −1.2 dBTP を超えたら、(−1.2 − 0.3 − TP) dB 下げて音だけ付け直す(`_keep_true_peak`)

テスト: `test_finished_audio_is_brought_to_the_target_loudness`、`test_loud_peaks_are_held_below_the_ceiling_before_export`、
`test_finished_video_never_exceeds_the_true_peak_limit`、`test_ambient_sound_overlaps_across_cuts_but_speech_is_left_alone`

## 9. 字幕(Q-25 / Q-27 / Q-28 / Q-32 / Q-33 / Q-34)

字幕は**区間ごと**に作り、カットをまたがない。順番:

1. **出す語**(`render.confident_words`): 区間の中の語。語の始まりが区間の中で、終わりが区間の終わり + 0.06 秒以内(`SUB_END_TOL`)。
   区間が動画の終わり(長さ − 0.06 秒以降)まで使うなら、最後の語は越えていても入れる(Q-28)。
   語は重なりが最大の文(文字起こしの segment)に 1 回だけ入れる。文ごとに、確信度の平均 ≥ 0.70・最小 ≥ 0.10・長さ ≥ 0.70 秒の文だけ出す
2. **繰り返し**(`render.dedupe_repeats`): 句読点・空白を除いて 3〜12 文字の言い回しが直後に繰り返されたら前のコピーを外す(語の境目が合うときだけ、最大 4 回)
3. **言い淀み・合図・メモ**(`captions.clean_words`、Q-25): 句読点で区切った句が言い淀みだけなら外す。発話の頭の合図(はい・じゃあ・よし など)の句は外す。
   発話全体が合図・相づちだけ、または撮影の確認(「撮れてる？」「テスト」)なら発話ごと出さない。句読点の無い言い淀みは 2 文字以上のものだけ
   合図の一覧(`_INTERJ`): はい・じゃあ・じゃ・では・よし・さて・おっけー・ok・うん・ええ・おお・わあ・へえ・ほう・ほら・おー・わー(「あれ」は指示語なので入れない、Q-31)。
   後ろの句が「チーズ」「ポーズ」なら頭の「はい、」は外さない(`_CUE_SET_PHRASES`、Q-31)。
   句読点の無い言い淀み(`_filler_drops`、Q-31): `fillers.detect` の判定が「削除」の候補を外す。ただし理由が「次も言い淀み」だけで、次の候補が「残す」なら外さない。
   判定が「残す」でも、発話の頭の「えと」(kind always)は、後ろに句読点・0.1 秒以上の間・全体で 0.35 秒以上の伸ばしがあるか、書き方に「っ・ー・〜」か母音の重なり(ええと)があるか、すぐ後ろの語が漢字のときだけ外す
   句読点の無い発話の頭の「はい」「じゃあ」は、後ろが漢字か `OPENERS`(きょう・こちら・これ・それ・この・その・では・じゃあ・みなさん・どうも・いま・さて・ここ・まず)で始まり、語の境目が合うときだけ外す(Q-30、`_drop_bare_leading_cue`)
4. **漢数字**(`captions.arabic_numerals`、Q-27・Q-31): 後ろの数から順に、直した後の語から切り出す(1 語に数が複数あってもすべて直す)。変えるのは
   ①2 文字以上の数 ②変換した年・月・時のすぐ後の 1 文字の数(「十一月一日」「十四時十分」) ③日付・時刻の 1 文字の数(`_single_ok`):
   月 = 二〜十(一は後ろに「数+日」が続くとき)、時 = 後ろが「間」ならすべて・「代/的/停止/中」なら変えない・二〜十・一は後ろが「半」か「数+分」か前が「午前/午後」のとき、
   分 = 後ろが `_DURATION_AFTER`(間・後・前・ほど・くらい・ぐらい・以内・以上・まで・から・経・待・弱・強)のとき、秒 = すべて。
   変えないもの: 分数(「分の」+数)、②でない「十二分(に|な)」「十八番」(後ろが 目・線・ホーム・乗り場・出口・窓口 なら変える)、日・人・回など他の 1 文字(「一緒」「一人」「十分です」「一日中」「三日月」「万一」「七五三」「五分五分」「二分する」「一時的」)
5. **表示の分け方**(`subtitles.build_events`): 文末記号(。？！?!)で文に分ける。1 行 16 文字まで(`captions.LINE_CHARS`、末尾の句読点は数えない)かつ画面の幅(幅 − 左右 6%)に収める。1 回の表示は 2 行まで
   - **2 行に収まるか(`unit_fits`、Q-34)**: 表示単位の終わりの「、。,，」(`UNIT_STRIP`)は表示の前に消すので、**消した後の文字**で `split_lines` が収まるかを見る(表示単位を選ぶ動的計画法の中・文全体の判定の両方)。表示する文字は幅に数える: 「？」「！」、1 行目の終わりや行の途中に残る「、」。1 行の文字数の上限の数え方(行の終わりの句読点は数えない)は変えない。利用者が直した字幕(`edit_subtitle`)は消さずにそのまま測る。Swift は `SubtitleLayout.unitFits`(`stripTrailing` の後で `splitLines`)
   - 表示単位(`split_units`、動的計画法、後ろから): 優先順位は ①表示の回数が少ない ②読点の直後以外で分ける回数が少ない ③**最も長い単位の文字数 + 分けた位置の重みの和**が小さい(Q-33。各位置で残りの最良を 1 つだけ持ち、比べるのは ①②③ の組。重みは下の `ranked_breaks`。`break_penalty.unit_like_comma` の組(`sentence_end`)の位置は**読点の直後と同じに数え**、②に数えず重みも 0。文の最後(位置 = 文字数)も重み 0)
   - 2 行への分け方(`split_lines`): 両方の行が収まる候補のうち、|行1 − 行2| の文字数 +(読点の直後なら −4、それ以外は位置の重み)が最小(同点は前の位置)
   - 改行の候補(`allowed_breaks`): BudouX の文節の境目を **`phrase_bounds` で直したもの**(Q-32、下記)。数字・日付・時刻・英単語の内側では分けない(`PROTECT`)。「と/いう」は「/という」に寄せる。
     **分けてはいけない位置(Q-32)**: 規則は **`personal-side-projects/video-auto-edit/vae/rules/linebreak_rules.json` を Swift 側もそのまま読む**(バンドルにコピーし、手で書き写さない。`version` が変わったら差し替える)。
     ①`no_break_spans`: `words` の各正規表現(NSRegularExpression でそのまま使える: 文字クラス・選択・固定長の否定の後読みだけ)に当たる範囲(長さ 2 以上)と、`no_line_start` の文字の位置 i ごとの範囲 [i−1, i+1)。範囲を開始位置で並べ、**重なる**範囲(次の開始 < 今の終わり。接するだけはまとめない)を 1 つにまとめる
     ②`shift_out_of_words(p)`: 区切り p がまとめた範囲 [a, b) の内側(a < p < b)なら a に寄せる。a = 0 なら区切りを捨てる
     ③`phrase_bounds`: 文節(BudouX、端末では文字の種類の切り替わり)のうち、ひらがな 1 文字だけの文節 k について、`single_kana_attach_previous` に入っていて k > 0 かつ前の文節の最後が句読点(、。,，?？!！)でなければ k−1 と k の境目を消す。そうでなく、次の文節がひらがなで始まるなら k と k+1 の境目を消す(判定は元の文節で 1 回だけ。消した後に作り直さない)。残った境目に ② を当てる(同じ位置は 1 つに)
     ④直した文節ごとに、6 文字以上なら下の `inner_breaks` の候補と、**文節の中の位置 p(文節の頭から 2 文字目以降、終わりの 2 文字前まで)のうち `preferred_rank` が当たり、① の範囲の内側でない位置**(Q-33)を足し、その候補にも ② を当てる。⑤その後で「と/いう」の寄せと `PROTECT`。候補が 1 つも無いときは、`PROTECT` と ① の範囲の外の任意の位置(それも無ければ `PROTECT` の外の任意の位置)
     **位置の好みと重み(Q-33、`ranked_breaks`)**: `preferred_break_after` は組(`particle`・`te`・`sentence_end`)の順の並び。各組の `patterns` は `before` と `after` の組で、位置 p が組 r に当たるのは、ある組で `before` が **text の 0〜p(p の前の文字列)の中に見つかり**(`$` で終わるので終わりに当たる)、かつ `after` が **text の p〜(後ろの文字列)の頭に当たる**(`^` で始まる)とき。前の組から順に見て、最初に当たった組が r(`preferred_rank`)。
     候補の重み: r があれば `break_penalty.preferred[r]`(0・1・2)、無ければ 文節の境目(③ の境目)は `boundary`(2)、④の文節の中の候補だけなら `inner`(3)、任意の位置は `any`(6、任意の位置は好みを見ない)。同じ位置が文節の境目と文節の中の両方から来たら境目として扱う。正規表現は NSRegularExpression でそのまま使える(文字クラス・選択・否定の先読み・`$`・`^` だけ。後読み・繰り返し・\d などは使わない)
     **規則ファイルの版 2 の SHA-256**: `b5512f90dfbf6171137aaab3abd3793a11a458f23b38b9880e7dd1bd2c6e73c2`(版 1 = Q-32 は `e8bec501…2d90`)。iOS のバンドルのコピーと `LinebreakRules.expectedSHA256` をこの値に差し替え、`preferred_break_after`・`break_penalty` を読む処理と上の重み付けを Swift に足す
     **6 文字以上の文節の中**には `inner_breaks` の候補を足す(Q-28): ①です・ます・ました・でした・ません の後(後ろが か・ね・よ・け・が・し・の・で・と・な・ら なら分けない)
     ②ひらがなの前に続く「て・で」の後で、後ろがひらがなで `TE_CONT`(いるおあくきもはほみたしすさゃにながかねよやのばんてで)以外、かつ「ます・まし・ませ」でない
     ③「たり・だり」の後(後ろがひらがな) ④「と」の後に「おも」「思」 ⑤「を」の後。どれも分けた両側が 2 文字以上
   - **字の大きさと位置(Q-35・Q-37、両方で同じ値)**: 縦(高さ > 幅)は短辺の **7%**(1080×1920 で 75 画素、最小 50)、文字の下端は画面の下から高さの **23%**(SNS のアプリが画面の下に重ねる説明・ボタンに隠れない高さ)。
     横(と正方形)は短辺の **6.5%**(1920×1080 で 70 画素、最小 46。Q-37 で 5%・最小 36 から)、下端は高さの **8%**。どちらも左右の余白は幅の 6%、縁取り 4 で幅を測る。1 行 16 文字・2 行までの決まりは同じなので、縦の 1 行に入るのは幅で決まって約 12 文字(75 画素・幅 1080 で 12 文字まで)、横は 16 文字の上限が先に効く(70 画素の 16 文字は幅の約 7 割。行の分け方は 54 画素のときと同じ)。
     横を上げた理由(Q-37): スマホを縦に持ったまま写真のアプリで横の動画を見ると、上下に黒帯が付いて幅いっぱいに小さく映る(6.9 型で 5% は約 12pt、6.5% は約 16pt)。全画面・テレビでは日本の放送の字幕(高さの約 1/15 = 6.7%)と同じくらいで、大きすぎない。縦は 7% のまま(横より大きい)。
     Python: `render.subtitle_font_size(w, h)`・`render.subtitle_bottom(w, h)`(`SUB_FONT_RATIO(_PORTRAIT)`・`SUB_FONT_MIN(_PORTRAIT)`・`SUB_BOTTOM(_PORTRAIT)`、ASS の MarginV = int(高さ × 割合))。
     Swift: `VideoRenderer.subtitleFontSize`・`VideoRenderer.portraitSubtitleRatio`・`VideoRenderer.landscapeSubtitleRatio`・`landscapeSubtitleMin`・`TextRenderer.subtitleBottom`、行分けは `SubtitleLayout.forCanvas(width:fontSize:)`
   - 0.8 秒未満の表示は、同じ文の隣と 2 行に収まれば 1 つにまとめる。表示の終わりは語の終わり + 0.15 秒(最低 0.3 秒)、次の表示との空きが 0.3 秒未満なら次まで延ばす。まだ短ければ後ろ → 前の空きを使う。それでも短い表示は、隣の文の表示と合わせて 2 行以内なら同じ表示に並べる
6. **読む速さ**(`captions.fit_reading_speed`、Q-25): 必要な長さ = max(0.8 秒, 文字数 / 8)。足りなければ ①後ろの空き ②声の 0.3 秒前まで早める ③同じ区間の次の表示を声の 0.3 秒後まで遅らせて譲ってもらう ④前の表示を早く消す、の順。区間の外には延ばさない。2 回まわす。言葉は削らない

テスト: `test_subtitles_only_for_confident_sentences`、`test_last_word_past_clip_end_is_kept`、`test_dedupe_repeats_removes_stutter_but_keeps_short_words`、
`test_fillers_and_leading_cue_are_removed_but_content_words_stay`、`test_bare_leading_hai_is_removed_only_before_a_new_phrase`、`test_memo_like_utterances_are_skipped`、`test_dates_and_times_become_arabic_numerals`、
`test_words_that_only_look_like_numbers_stay`、`test_leading_eto_that_starts_a_real_word_stays`、`test_leading_eto_filler_is_still_removed`、`test_every_numeral_in_one_word_token_is_converted`、`test_idioms_and_fractions_are_not_numbers`、`test_dates_and_times_use_one_style`、`test_leading_words_with_meaning_stay`、`test_long_sentence_is_split_into_short_displays`、`test_line_break_does_not_split_toiu`、
`test_inner_breaks_in_long_hiragana_phrases`、`test_linebreak_rules.py` の全件(`test_hiragana_words_are_not_split` は BudouX の代わりの決まった文節を入力にしているので、Swift では同じ文節を入れて同じ結果になることを確かめる。Q-33 の `test_preferred_rank`・`test_long_hiragana_sentence_breaks_at_preferred_positions`(句読点の後だけを境目にした文節 = 端末の方式でひらがなだけの文と同じ)・`test_preferred_positions_beat_odd_phrase_bounds`・`test_short_or_punctuated_text_keeps_old_behaviour` も同じ。どれも 1 行 16 文字、幅は見ない)、`test_fast_subtitle_is_extended_into_free_time`、`test_fast_subtitle_borrows_from_a_slow_neighbour`、
`test_fast_subtitle_does_not_cross_the_cut`、`test_ac_s2_no_break_inside_numbers`、`test_ac_s5_lines_fit_screen_width`、Q-34 の `test_q34_unit_fits_ignores_stripped_trailing_period`・`test_q34_unit_fits_counts_displayed_marks`・`test_q34_split_units_period_does_not_force_an_extra_display`・`test_q34_build_events_measures_displayed_text`(幅は 1 文字 = 10 の決まった測り方)、Q-35 の `test_q35_portrait_subtitles_are_larger_and_higher`・`test_q35_portrait_lines_fit_the_narrow_canvas`・`test_q35_portrait_wraps_earlier_than_landscape`・`test_q35_render_writes_portrait_subtitle_size_and_height`・`test_q35_render_keeps_landscape_subtitle_size_and_height`(Swift は `Milestone6Tests.testPortraitSubtitlesAreLarger`・`Milestone5Tests.testSNSSubtitlesSitHigherInPortrait`・`PortraitSubtitleTests`)

**端末での注意**: BudouX が無い場合、Swift 版(`SubtitleLayout`)は文字の種類の切り替わり(ひらがな → 漢字・カタカナ・英数字)を文節の境目の代わりにしている。
この代わりでは、ひらがなだけの長い並び(「おいしくてまたきたいと」)に候補がまったく無いので、**`inner_breaks` の規則は、文字の種類で作った各文節(6 文字以上)にもそのまま当てる**。
Q-32 の `phrase_bounds` も文字の種類で作った文節にそのまま当てる(「公園/に/行く」の「に」は 1 文字の助詞なので「公園に/行く」になる)。
Q-33 の位置の好みは、ひらがなだけの長い文(端末では 1 つの文節)で特に効く: 前は候補が無く任意の位置の均等で「ともだちとうみ/にいって」「あ/りがとう」と分かれていたのが、「ともだちとうみに/いって」「あそびに/きてくれてありがとう…」になる(QUALITY_REPORT の Q-33)。
文末の補い(`transcribe.sentence_mark`): 発話(VAD の区切り)の終わりが `SENT_FINAL`(ます・です・ました・でした・ません・ましょう・でしょう・た・だ・ね・よ・か・わ・ぞ)なら「。」、それ以外は「、」。端末の音声認識が句読点を出さないときに使う

## 10. 冒頭のタイトル(`vae/highlight/title.py`、Q-26)

- 撮影日は動画のメタデータだけ(`com.apple.quicktime.creationdate` の書いてある時差での日付を優先、無ければ `creation_time` を、時差が書いてあればその日付、UTC なら `DEFAULT_TZ`(既定 Asia/Tokyo、環境変数 `VAE_CAPTURE_TZ`)の日付に(Q-31)。2000 年より前は無視)。更新日時・位置情報・名前は使わない。わからなければ出さない
  - 端末では: AVAsset のメタデータ `com.apple.quicktime.creationdate`(撮影地の時差つき)の日付を優先する。無い場合だけ、絶対時刻(PHAsset の `creationDate` など)を端末の現在の TimeZone で日付にする
- 日付は**採用した区間の動画だけ**から。Vlog: 「2026.11.01 SUN」(複数日は「2026.10.02 – 10.05」)、左下(左右の余白 幅の 6%、下 高さの 20%)、文字は短辺の 7.5%、曜日は半分の大きさ、0.3 秒から 3.0 秒間、フェード 0.3/0.4 秒。
  シネマ: 「2026 . 10 . 04」、下寄りの中央(下 高さの 30%)、短辺の 5.5%、字間は文字の大きさ × 0.35、縁取りは文字の大きさ × 0.08、0.5 秒から 3.5 秒間、フェード 0.8/0.8 秒。どちらも始まりは全体の 10% まで、終わりは 60% まで。SNS は出さない

テスト: `test_capture_date_from_metadata_only`、`test_capture_date_uses_japan_time_for_utc_creation_time`、`test_capture_date_prefers_the_offset_written_by_the_camera`、`test_parse_metadata_times`、`test_plan_title_uses_only_used_clips_and_skips_sns`、`test_title_ass_fades_and_stays_in_the_opening`、`test_title_text_per_style`

## 11. CLIP に頼っている判断と、端末での扱い

| 判断 | Python | 端末で CLIP が無いとき |
|---|---|---|
| 場面の区切り(意味の距離 > 0.18) | CLIP | 代わりの特徴(色の縮小画像など)では距離の分布が違うので、**しきい値はその特徴で校正し直す**。0.18 をそのまま使わない |
| 速い動きの中の本当の切り替わり(cos < 0.8) | CLIP | 同上 |
| 重複(cos > 0.93)・MMR の似ている度合い | CLIP | 同上 |
| 場面の種類・CAT_WEIGHT | CLIP の文 | Vision の分類のキーワードを種類に当てはめる(iOS 版の方式)。重みの表は同じ |
| appeal | CLIP | iOS 18 の美しさのスコアを z スコアにして使う(0.9 の重みは同じ) |
| 地面・題字の減点(Q-17/18)、ぼやけた床(Q-16) | CLIP | 無ければ減点 0・判定なし。**地面ばかりの鮮明な映像が高く評価される**(Q-17 の前の状態)ことを知っておく |

点の z スコアは素材の中での相対値なので、特徴を置き換えても §3 の式の形と係数はそのまま使える。絶対値で比べている所(§2 の明るさ・鮮明さ・動き、§5 の score < −0.8・0.3・`fill_min`)は、
sharp と motion の定義(§1、短辺 360 px・2 fps)を同じにすれば同じ値になる。縮小の方法(補間)が違うとラプラシアンの分散が変わるので、Python の値と合成動画で突き合わせる

## 12. Python 版との判断の突き合わせ(Q-38、2026-12-28)

**同じ特徴量を入れたら、Swift 版(VAECore)が Python 版と同じ編集の判断をするか**を、黄金の入出力で毎回の CI で確かめる。

- 作り方(エンジン): `tools/parity_fixtures.py analyze --cache <ローカル>`(評価の素材セットを解析。顔の位置も残す。重い)→
  `export --cache <同じ> --out <iOS>/VAECore/Tests/VAECoreTests/Fixtures/parity`。各ファイル = 素材の組 1 つ: VAECore の `ClipAnalysis` と同じ形の特徴量と、
  Python 版がそれを vlog / sns / cinema で編集した判断(`planner.plan` 2 回(拍あり)・`render` の判断の部分・`title.plan_title`・字幕(`confident_words` → `clean_words` → `arabic_numerals` → `build_events` → `fit_reading_speed`)・BGM の雰囲気と BPM)。**動画・音声は含まない**
- 素材: SYN-1・SYN-2(合成。文字起こしを含む)、UGC-VLOG・UGC-VERT・UGC-SPORT・UGC-DAILY(CC BY 4.0 の公開動画の数値だけ)、境界条件 9 組(EDGE-1CLIP・30CLIPS・ALLDARK・ALLSTILL・LONGSPEECH・TALKS(会話だけの 6 本: 日付・時刻・言い淀み・合図・撮影の確認・長い文・確信度の低い文)・NOFACES・PORTRAIT・MIXED(ぶれ・顔の位置・720p・540p))。
  **REAL-4 などの Owner の素材は入れない**(`eval/sets.json` の権利で Git・公開・再配布禁止。`export` は書き出しを断る)
- フィクスチャを小さくするため、CLIP の埋め込みは素材の組ごとの主成分(中心化しない SVD)24 次元に縮めて長さ 1 に、数値は小数 4 桁(明るさのます目は整数)。**Python の判断も縮めて丸めた値から計算する**ので両側の入力は同じ
- Swift: `VAECoreTests/ParityTests`。アプリと同じ流れ(`Planner.plan` ×2 → `RenderPlanner.makeSpec` → `TitlePlanner.plan` → `SubtitlePlanner.events`)で判断し、
  区間の数・順番・動画・会話・種類・拍の数・章・顔の数(一致)、始まり・終わり・長さ(±0.002 秒)、点(±0.002)、目標・合計(±0.011)、雰囲気・BPM・拍の長さ・知らせ・除外・候補の数・画面の大きさ(一致)、
  露出と段差のガンマ(±0.002)、ゆっくり寄る・ディゾルブ(一致)、切り抜きの位置(±0.001、する/しないは一致)、J/L カット(一致)、タイトル(一致)、字幕の表示(数・行の文字が一致、時刻 ±0.002)、字幕の数え(出さなかった文・外した発話・速すぎる表示)を比べる。違いはテストの失敗(`strict`)
- **意図した違い**(テストでは Python の値を渡すか、理由つきの許容にする):
  ①「ほぼ同じ場面」の近さのしきい値は特徴ごと(CLIP 0.93、iOS の色の特徴 0.95、Vision 0.85。§11)→ テストは 0.93 を渡す
  ②字幕の確信度の下限は音声認識ごと(Python 0.70・0.10、端末 0.5・0.05)→ テストは Python の値を渡す(`SubtitlePlanner.events(minConf:minWordConf:)`)
  ③文節: 端末は BudouX を使わない(§9 の端末での注意)。比べる字幕は、端末と同じ文節の分け方(`parity_fixtures.DevicePhraser` = `SubtitleLayout.phrases`)で Python が作ったもの。BudouX の字幕との行の違いは表に参考で出す
  ④字幕の幅はフォントで測らず、両方で `SubtitleLayout.approxMeasure` の式。字の大きさは Python の値(`subtitle_font_size`。iOS の `VideoRenderer.subtitleFontSize` は App の中で、同じ値は Q-37 のテストで確かめている)
  ⑤(違いではなくなった)ディゾルブ: 元の動画に続きが足りないときも、iOS は Python と同じく最後のコマを伸ばして重ねる(iOS 0a717a8: `RenderPlanner.makeSpec` はディゾルブをやめず、`VideoRenderer` が最後のコマを `scaleTimeRange` で伸ばす。音は伸ばさず無音)。前の許容 `dissolveNeedsSourceTail` は無くし、ディゾルブ・J/L カット・重ねの長さを完全一致で比べる(iOS run 52288411901: 45 / 45 通り・4746 / 4746 項目)
  ⑥切り抜きの顔: Python は区間から等間隔に 5 コマを動画から取り出し、iOS はその時刻に最も近い解析のフレーム(2 fps、最大 0.25 秒ずれ)。フィクスチャの Python 側も同じ近いフレームの顔で計算する
  ⑦BGM の音そのもの(iOS は作り直した合成)。比べるのは雰囲気・BPM・拍の長さだけ
- **見つかって直した移植の漏れ**(iOS 9ee4534): Q-04 の `sentence_edges`(候補の端を文の端に寄せる・会話の有無に文を数える・止まった画の短縮と止まった端の削りを文があればしない)、
  Q-09 の `fit_speech_to_beats` と拍に合わせて文の途中に掛かったときの寄せ直し、SNS の切り抜きの顔を 5 コマで探す、Python の `round`(偶数への丸め)と同じ丸め(切り替わりのフレーム番号・縮める長さ・拍の数)、
  字幕の語を文の区切り(tsegments)の重なりで分ける(`SubtitlePlanner.events(sentences:)`。アプリは渡さず、端末の tsegments と同じ分け方の句読点・間で分ける。0.7 秒以上の文を出す結果は同じ)
- 結果: 直す前 32 / 42 通り(4100 / 4172 項目、run 52252538409 の VAECore、最初のフィクスチャ)、直した後 **45 / 45 通り(4653 / 4653 項目)**(run 52254238479、9ee4534 の上の fd5b8ea)。表は IOS_APP.md の「Python 版との判断の突き合わせ」
- **エンジンの判断を変えたら**: 評価(§ 冒頭)の後に `parity_fixtures.py export` でフィクスチャを作り直して iOS のブランチに入れる。`ParityTests` が落ちた所が、iOS に移植する所
- 確かめていないこと: 端末の解析そのもの(Vision の特徴量・鮮明さ・動きの値が Python と同じか)は対象外(このテストは同じ特徴量からの判断だけ)。端末の解析の値の突き合わせは実機の素材で(§11)

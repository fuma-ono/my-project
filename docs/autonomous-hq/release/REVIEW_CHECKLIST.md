# REVIEW_CHECKLIST — App Review の確認表(このアプリに関係する項目)

作成: 2026-12-18(UTC)/ 担当: リリース準備
基準: App Review Guidelines(ページの表示は「Last Updated: October 16, 2026」、2026-12-18 に取得)。**要約は原文の言い換え。判断に迷うときは原文を読む。**
状態の記号: ✅ 対応済み / 🟡 設計済み・実装待ち(iOS) / ⬜ 未着手 / 👤 Owner の作業・判断が必要 / ❓ 未確認

## 1. 確認表
| 項目 | 求められること(要約) | 状態 | どう確かめるか |
|---|---|---|---|
| **2.1(a) 完成度** | 審査に出すのは最終版。仮の文・空のサイト・動かない URL を残さない。ログインがあればデモのアカウント | 🟡 ログインは無い。プライバシーポリシー・サポートのページは未公開(👤) | 提出前に、説明文・設定画面のすべてのリンクを開く。仮の文(`[ ]`)が残っていないか検索する |
| **2.1(b) App 内課金の確認** | 課金の商品が完成していて、審査担当から見えて、動くこと。見つからない商品があれば審査メモで説明 | 🟡 | 審査メモ(4 章)に購入画面への行き方を書く。Sandbox で購入・復元を試す(👤 登録後) |
| **2.1 審査用の素材** | (このアプリ固有)審査用の端末の「写真」に動画が無いと、機能を試せない | ⬜ | **アプリ内に「サンプル動画で試す」を用意する案**(権利の明らかな自前の短い動画を同梱)。iOS 担当に依頼 |
| **2.3.1 正確な説明** | 新しい機能は審査メモで具体的に説明する | 🟡 | 審査メモ(4 章) |
| **2.3.3 スクリーンショット** | アプリを使っている画面を見せる(タイトルの絵・ログイン画面・スプラッシュだけは不可) | 🟡 | `APP_STORE_LISTING.md` 9 章の計画どおり、実際の画面を撮る |
| **2.3.7 名前・キーワード** | 固有の名前、30 文字まで。商標・人気アプリ名・価格の語を詰め込まない。サブタイトルで検証できない主張をしない | 🟡 案あり(👤 名前の決定) | `APP_STORE_LISTING.md` 1・2・5 章。キーワードに他社名が無いこと、100 バイト以内(93 バイト)を確認済み |
| **3.1.1 App 内課金** | 機能の解放は App 内課金で行う(ライセンスキー・QR などの独自の方法は不可)。**復元できる購入には復元の仕組み** | 🟡 | `PRICING_ONDEVICE.md` 4 章。「購入を復元」ボタンがあり、別の端末で復元できることを Sandbox で試す |
| **3.1.2(a) 自動更新の購読** | 継続して価値を提供する。期間は 7 日以上、利用者のすべての端末で使える。SNS 投稿などの追加の作業を条件にしない | 🟡 ❓ | 端末内の機能の解放が「継続した価値」と認められるかは未確認 → 買い切りも用意(`PRICING_ONDEVICE.md` 5 章)。購入は同じ Apple アカウントの端末で復元できる |
| **3.1.2(c) 購読の情報** | 購読を求める前に、価格で何が得られるかを明示。Schedule 2 の条件を伝える | 🟡 | 購入画面に、名前・期間・価格・内容を表示する(下の Schedule 2) |
| **Schedule 2 の 3.8(b)** | 購読の名前、期間、価格(必要なら単位あたりの価格)をはっきり示す。**プライバシーポリシーと利用規約へのリンクをアプリ内で見られるようにする** | 🟡 | 購入画面と設定画面にリンク。`TERMS.md` |
| **購読のページの推奨**(Auto-renewable Subscriptions) | 登録画面に、購読の名前と期間・内容、**更新時の価格を目立たせる**、**既存の購読者が復元する方法**。アプリと App Store の情報に利用規約とプライバシーポリシーへのリンク。無料体験は期間と終了後の金額 | 🟡 | 購入画面のスクリーンショットで項目を確認する |
| **4.2 最低限の機能** | Web の焼き直しでない、アプリらしい機能と価値 | 🟡 | 複数の動画の解析・自動編集・書き出しを端末内で行う。無料でも複数の動画を使える(`PRICING_ONDEVICE.md` 2 章) |
| **5.1.1(i) プライバシーポリシー** | App Store Connect の欄と**アプリ内の分かりやすい場所**にリンク。何を集め、どう使い、どう保存・削除するか、同意の取り消し・削除の依頼の方法 | 🟡 案あり(👤 公開) | `PRIVACY.md` 4 章。設定画面にリンク |
| **5.1.1(ii) 許可** | データを集めるなら同意を得る。有料の機能を、データへのアクセスの許可を条件にしない。**許可の文言は使い方を明確に** | 🟡 | 集めない。許可は写真の保存だけ(`PRIVACY.md` 2 章)。Pro の機能が写真の許可に依存しないことを確認する |
| **5.1.1(v) アカウント** | アカウント中心の機能が無ければ、ログインなしで使えること。アカウントを作れるなら、アプリ内で削除できること | ✅(設計) | アカウントは無い |
| **5.1.2(i) データの利用と共有** | 許可なく個人のデータを使い・送り・共有しない。**第三者の AI と共有する場合は明示し、明確な許可を得る**。トラッキングは ATT で許可 | ✅(設計) | 端末内の AI だけ。外部の AI(LLM の API)を使う場合は、この項目と App のプライバシーの答えを見直す(ROADMAP 2-9 は比較実験のみで、製品には入れない) |
| **5.1.2(ii) 目的外の利用** | 集めた目的と違う使い方をしない | ✅(設計) | 「良かった / 微妙」の評価は端末内の好みの学習だけに使う |
| **App のプライバシー(栄養ラベル)** | 端末内だけの処理は「収集」に当たらない | 🟡 | `PRIVACY.md` 1 章。提出前に、通信と SDK が無いことを確かめる |
| **プライバシーマニフェスト** | 理由が必要な API の理由を書く。書かないと受け付けられない(2024-05-01 以降) | 🟡 | `PRIVACY.md` 3 章。Xcode のプライバシーレポートで確認 |
| **5.2 / 5.2.1 知的財産** | 自分で作ったか、使用の許諾を得た内容だけを入れる。第三者の商標・著作物を許可なく使わない | 🟡 ❓ | 2 章の権利の台帳 |
| **5.2.3 音声・動画のダウンロード** | 第三者(Apple Music・YouTube など)のメディアを、許可なく保存・変換・ダウンロードする機能を入れない | ✅(設計) | 入力は利用者の「写真」の動画だけ。Apple Music の曲を BGM に使う機能は入れない |
| **輸出規制(暗号)** | 暗号を使わないか、免除される暗号だけなら `ITSAppUsesNonExemptEncryption` を `NO`。OS の暗号(HTTPS など)は通常は免除 | 🟡 | 3 章 |
| **年齢制限** | 質問に答える | 🟡 | `APP_STORE_LISTING.md` 7 章(見込み 4+) |
| **EU の事業者(DSA)** | EU で配信する場合、事業者なら住所・電話・メールを商品ページに表示。EU で配信しなくても、事業者かどうかの申告は必要 | 👤 | まず日本だけで配信する案(`OWNER_ACTIONS.md` B-6) |

## 2. 権利の台帳(5.2)
| 対象 | いまの状態 | 製品に入れる条件 | 状態 |
|---|---|---|---|
| **BGM** | エンジンの BGM は、プログラムで音を合成して作っている(`vae/highlight/music.py`。外部の音源ファイルを使わない。和音の進行は一般的なもの) | 自前のコードで合成する音楽は、運営者が権利を持つ見込み(**法的な確認はしていない**)。iOS に移すときも、第三者の音源・サンプルを入れない。音質は Owner の試聴が必要(B-12) | 🟡 ❓ |
| BGM(代案) | CC0 の候補は未取得・未試聴。有料のライブラリ(TunePocket の Extended $999、Epidemic Sound の Partner API)は契約が必要で、AI の利用に関する条項に懸念がある(`../BGM_LICENSE.md`) | Owner の判断(有料の契約) | 👤 |
| **字幕のフォント** | エンジンは Noto Sans CJK(と IPA ゴシック)を使う | Noto Sans CJK は SIL Open Font License の見込み(**この作業では原文を確認していない**)。同梱するなら、ライセンスの文をアプリ内(謝辞)に入れる。iOS の標準フォントを完成動画に焼き込んでよいかは**未確認** → Noto を同梱する案 | ❓ |
| **映像の理解のモデル** | 検証では OpenCLIP(MIT のコード、学習済みの重みのモデルカードは「研究用」)を使っている(`../DECISIONS.md` 2026-12-06) | **製品には CLIP の重みを入れない**案。iOS 標準の Vision(顔・画質・場面の分類)を使う。別のモデルを使うなら、商用利用とアプリへの組み込みの条件を台帳で確認する(ROADMAP Phase 3) | ❓ |
| **文字起こし** | 検証では Whisper / ReazonSpeech(Apache-2.0) | iOS 標準の音声認識(端末内)を使う案。OSS のモデルを同梱するなら、ライセンスの文を謝辞に入れる | ❓ |
| **スクリーンショット・サンプル動画の映像** | 未用意 | 自前で撮った・作った映像、または写っている人の同意がある映像だけ | 👤 |
| **アプリ名** | 案のみ | 商標の確認(J-PlatPat)の後に決める | 👤 ❓ |

## 3. 輸出規制(暗号)の答え
Apple の説明(出典 3): 「アプリ(リンクする第三者のライブラリを含む)が暗号を使わないか、輸出の書類の要件が免除される暗号だけを使うなら `NO`」。「OS に組み込まれた暗号(`URLSession` の HTTPS など)は通常、書類の提出が免除される」。「免除される暗号を使う場合は、代わりに米国政府への年次の自己分類報告が必要な場合がある」。

- このアプリは自前の通信をせず、独自の暗号も実装しない。課金は Apple の StoreKit(OS の機能)。
- **答え(案): `ITSAppUsesNonExemptEncryption` = `NO`**(Info.plist に書き、提出のたびの質問を省く)
- 年次の自己分類報告が、このアプリ(自前の暗号も通信も無い)で必要かは**未確認**。App Store Connect の質問の流れで確かめる。

## 4. 審査用のメモ(App Review Information の「Notes」、案)
```
This app edits videos entirely on device. No account or login is required, and no data is sent to any server.

How to test:
1. Tap "Choose videos" and select one or more videos from Photos.
   If the review device has no videos, tap "Try with sample videos" on the first screen
   (sample clips bundled with the app).
2. Choose a style (Auto / Vlog / SNS / Cinema) and tap "Create".
   Processing takes about [N] seconds for 1 minute of footage on [device].
3. Play the result, then tap "Save" (asks for add-only Photos permission) or "Share".

In-app purchases:
- Pro (monthly / yearly auto-renewable subscription, and a one-time lifetime purchase).
- To see the purchase screen: Settings > Pro, or tap the Cinema style.
- "Restore Purchases" is on the purchase screen and in Settings.
```
日本語の審査も可能だが、英語で書くのが無難(審査担当の言語は**未確認**)。`[N]`・`[device]` は実機で計測してから埋める。

## 5. 提出前の最終確認(リリース候補ごと)
1. 実機(iPhone と iPad)で、選択 → 編集 → 再生 → 保存 → 共有が最後まで動く(TestFlight、👤 の端末)
2. 機内モードで編集が最後まで動く(通信していないことの確認)
3. 購入・復元・解約後の挙動・返金後の挙動を Sandbox で確かめる
4. 説明文・スクリーンショットに、実装していない機能が無い
5. プライバシーポリシー・利用規約・サポートのページが開ける
6. Xcode のプライバシーレポートに、想定外の API・SDK が無い
7. 権利の台帳(2 章)に ❓ が残っていない

## 出典(このとき実際に読んだページ)
1. App Review Guidelines(2.1、2.3、3.1.1、3.1.2、4.2、5.1.1、5.1.2、5.2): https://developer.apple.com/app-store/review/guidelines/
2. Schedule 2 and 3(v127、2026-10-13、3.8(b)): https://developer.apple.com/support/downloads/terms/schedules/Schedule-2-and-3-English.pdf
3. Complying with Encryption Export Regulations: https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations.md
4. Auto-renewable Subscriptions: https://developer.apple.com/app-store/subscriptions/
5. App Privacy Details: https://developer.apple.com/app-store/app-privacy-details/
6. Describing use of required reason API: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api.md
7. Manage European Union Digital Services Act trader requirements: https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/
8. Age ratings values and definitions: https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/

**未確認(公式の原文を読めていないもの)**: 2.5 系(ソフトウェアの要件)の各項、Noto Sans CJK のライセンスの原文、iOS 標準フォントの焼き込みの可否、年次の自己分類報告の要否、3.1.2(a) の端末内機能の購読の審査での扱い。

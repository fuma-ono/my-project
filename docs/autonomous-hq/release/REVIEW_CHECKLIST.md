# REVIEW_CHECKLIST — App Review の確認表(このアプリに関係する項目)

作成: 2026-12-18(UTC)/ 更新: 2026-12-31(iOS 担当: シェアするの他社の印の行を足した)/ 2026-12-29(リリース担当: プライバシーマニフェストの行を、理由を書いた今のマニフェストと CI の確かめに合わせた。5 章の 7 に CI の確かめと --store-submission、7-2 に版とビルド番号を足した)/ 2026-12-27(デザイン v4 のビルド(iOS d96b6d3)と screens-v4 で審査メモの文言を写し直した(「サンプルで試す」「1本にまとめる」「細かい設定」「SNS用（縦）」「音楽なし（元の音だけ）」「外す」「反映する」)。スクリーンショット v1 に合わせて 2.3.3 を直し、4.1(まね)・2.3.1(字幕の表示例)・5.1 の行を足した。4.1 の表を「確かめた」に)/ 2026-12-23(チームのレビューを受けて: 審査メモを PM が決めた新しい画面の流れ(ホーム → 準備 → 処理中 → できあがり)に合わせて書き直し、「AI」が何を指すか・字幕が出る条件を書き足した。`[N]`・`[device]` を、提出前に必ず埋める印に変えた。提出前の検索の確認(5 章 9)を足した)/ 2026-12-19(Owner の決定(名前・無料・日本のみ)とマイルストーン 4 に合わせた)/ 担当: リリース準備
基準: App Review Guidelines(ページの表示は「Last Updated: October 16, 2026」、2026-12-18 に取得)。**要約は原文の言い換え。判断に迷うときは原文を読む。**
状態の記号: ✅ 対応済み / 🟡 設計済み・実装待ち(iOS) / ⬜ 未着手 / 👤 Owner の作業・判断が必要 / ❓ 未確認

## 1. 確認表
| 項目 | 求められること(要約) | 状態 | どう確かめるか |
|---|---|---|---|
| **2.1(a) 完成度** | 審査に出すのは最終版。仮の文・空のサイト・動かない URL を残さない。ログインがあればデモのアカウント | 🟡 ログインは無い。プライバシーポリシー・サポートのページは最終の下書きあり(`pages/`)、未公開(👤 公開の OK・問い合わせのアドレス)。アプリは URL が無い間、プライバシーポリシーの行を出さない(PM 決定)。審査メモの処理時間は TestFlight で計測してから埋める | 提出前に、説明文・アプリ内のすべてのリンクを開く。5 章 9 の検索で、埋めていない印が 0 件であることを確かめる |
| **2.1(b) App 内課金の確認** | 課金の商品が完成していて、審査担当から見えて、動くこと。見つからない商品があれば審査メモで説明 | — 初版は対象外(**無料・課金なしに決定**、Owner 2026-12-19) | 課金を入れる版で、審査メモに購入画面への行き方を足す。Sandbox で購入・復元を試す |
| **2.1 審査用の素材** | (このアプリ固有)審査用の端末の「写真」に動画が無いと、機能を試せない | ✅ 実装済み(新しい画面でも残す) | ホームのボタン「サンプルで試す」(ホームのコマの絵を押しても同じ)。見本の動画 3 本(各 7 秒、1920×1080)をその場でコードで描いて作る(同梱のファイルではない。第三者の素材なし)。CI のテストでサンプル 3 本から完成動画ができることを確認済み |
| **2.3.1 正確な説明** | 新しい機能は審査メモで具体的に説明する。説明文に無い機能・言い切れないことを書かない | ✅(2026-12-27) | 説明文・審査メモの画面の言葉を d96b6d3 のコードの文字と見比べた(`APP_STORE_LISTING.md` 4.1 の表に 🟡 なし)。字幕は「対応する端末で」の条件をプロモーションテキスト・説明文・スクリーンショットの注記のすべてに付けた。BGM の良さは言わない(だれも聴いていない)。説明文の長さは「最長」「素材が少ないと短くなります」、切り抜きは「できるだけ縦いっぱいに」と書き、いつでも本当になる言い方にした(`APP_STORE_LISTING.md` 4 章・4.2) |
| **2.3.3 スクリーンショット** | アプリを使っている画面を見せる(タイトルの絵・ログイン画面・スプラッシュだけは不可) | ✅ 作った(未提出) | v1: iPhone 6 枚・iPad 5 枚(`APP_STORE_LISTING.md` 9 章)。どれも screens-v4 の本物の画面を縮小しただけで、UI を描き足していない。iPad の組は iPad の画面だけ。見出しはどれも今のビルドでできること。字幕が写る 4 枚には「※画面の字幕は表示例です」(見本の字幕のため)、字幕の見出しには使える条件の注記。場面と合わない見本の字幕(20_frame_sns_subtitle)は使わない。**残り**: 実機で日本語の会話の動画から字幕が付くのを確かめたら、本物の字幕の画面に差し替えるかを決める(差し替えなくても注記があれば正確) |
| **2.3.1 字幕の表示例**(このアプリ固有) | スクリーンショットの内容が実際の動作と違うと受け取られないか | ✅(注記と審査メモ) | 字幕の文字は UI テストが入れた見本(サンプルに会話が無く、シミュレーターに端末内の日本語音声認識が無いため)。焼き込み・縁取り・字幕を直す画面は本物。画像に注記、審査メモにも「Subtitle text shown in the App Store screenshots is illustrative」 |
| **4.1 まね(Copycats)** | 他のアプリのアイコン・名前・見た目をまねない。人気アプリに似せて誤解させない | ✅(2026-12-27 の確認、アイコンは 2026-12-29 に確認し直し) | **アイコンはオーナー自身のデザイン**(2026-12-29 オーナーが原画を渡し「アイコンはこれにしてください ピクセル単位で再現すること」。原画の角丸の板の内側を切り出しただけで描き直していない。`IOS_APP.md`「アプリアイコンをオーナーの原画に」)。形は、暗い茶色の地に、生成りから柿色へ変わるフィルムの帯が輪になって再生の三角を囲む立体の形。2026-12-29 に知られた動画アプリのアイコンと見比べた(知識と画像の検索。似た図柄の検索で特定のアプリは見つからず、「フィルム+再生」の汎用の素材だけ): YouTube(赤い角丸に白い ▶)・Google Play ムービー&TV(平らな赤い ▶ にフィルムの穴、2021 年に終了)・Plex(暗い地に黄色〜橙の山形)・VLC(コーン)・Infuse・iMovie・Clips・CapCut・InShot・VN とは、色・形・作りが違い、まねにはならないと判断(法的な判断ではない)。最も近い考え方は Google Play ムービーの「フィルムの ▶」だが、色(赤 1 色・平ら)と形(三角そのものがフィルム)が違う。前の案(コマ 3 枚を帯で束ねる形・最初の ▶ の案)は使わない。画面の色はオーナーの原画の黒の地+柿色の光(2026-12-29 から。前は生成り+柿色)。説明文・キーワード・スクリーンショットに他のアプリの名前なし(`grep` で確認、5 章 10)。デザインの参考にした他のアプリからは原則だけを取り、見た目・素材は使っていない(DESIGN_SPEC 2 章)。名前は無料の簡易な商標の確認のみ(2 章、法的な判断ではない) |
| **2.3.7 名前・キーワード** | 固有の名前、30 文字まで。商標・人気アプリ名・価格の語を詰め込まない。サブタイトルで検証できない主張をしない | ✅ 「Clipwrap - 撮った動画をAIで1本に」(23 文字、Owner 決定 2026-12-23)。サブタイトル「選ぶだけで1本に。会話は字幕に、登録不要」(20 文字)は検証できない主張なし | `APP_STORE_LISTING.md` 1・2・5 章。キーワード・説明文・プロモーションテキストに他社名・名前の語が無いこと、キーワードが 100 バイト以内(98 バイト)を確認済み |
| **2.5.1 公開の API だけ**(このアプリ固有) | 公開されている API だけを使う。非公開の API・仕組みを使わない | 🟡 低い危険(PM の判断) | `NSClassFromString`・`dlopen`・`value(forKey:)` などの非公開の API の使い方は無い(2026-12-29 に `App/`・`VAECore/Sources/` を検索)。ただ、できあがりの「写真で見る」が「写真」アプリを開くのに `photos-redirect://`(Apple が文書にしていない URL)を使っている(`ResultView.swift`)。多くのアプリが使っていて、これで止められた話は少ないが、Apple の公開の仕組みではない。止められたら、ボタンを外すか「写真に保存しました」の知らせだけにする。`App-Prefs:` のような設定アプリの非公開の URL は使っていない(許可の拒否の知らせは文で案内するだけ) |
| **3.1.1 App 内課金** | 機能の解放は App 内課金で行う(ライセンスキー・QR などの独自の方法は不可)。**復元できる購入には復元の仕組み** | — 初版は課金なし(課金を入れる版から) | `PRICING_ONDEVICE.md` 4 章。「購入を復元」ボタンがあり、別の端末で復元できることを Sandbox で試す |
| **3.1.2(a) 自動更新の購読** | 継続して価値を提供する。期間は 7 日以上、利用者のすべての端末で使える。SNS 投稿などの追加の作業を条件にしない | 🟡 ❓ | 端末内の機能の解放が「継続した価値」と認められるかは未確認 → 買い切りも用意(`PRICING_ONDEVICE.md` 5 章)。購入は同じ Apple アカウントの端末で復元できる |
| **3.1.2(c) 購読の情報** | 購読を求める前に、価格で何が得られるかを明示。Schedule 2 の条件を伝える | 🟡 | 購入画面に、名前・期間・価格・内容を表示する(下の Schedule 2) |
| **Schedule 2 の 3.8(b)** | 購読の名前、期間、価格(必要なら単位あたりの価格)をはっきり示す。**プライバシーポリシーと利用規約へのリンクをアプリ内で見られるようにする** | 🟡 | 購入画面と設定画面にリンク。`TERMS.md` |
| **購読のページの推奨**(Auto-renewable Subscriptions) | 登録画面に、購読の名前と期間・内容、**更新時の価格を目立たせる**、**既存の購読者が復元する方法**。アプリと App Store の情報に利用規約とプライバシーポリシーへのリンク。無料体験は期間と終了後の金額 | 🟡 | 購入画面のスクリーンショットで項目を確認する |
| **4.2 最低限の機能** | Web の焼き直しでない、アプリらしい機能と価値 | 🟡 | 複数の動画の解析・自動編集・書き出しを端末内で行う。無料でも複数の動画を使える(`PRICING_ONDEVICE.md` 2 章) |
| **5.1.1(i) プライバシーポリシー** | App Store Connect の欄と**アプリ内の分かりやすい場所**にリンク。何を集め、どう使い、どう保存・削除するか、同意の取り消し・削除の依頼の方法 | 🟡 本文は最終の下書き(`pages/privacy-policy.md`)、👤 公開の OK 待ち。アプリは URL が無い間はプライバシーポリシーの行を出さない(PM 決定) | **提出のビルドでは URL を入れ、行が出ていること**(アプリ内のリンクが要るため。`APP_STORE_LISTING.md` 10 章の L4、5 章 6) |
| **5.1.1(ii) 許可** | データを集めるなら同意を得る。有料の機能を、データへのアクセスの許可を条件にしない。**許可の文言は使い方を明確に** | ✅(実装) | 集めない。許可は 2 つだけ: 写真への**追加のみ**(「写真に保存」を押したとき)と**音声認識**(「細かい設定」の「会話を字幕にする」がオンで「1本にまとめる」を押したとき、端末内の認識が使える端末だけ。`EditorModel` の `SpeechDetector.onDeviceAvailable && !authorized` のときだけ求める)。スクリーンショット・プロモーションテキストの「端末の外に出しません」「登録なし」は、通信のコード・アカウントの機能が無いこと(`APP_STORE_LISTING.md` 4.1)と、字幕の `requiresOnDeviceRecognition = true` が根拠。写真の読み取りの許可は外した(`PRIVACY.md` 2 章) |
| **5.1.1(v) アカウント** | アカウント中心の機能が無ければ、ログインなしで使えること。アカウントを作れるなら、アプリ内で削除できること | ✅(設計) | アカウントは無い |
| **5.1.2(i) データの利用と共有** | 許可なく個人のデータを使い・送り・共有しない。**第三者の AI と共有する場合は明示し、明確な許可を得る**。トラッキングは ATT で許可 | ✅(設計) | 端末内の AI だけ。外部の AI(LLM の API)を使う場合は、この項目と App のプライバシーの答えを見直す(ROADMAP 2-9 は比較実験のみで、製品には入れない) |
| **5.1.2(ii) 目的外の利用** | 集めた目的と違う使い方をしない | ✅(設計) | 「良かった / 微妙」の評価は端末内の好みの学習だけに使う |
| **App のプライバシー(栄養ラベル)** | 端末内だけの処理は「収集」に当たらない | 🟡 | `PRIVACY.md` 1 章。提出前に、通信と SDK が無いことを確かめる |
| **プライバシーマニフェスト** | 理由が必要な API の理由を書く。書かないと受け付けられない(2024-05-01 以降、ITMS-91053) | ✅(実装・CI で毎回確認) | `App/PrivacyInfo.xcprivacy`: トラッキングなし・収集なし・理由が必要な API は 空き容量 `E174.1`・ファイルの日時 `3B52.1`/`C617.1`・起動からの時間 `35F9.1`(2026-12-29、iOS 53eb795。それまでは空で、2026-12-28 の空き容量の確認の追加で足りなくなっていた)。`ios/ci/check_release_compliance.py` が、コード・Release の実行ファイル(記号と文字列)から API を探してマニフェストと突き合わせる(iOS の CI と、TestFlight に送る前)。`PRIVACY.md` 3 章 |
| **5.2 / 5.2.1 知的財産** | 自分で作ったか、使用の許諾を得た内容だけを入れる。第三者の商標・著作物を許可なく使わない | 🟡 ❓ | 2 章の権利の台帳 |
| **5.2.1 / 4.1 他社の印(シェアするの Instagram・TikTok・YouTube、2026-12-31)** | 他社の商標・印は、その会社の決まりの範囲でだけ使う。提携・推薦があるように見せない | 👤 ❓(提出の前に差し替え) | iOS「シェアする」(オーナーの原画 EditB-owner-mock.jpeg「これも再現して」)の 3 つの行の印は、**今はオーナーの原画から切り出した画像**(`OwnerLogoInstagram`・`OwnerLogoTikTok`・`OwnerLogoYouTube`、`ios/tools/owner_screens.py`)。各社の公式の素材の置き場(Meta のブランドリソース・TikTok のブランドガイドライン・YouTube のブランドリソース)はこの開発の環境から開けなかった。**原画の印は公式の素材そのものかが確かめられない**(縮んだ画像・形の細部が違う可能性)。提出の前に: (1) Owner か担当が各社の公式の「共有のボタン」用の印をダウンロードして、同じ名前の画像に差し替える、(2) 各社の決まりを原文で確かめる(一般に: 形・色を変えない・回さない・まわりに余白・最小の大きさ・名前の綴り「Instagram」「TikTok」「YouTube」・提携や推薦があるように見せない)。アプリは各社の SDK・API を使わず、自分で投稿しない(写真に保存して、Instagram は公開された `instagram://library?LocalIdentifier=` で開く、TikTok・YouTube は iOS の共有の画面)。説明文・スクリーンショットに他社の名前・印を出すか(2.3.7・4.1)はこの行と一緒に決める(今のストアのスクリーンショット v1 にシェアするの画面は無い)。`IOS_APP.md`「シェアする・AIに再編集を依頼をオーナーの原画に」 |
| **5.2.3 音声・動画のダウンロード** | 第三者(Apple Music・YouTube など)のメディアを、許可なく保存・変換・ダウンロードする機能を入れない | ✅(設計) | 入力は利用者の「写真」の動画だけ。Apple Music の曲を BGM に使う機能は入れない |
| **輸出規制(暗号)** | 暗号を使わないか、免除される暗号だけなら `ITSAppUsesNonExemptEncryption` を `NO`。OS の暗号(HTTPS など)は通常は免除 | ✅(実装) | `project.yml` に `ITSAppUsesNonExemptEncryption: false` がある。3 章 |
| **年齢制限** | 質問に答える | 🟡 | `APP_STORE_LISTING.md` 7 章(見込み 4+) |
| **EU の事業者(DSA)** | EU で配信する場合、事業者なら住所・電話・メールを商品ページに表示。EU で配信しなくても、事業者かどうかの申告は必要 | 👤 | **日本だけで配信に決定**(Owner 2026-12-19)。事業者かどうかの申告は必要(`OWNER_ACTIONS.md` ②-3) |

## 2. 権利の台帳(5.2)
| 対象 | いまの状態 | 製品に入れる条件 | 状態 |
|---|---|---|---|
| **BGM** | アプリの BGM は、コードで音を合成して作る(`VAECore` の MusicSynth。Python 版 `music.py` の移植。外部の音源ファイル・サンプルを使わない。和音の進行は一般的なもの) | 自前のコードで合成する音楽は、運営者が権利を持つ見込み(**法的な確認はしていない**)。合成の BGM で出すことはチームで決めた(有料のライブラリは使わない) | 🟡 ❓ |
| BGM(代案) | CC0 の候補は未取得・未試聴。有料のライブラリ(TunePocket の Extended $999、Epidemic Sound の Partner API)は契約が必要で、AI の利用に関する条項に懸念がある(`../BGM_LICENSE.md`) | 使わない(使うなら有料の契約で Owner の承認が必要) | — |
| **字幕・タイトルのフォント** | アプリは**iOS のシステムのフォント**(`UIFont.systemFont`。日本語はヒラギノ角ゴ。字幕は太字、「ゆったり」のタイトルは細字)で文字を画像にし、完成動画に焼き込む(`App/Pipeline/TextOverlay.swift`)。フォントのファイルは同梱しない | iOS の標準フォントで描いた文字を、利用者の動画に焼き込んで書き出してよいかは**未確認**(Apple のソフトウェア使用許諾の原文を読めていない)。確認できなければ、Noto Sans CJK(SIL Open Font License の見込み、原文は未確認)を同梱し、謝辞にライセンスの文を入れる案 | ❓ |
| **映像の理解のモデル** | アプリは iOS 標準の Vision だけ(顔、画像の分類、特徴量、iOS 18 以上の美しさの評価)と SoundAnalysis の内蔵の分類器。CLIP などのモデルの重みは入れていない | 第三者のモデルは無い。検証用の OpenCLIP(研究用のモデルカード)は Python 版だけで、製品には入らない | ✅ |
| **文字起こし** | アプリは iOS 標準の音声認識(`SFSpeechRecognizer`、ja-JP、端末内の認識だけ)。Whisper / ReazonSpeech は Python 版の検証だけ | 第三者のモデルは同梱しない | ✅ |
| **スクリーンショット・サンプル動画の映像** | アプリが CoreGraphics で描く 3 本(海の夕暮れ・公園・夜の街)と、コードで合成する環境音(`SampleVideoMaker`)。人は写らない | 自前で作ったもの。スクリーンショットもこれで撮る | ✅ |
| **アプリ名** | 「Clipwrap - 撮った動画をAIで1本に」(ホーム画面の名前「Clipwrap」、Owner 2026-12-23「ClipwrapでOK」)。前の「ツムギ」「ヨイン」は J-PlatPat(2026-12-19)で同じ読みの登録が第 9 類・第 42 類にあり見送った。Clipwrap は J-PlatPat の称呼(単純・類似)× 11C01/42X11 と全区分で第 9 類・第 42 類に同じ・近い読みなし、USPTO 0 件、WIPO で 9・42 類の生きている同名なし、同名の App Store アプリなし(`NAME_SEARCH_2026-12-20.md` 13〜17 章)。無料の簡易な検索で、法的な判断ではない。表示名は iOS 25d8db2 で「Clipwrap」 | App Store Connect で名前が使えなければ予備「Tidyclip」。海外展開や出願をするなら弁理士への確認を勧める(有料、今はしない) | ✅ |

## 3. 輸出規制(暗号)の答え
Apple の説明(出典 3): 「アプリ(リンクする第三者のライブラリを含む)が暗号を使わないか、輸出の書類の要件が免除される暗号だけを使うなら `NO`」。「OS に組み込まれた暗号(`URLSession` の HTTPS など)は通常、書類の提出が免除される」。「免除される暗号を使う場合は、代わりに米国政府への年次の自己分類報告が必要な場合がある」。

- このアプリは自前の通信をせず、独自の暗号も実装しない。課金は Apple の StoreKit(OS の機能)。
- **答え(案): `ITSAppUsesNonExemptEncryption` = `NO`**(Info.plist に書き、提出のたびの質問を省く)
- 年次の自己分類報告が、このアプリ(自前の暗号も通信も無い)で必要かは**未確認**。App Store Connect の質問の流れで確かめる。

## 4. 審査用のメモ(App Review Information の「Notes」、案)
アプリの画面は日本語だけ(`project.yml` の `developmentLanguage: ja`、英語の表示は無い)。審査担当が画面を探せるように、**ボタンの日本語の文字をそのまま引用し、英語の意味を添える**。
- 画面の流れと文言は、デザイン v4 のあとのビルド(iOS d96b6d3、2026-12-27)のコードから写した。**提出のビルドで画面の言葉が変わっていたら、写し直す**(5 章 5)。
- `<PROCESSING_TIME>`・`<TEST_DEVICE>` は、TestFlight の実機で 1 分の素材を処理した時間と、その端末の名前で埋める。**提出前に必ず埋める**(5 章 9 の検索で確かめる)。

```
This app edits the user's own videos entirely on device. No account or login
is required, and the app does not send any data to a server. The UI is in
Japanese only; the Japanese labels below are exactly as they appear on screen.

About "AI": in this app, "AI" means Apple's on-device frameworks (Vision,
SoundAnalysis and Speech) used to pick scenes from the user's own videos and
to make subtitles from speech. The app does not generate images, video or
people, and there is no in-app community or content shared between users.

How to test:
1. Home: tap "動画を選ぶ" (Choose videos) and select one or more videos (up to
   30) in the system photo picker. If the review device has no videos, tap
   "サンプルで試す" (Try with samples): the app draws three 7-second
   1920x1080 sample clips on the device.
2. Prepare ("仕上がりを選ぶ" / "サンプルで試す"): pick a style card - "Vlog",
   "SNS用（縦）" (vertical 9:16, up to 30 s, shorter if there is little
   footage) or "ゆったり" (Relaxed: longer scenes joined with soft cross-fades).
   Optional switches are under "細かい設定" (Details): "会話を字幕にする"
   (Add subtitles from speech) and "最初に撮影日を出す" (Show the recording
   date at the start; not for SNS). Then tap "1本にまとめる" (Make one video).
3. Working: a progress bar is shown; "中止" (Cancel) stops it.
   Processing takes about <PROCESSING_TIME> for 1 minute of footage on
   <TEST_DEVICE>.
4. Result ("できあがり"): the video plays. Available actions:
   - "写真に保存" (Save to Photos; asks for add-only Photos permission) and
     "共有" (Share, the system share sheet).
   - "SNS用（縦）も作る" (Also make a vertical SNS version): makes a 9:16
     version from the same analysis, without analysing the videos again.
   - "音楽" (Music): "おまかせ" (Auto: music generated by the app on device)
     or "音楽なし（元の音だけ）" (No music, original sound only).
   - "AIが選んだ場面" (Scenes chosen by AI): lists the scenes used and why
     each was chosen; "外す" (Remove) a scene, then "反映する" (Apply) makes
     the video again.
   - "字幕を直す" (Edit subtitles): each subtitle can be corrected or removed,
     then "反映する" (Apply) exports the video again with the same scenes.

Subtitles: subtitles appear only for Japanese speech, and only on devices that
support on-device Japanese speech recognition. Otherwise the video is made
without subtitles and a notice is shown. The sample videos contain no speech,
so they get no subtitles and "字幕を直す" does not appear for them. Subtitle
text shown in the App Store screenshots is illustrative.

Permissions:
- Photos: add-only, requested only when "写真に保存" is tapped. The app does not
  ask for read access; videos are chosen with the system photo picker.
- Speech recognition: requested when "1本にまとめる" is tapped with
  "会話を字幕にする" on, and only on devices that support on-device Japanese
  recognition. Recognition runs on device only (requiresOnDeviceRecognition).

There are no in-app purchases or ads in this version.
```
- 初版は無料・課金なしに決まったので、最後の 1 行はそのまま使う。課金を入れる版では、購入画面への行き方と「購入を復元」の場所に置き換える。
- 審査担当の言語は**未確認**なので英語で書く。

### 4.1 画面の言葉の確認(2026-12-27、iOS d96b6d3 のコードと screens-v4。提出のビルドでもう一度)
| 項目 | 確かめたこと | 結果 |
|---|---|---|
| ホーム | 「動画を選ぶ」「サンプルで試す」(前の文書の「サンプル動画で試す」は誤り、直した)、右上の「このアプリについて」 | ✅ |
| 準備 | 題「仕上がりを選ぶ」(サンプルのときは「サンプルで試す」)、カード Vlog / SNS用（縦）/ ゆったり、「細かい設定」の中の「会話を字幕にする」「最初に撮影日を出す」、主ボタン「1本にまとめる」(前の「AI で編集する」は誤り、直した) | ✅ |
| 処理中 | 進み具合の帯と「中止」、確認「作るのを中止しますか？」 | ✅ |
| できあがり | 「写真に保存」「共有」、道具のタイル「SNS用（縦）も作る」(縦の画面では出ない)「字幕を直す」(字幕があるときだけ)「音楽」「AIが選んだ場面」。シートの「外す」/「戻す」「反映する」「おまかせ」「音楽なし（元の音だけ）」 | ✅ |
| 最初の画面の黒 | 完成動画の最初のコマが黒くない(PM 決定) | 実機で(`IOS_APP.md` チェックリスト 1) |
| このアプリについて | ホームの右上から開く。プライバシーポリシーの行は URL を入れたビルドで出る | ✅(URL は 👤 待ち) |

## 5. 提出前の最終確認(リリース候補ごと)
1. 実機(iPhone と iPad)で、選択 → 準備 → 編集 → 再生 → 保存 → 共有が最後まで動く(TestFlight、👤 の端末)。「SNS用（縦）も作る」「音楽なし（元の音だけ）」「AIが選んだ場面」で場面を外す、も 1 回ずつ
2. 機内モードで、端末に保存された動画(iCloud だけのものは除く)と「サンプルで試す」で、編集が最後まで動く(通信していないことの確認)
3. 端末内の日本語音声認識のある実機で、字幕が付く。認識を許可しないとき・使えない端末で、字幕なしで知らせが出る
4. (課金を入れる版だけ)購入・復元・解約後の挙動・返金後の挙動を Sandbox で確かめる
5. 説明文・スクリーンショット・審査メモに、実装していない機能や、画面に無い文言が無い(`APP_STORE_LISTING.md` 4.1 の根拠の表で 🟡 が残っていないこと、4.1 の表と 4 章のボタンの文字を、そのビルドのコードと見比べる)
6. プライバシーポリシー・サポートのページが開け、提出のビルドのアプリ内にプライバシーポリシーの行(リンク)が出ている
7. Xcode のプライバシーレポートに、想定外の API・SDK が無い(Mac が無いので、代わりに `ios/ci/check_release_compliance.py` が CI で、理由が必要な API・通信・トラッキング・許可の文言を毎回確かめる)。Release のビルドにスクリーンショット用の仕掛けが入っていない(PM 決定。CI の「Release build has no screenshot/demo hooks」)。**審査に出すビルドでは** `python3 ios/ci/check_release_compliance.py --store-submission` も 0 件(アプリ内のプライバシーポリシーの URL)
7-2. 版(`project.yml` の `MARKETING_VERSION`、今は 1.0.0)が App Store Connect の提出する版と同じ。ビルド番号は TestFlight の CI の run の番号(やり直しは `番号.回数`)で、送るたびに増える
8. 権利の台帳(2 章)に ❓ が残っていない
9. **埋めていない印の検索が 0 件**。App Store Connect に貼る文(掲載情報の 0 章の表と 2〜5 章の引用・コード、審査メモ)と、公開するページで、`<[A-Z_]*>`(例 `<PRIVACY_URL>`・`<PROCESSING_TIME>`)、HTML の `&lt;…&gt;`、古い印 `[N]`・`[device]` を探す。リポジトリの最上位で:
   ```
   cd docs/autonomous-hq/release
   P='<[A-Z_]*>|&lt;[A-Z_]*&gt;|\[N\]|\[device\]'
   grep -nE "$P" pages/privacy-policy.* pages/support.*
   awk '/^## 0\./{s=1} /^## 1\./{s=0} /^## 2\./{s=1} /^### 4\.1/{s=0} /^## 5\./{s=1} /^## 6\./{s=0} s' APP_STORE_LISTING.md | grep -nE "$P"
   awk '/^## 4\./{s=1} /^### 4\.1/{s=0} s && /^```/{c=!c; next} s && c' REVIEW_CHECKLIST.md | grep -nE "$P"
   ```
   どれも何も出なければよい(2026-12-23 の時点では、`<PRIVACY_URL>`・`<SUPPORT_URL>`・`<COPYRIGHT_NAME>`・`<CONTACT_EMAIL>`・`<PUBLISH_DATE>`・`<PROCESSING_TIME>`・`<TEST_DEVICE>` が出る。これが正しい)

10. **他のアプリの名前・最上級の言い方が無い**: App Store Connect に貼る文とスクリーンショットの見出し(`store-shots/src/make_store_shots.py` の `FRAMES`)で、`No.1|ナンバーワン|最高|最強|一番|業界|唯一|CapCut|VLLO|InShot|Quik|GoPro|Splice|1SE|Clipchamp|TikTok|Instagram` などを探して 0 件(2026-12-27 に確認)
11. スクリーンショットを、提出のビルドの画面で撮り直したときは、`make_store_shots.py` で作り直し、すべて開いて見る(大きさ・透過なし・字幕の注記)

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

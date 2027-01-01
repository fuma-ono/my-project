# REVIEW_CHECKLIST — App Review の確認表(このアプリに関係する項目)

作成: 2026-12-18(UTC)/ 更新: 2027-01-01(リリース担当: iOS f527e36 の新しい画面(動画を編集する・シェアする・AIに再編集を依頼・1 コマの写真の保存)に合わせた。審査メモ(4 章)と画面の言葉の表(4.1)を書き直し、写真の許可の新しい文言をそのまま入れた。2.3.1・2.3.3(スクリーンショット v2)・2.5.1(URL スキーム)・4.2・5.1.1・5.1.2・5.2.2 の行を直した。5.2.1 / 4.1 の他社の印の行に、各社の決まりの原文(Meta・TikTok・YouTube)の要点と URL を足した)/ 2026-12-31(iOS 担当: シェアするの他社の印の行を足した)/ 2026-12-29(リリース担当: プライバシーマニフェストの行を、理由を書いた今のマニフェストと CI の確かめに合わせた。5 章の 7 に CI の確かめと --store-submission、7-2 に版とビルド番号を足した)/ 2026-12-27(デザイン v4 のビルド(iOS d96b6d3)と screens-v4 で審査メモの文言を写し直した(「サンプルで試す」「1本にまとめる」「細かい設定」「SNS用（縦）」「音楽なし（元の音だけ）」「外す」「反映する」)。スクリーンショット v1 に合わせて 2.3.3 を直し、4.1(まね)・2.3.1(字幕の表示例)・5.1 の行を足した。4.1 の表を「確かめた」に)/ 2026-12-23(チームのレビューを受けて: 審査メモを PM が決めた新しい画面の流れ(ホーム → 準備 → 処理中 → できあがり)に合わせて書き直し、「AI」が何を指すか・字幕が出る条件を書き足した。`[N]`・`[device]` を、提出前に必ず埋める印に変えた。提出前の検索の確認(5 章 9)を足した)/ 2026-12-19(Owner の決定(名前・無料・日本のみ)とマイルストーン 4 に合わせた)/ 担当: リリース準備
基準: App Review Guidelines(ページの表示は「Last Updated: October 16, 2026」、2026-12-18 に取得)。**要約は原文の言い換え。判断に迷うときは原文を読む。**
状態の記号: ✅ 対応済み / 🟡 設計済み・実装待ち(iOS) / ⬜ 未着手 / 👤 Owner の作業・判断が必要 / ❓ 未確認

## 1. 確認表
| 項目 | 求められること(要約) | 状態 | どう確かめるか |
|---|---|---|---|
| **2.1(a) 完成度** | 審査に出すのは最終版。仮の文・空のサイト・動かない URL を残さない。ログインがあればデモのアカウント | 🟡 ログインは無い。プライバシーポリシー・サポートのページは最終の下書きあり(`pages/`)、未公開(👤 公開の OK・問い合わせのアドレス)。アプリは URL が無い間、プライバシーポリシーの行を出さない(PM 決定)。審査メモの処理時間は TestFlight で計測してから埋める | 提出前に、説明文・アプリ内のすべてのリンクを開く。5 章 9 の検索で、埋めていない印が 0 件であることを確かめる |
| **2.1(b) App 内課金の確認** | 課金の商品が完成していて、審査担当から見えて、動くこと。見つからない商品があれば審査メモで説明 | — 初版は対象外(**無料・課金なしに決定**、Owner 2026-12-19) | 課金を入れる版で、審査メモに購入画面への行き方を足す。Sandbox で購入・復元を試す |
| **2.1 審査用の素材** | (このアプリ固有)審査用の端末の「写真」に動画が無いと、機能を試せない | ✅ 実装済み(新しい画面でも残す) | ホームのボタン「サンプルで試す」(ホームのコマの絵を押しても同じ)。見本の動画 3 本(各 7 秒、1920×1080)をその場でコードで描いて作る(同梱のファイルではない。第三者の素材なし)。CI のテストでサンプル 3 本から完成動画ができることを確認済み |
| **2.3.1 正確な説明** | 新しい機能は審査メモで具体的に説明する。説明文に無い機能・言い切れないことを書かない | ✅(2027-01-01、f527e36)・🟡 1 つ | 説明文・プロモーションテキスト・審査メモの画面の言葉を f527e36 のコードの文字と見比べた(`APP_STORE_LISTING.md` 4.1 の表)。新しい機能の書き方: カット(0.1 秒きざみ)、音楽は「アプリが作る音楽の雰囲気」(曲の一覧は無い)、**言葉での依頼は「決まった言い方を端末の中で読み取る」「読み取れなかった所は画面に出す」**(AI のモデルではない。審査メモの「About \"AI\"」にも書いた)、共有は「iOS の共有の画面から」(投稿はしない)。字幕は「対応する端末で」の条件をプロモーションテキスト・説明文・スクリーンショットの注記に付けた。BGM の良さは言わない(だれも聴いていない)。**🟡 残り**: できあがりの行の補足「カットやテキスト追加など」(オーナーの原画の文言)は、好きな文字を足す機能が無い。スクリーンショットの iPhone 1・iPad 1 に写る。変えるならオーナーに(`APP_STORE_LISTING.md` 10 章 L10)。同じく「AIに再編集を依頼」の下の文「AIが最適な編集を行い、別の動画として作成します」は原画の文(場面の選び直しは解析の結果、文の依頼は決まりの読み替え)。審査メモで中身を説明したので、止められる見込みは低いと判断 |
| **2.3.3 スクリーンショット** | アプリを使っている画面を見せる(タイトルの絵・ログイン画面・スプラッシュだけは不可) | ✅ 作った(未提出) | **v2(2027-01-01)**: iPhone 9 枚・iPad 6 枚(`APP_STORE_LISTING.md` 9 章、`/mnt/project-files/vae-eval/store-shots-v2/`)。どれも iOS f527e36 の CI の本物の画面を縮小しただけで、UI を描き足していない。iPad の組は iPad の画面だけ。見出しはどれも今のビルドでできること。**シェアするの画面は使わない**(他社の印・名前が写るため。下の 5.2.1 の行)。字幕が写る 1 枚(iPhone 6)に「※画面の字幕は表示例です」と使える条件、言葉での依頼の 2 枚に「※決まった言い方だけを読み取ります」。**残り**: 実機で日本語の会話の動画から字幕が付くのを確かめたら、本物の字幕の画面に差し替えるかを決める。L10 が直ったら作り直す(L11 は iOS 856f863 で直り、2027-01-02 に iPhone 4・5・7、iPad 3・4 を作り直した) |
| **2.3.1 字幕の表示例**(このアプリ固有) | スクリーンショットの内容が実際の動作と違うと受け取られないか | ✅(注記と審査メモ) | 字幕の文字は UI テストが入れた見本(サンプルに会話が無く、シミュレーターに端末内の日本語音声認識が無いため)。焼き込み・縁取り・字幕を直す画面は本物。v2 で字幕が写るのは iPhone 6(字幕を直す)だけで、その画像に注記。審査メモにも「Subtitle text shown in the App Store screenshots is illustrative」 |
| **4.1 まね(Copycats)** | 他のアプリのアイコン・名前・見た目をまねない。人気アプリに似せて誤解させない | ✅(2026-12-27 の確認、アイコンは 2026-12-29 に確認し直し) | **アイコンはオーナー自身のデザイン**(2026-12-29 オーナーが原画を渡し「アイコンはこれにしてください ピクセル単位で再現すること」。原画の角丸の板の内側を切り出しただけで描き直していない。`IOS_APP.md`「アプリアイコンをオーナーの原画に」)。形は、暗い茶色の地に、生成りから柿色へ変わるフィルムの帯が輪になって再生の三角を囲む立体の形。2026-12-29 に知られた動画アプリのアイコンと見比べた(知識と画像の検索。似た図柄の検索で特定のアプリは見つからず、「フィルム+再生」の汎用の素材だけ): YouTube(赤い角丸に白い ▶)・Google Play ムービー&TV(平らな赤い ▶ にフィルムの穴、2021 年に終了)・Plex(暗い地に黄色〜橙の山形)・VLC(コーン)・Infuse・iMovie・Clips・CapCut・InShot・VN とは、色・形・作りが違い、まねにはならないと判断(法的な判断ではない)。最も近い考え方は Google Play ムービーの「フィルムの ▶」だが、色(赤 1 色・平ら)と形(三角そのものがフィルム)が違う。前の案(コマ 3 枚を帯で束ねる形・最初の ▶ の案)は使わない。画面の色はオーナーの原画の黒の地+柿色の光(2026-12-29 から。前は生成り+柿色)。説明文・キーワード・スクリーンショットに他のアプリの名前なし(`grep` で確認、5 章 10)。デザインの参考にした他のアプリからは原則だけを取り、見た目・素材は使っていない(DESIGN_SPEC 2 章)。名前は無料の簡易な商標の確認のみ(2 章、法的な判断ではない) |
| **2.3.7 名前・キーワード** | 固有の名前、30 文字まで。商標・人気アプリ名・価格の語を詰め込まない。サブタイトルで検証できない主張をしない | ✅ 「Clipwrap - 撮った動画をAIで1本に」(23 文字、Owner 決定 2026-12-23)。サブタイトル「選ぶだけで1本に。会話は字幕に、登録不要」(20 文字)は検証できない主張なし | `APP_STORE_LISTING.md` 1・2・5 章。キーワード・説明文・プロモーションテキストに他社名・名前の語が無いこと、キーワードが 100 バイト以内(92 バイト、2027-01-01)を確認済み |
| **2.5.1 公開の API だけ・2.5.x URL スキーム**(このアプリ固有) | 公開されている API だけを使う。非公開の API・仕組みを使わない | 🟡 低い危険(PM の判断) | `NSClassFromString`・`dlopen`・`value(forKey:)` などの非公開の API の使い方は無い(2026-12-29 に `App/`・`VAECore/Sources/` を検索)。**外へ開くアドレスは 2 つだけ**(2027-01-01、f527e36 で `URL(string:` を検索): (1) `photos-redirect://`(できあがりとシェアするの「写真で見る」。Apple が文書にしていない URL。多くのアプリが使っていて、これで止められた話は少ないが、公開の仕組みではない。止められたら、ボタンを外すか「写真に保存しました」の知らせだけにする)、(2) `instagram://library?LocalIdentifier=<保存した動画の目印>`(シェアするの Instagram の行)。(2) は iOS の公開の API(`canOpenURL`・`open`)で他社のアプリを開くだけで、Apple の非公開の API ではない。`LSApplicationQueriesSchemes` は `instagram` の 1 つだけ(`canOpenURL` で問い合わせる口を宣言する決まり。`ci/check_release_compliance.py` が決めた口だけかを確かめる)。**ただし Meta の今の開発者向けの文書には `instagram://library` の記述が無い**(2027-01-01 に読んだ「Sharing to Feed」は iOS では `UIDocumentInteractionController`(写真、`.ig` の拡張子)とユニバーサルリンク、「Sharing to Reels」は `instagram-reels://share` + ペーストボード + Meta のアプリ ID(登録が要る))。審査の問題ではないが、**いつ使えなくなっても不思議ではない口**。使えなくなっても、アプリは `canOpenURL` が偽なら共有の画面に切り替える(`SocialShare.plan`)が、`canOpenURL` が真のまま Instagram の中で開けない場合は確かめられていない(実機で 👤)。`App-Prefs:` のような設定アプリの非公開の URL は使っていない |
| **3.1.1 App 内課金** | 機能の解放は App 内課金で行う(ライセンスキー・QR などの独自の方法は不可)。**復元できる購入には復元の仕組み** | — 初版は課金なし(課金を入れる版から) | `PRICING_ONDEVICE.md` 4 章。「購入を復元」ボタンがあり、別の端末で復元できることを Sandbox で試す |
| **3.1.2(a) 自動更新の購読** | 継続して価値を提供する。期間は 7 日以上、利用者のすべての端末で使える。SNS 投稿などの追加の作業を条件にしない | 🟡 ❓ | 端末内の機能の解放が「継続した価値」と認められるかは未確認 → 買い切りも用意(`PRICING_ONDEVICE.md` 5 章)。購入は同じ Apple アカウントの端末で復元できる |
| **3.1.2(c) 購読の情報** | 購読を求める前に、価格で何が得られるかを明示。Schedule 2 の条件を伝える | 🟡 | 購入画面に、名前・期間・価格・内容を表示する(下の Schedule 2) |
| **Schedule 2 の 3.8(b)** | 購読の名前、期間、価格(必要なら単位あたりの価格)をはっきり示す。**プライバシーポリシーと利用規約へのリンクをアプリ内で見られるようにする** | 🟡 | 購入画面と設定画面にリンク。`TERMS.md` |
| **購読のページの推奨**(Auto-renewable Subscriptions) | 登録画面に、購読の名前と期間・内容、**更新時の価格を目立たせる**、**既存の購読者が復元する方法**。アプリと App Store の情報に利用規約とプライバシーポリシーへのリンク。無料体験は期間と終了後の金額 | 🟡 | 購入画面のスクリーンショットで項目を確認する |
| **4.2 最低限の機能** | Web の焼き直しでない、アプリらしい機能と価値 | ✅(2027-01-01) | 複数の動画の解析・自動編集・書き出しを端末内で行う。f527e36 で、できあがりの後のカット・字幕・音楽の雰囲気・場面を外す、スタイルの選び直しと言葉での依頼、1 コマの写真の保存、保存と共有が加わった。無料で全部使える(`PRICING_ONDEVICE.md` 2 章) |
| **5.1.1(i) プライバシーポリシー** | App Store Connect の欄と**アプリ内の分かりやすい場所**にリンク。何を集め、どう使い、どう保存・削除するか、同意の取り消し・削除の依頼の方法 | 🟡 本文は最終の下書き(`pages/privacy-policy.md`)、👤 公開の OK 待ち。アプリは URL が無い間はプライバシーポリシーの行を出さない(PM 決定) | **提出のビルドでは URL を入れ、行が出ていること**(アプリ内のリンクが要るため。`APP_STORE_LISTING.md` 10 章の L4、5 章 6) |
| **5.1.1(ii) 許可** | データを集めるなら同意を得る。有料の機能を、データへのアクセスの許可を条件にしない。**許可の文言は使い方を明確に** | ✅(実装、2027-01-01 に f527e36 で確かめ直した) | 集めない。許可は 2 つだけ: 写真への**追加のみ**と**音声認識**。写真の文言(`project.yml` の `NSPhotoLibraryAddUsageDescription` そのまま): 「完成した動画と、動画の中の 1 コマ（写真）を「写真」に保存するために使います。動画は端末の外に送りません。」(1 コマの写真の保存を足したので 2027-01-01 に変わった。使い方と一致: 動画の保存・シェアするの保存・1 コマの写真の保存のどれかを押したとき、`PHPhotoLibrary.requestAuthorization(for: .addOnly)`)。音声認識は「詳細設定」の「会話を字幕にする」がオンで「1本にまとめる」を押したとき、端末内の認識が使える端末だけ。スクリーンショット・プロモーションテキストの「端末の外に出しません」「登録なし」は、通信のコード・アカウントの機能が無いこと(`APP_STORE_LISTING.md` 4.1)と、字幕の `requiresOnDeviceRecognition = true` が根拠。シェアするは利用者が選んだアプリに渡すだけ(`PRIVACY.md` 1 章の条件 7)。写真の読み取りの許可は外した(`PRIVACY.md` 2 章) |
| **5.1.1(v) アカウント** | アカウント中心の機能が無ければ、ログインなしで使えること。アカウントを作れるなら、アプリ内で削除できること | ✅(設計) | アカウントは無い |
| **5.1.2(i) データの利用と共有** | 許可なく個人のデータを使い・送り・共有しない。**第三者の AI と共有する場合は明示し、明確な許可を得る**。トラッキングは ATT で許可 | ✅(設計、2027-01-01) | 端末内の AI だけ。「AIに再編集を依頼」の文の欄は、端末の中の決まった言葉の読み替えだけで、第三者の AI にも、どこにも送らない(`ReeditRequest`。通信のコード 0 件)。シェアするは利用者が押したときに、利用者が選んだアプリに渡すだけ。外部の AI(LLM の API)を使う場合は、この項目と App のプライバシーの答えを見直す(ROADMAP 2-9 は比較実験のみで、製品には入れない) |
| **5.1.2(ii) 目的外の利用** | 集めた目的と違う使い方をしない | ✅(設計) | 「良かった / 微妙」の評価は端末内の好みの学習だけに使う |
| **App のプライバシー(栄養ラベル)** | 端末内だけの処理は「収集」に当たらない | 🟡 | `PRIVACY.md` 1 章。提出前に、通信と SDK が無いことを確かめる |
| **プライバシーマニフェスト** | 理由が必要な API の理由を書く。書かないと受け付けられない(2024-05-01 以降、ITMS-91053) | ✅(実装・CI で毎回確認) | `App/PrivacyInfo.xcprivacy`: トラッキングなし・収集なし・理由が必要な API は 空き容量 `E174.1`・ファイルの日時 `3B52.1`/`C617.1`・起動からの時間 `35F9.1`(2026-12-29、iOS 53eb795。それまでは空で、2026-12-28 の空き容量の確認の追加で足りなくなっていた)。`ios/ci/check_release_compliance.py` が、コード・Release の実行ファイル(記号と文字列)から API を探してマニフェストと突き合わせる(iOS の CI と、TestFlight に送る前)。`PRIVACY.md` 3 章 |
| **5.2 / 5.2.1 知的財産** | 自分で作ったか、使用の許諾を得た内容だけを入れる。第三者の商標・著作物を許可なく使わない | 🟡 ❓ | 2 章の権利の台帳 |
| **5.2.1 / 4.1 他社の印(シェアするの Instagram・TikTok・YouTube、2026-12-31。2027-01-01 に各社の決まりを読んだ)** | 他社の商標・印は、その会社の決まりの範囲でだけ使う。提携・推薦があるように見せない | 👤 ❓(**提出の前に差し替え。TikTok は書面の許可が要る見込み**) | 今の印は**オーナーの原画から切り出した画像**(`OwnerLogoInstagram`・`OwnerLogoTikTok`・`OwnerLogoYouTube`、`ios/tools/owner_screens.py`)で、公式の素材そのものかは確かめられない。**提出の前に、各社の公式の素材に差し替え、下の決まりに合わせる**(各社の決まりの要点は 6 章。素材のファイルはまだダウンロードしていない・コミットしていない)。要点: **Instagram**(Meta)= 共有のボタンには「glyph」(アプリのアイコンの形は、端末の上でほかのアプリと並べるときとダウンロードを勧めるときだけ)、29×29 画素より小さくしない、まわりに glyph の半分の余白、形を変えない・回さない、1 色にしてよい(黒か白を勧める)、名前は「Instagram」(I は大文字、まわりの文と同じ書体・大きさ)、提携・推薦があるように見せない、Instagram を製品のいちばん目立つ所にしない。**TikTok** = 公式の logo と button のパックの素材だけを使う、描き直し・色の変更をしない、**「You must not use TikTok logos, icons, symbols, or designs without prior written permission from TikTok.」**(開発者向けの設計の決まり。TikTok for Developers に載せたアプリ向けの文だが、それ以外での使い方の決まりは見つからなかった)→ TikTok の印は、書面の許可を得るか、**印を出さず文字だけにする(または共有の画面の行「その他」にまとめる)**のが安全。**YouTube** = 決まりは YouTube API のクライアント向け(このアプリは API を使わない)。SNS の並びには「YouTube Icon」、色を変えない、デジタルでは高さ 100 画素以上(Data API の実装では Icon 12 画素まで可)、まわりに三角の大きさ以上の余白、ほかの製品との提携・推薦を思わせない、いちばん目立つ所にしない、**印は YouTube のコンテンツか YouTube の部分へのリンクにする**(このアプリの行は iOS の共有の画面を開くだけで、YouTube のアプリを直接開かない)。**チームの案(PM の判断)**: 3 つとも公式の素材に差し替えるまで提出しない。TikTok の印は許可が無ければ外す。YouTube の行は「写真に保存して共有の画面」なので、印を付けずに名前だけにするか、外して「その他のアプリで共有」にまとめる案もある。どちらもオーナーの原画から変わるのでオーナーに確かめる(`OWNER_ACTIONS.md` ②-5)。アプリは各社の SDK・API を使わず、自分で投稿しない。**ストアのスクリーンショット v2・説明文・キーワードには、3 社の名前・印を出していない**(`APP_STORE_LISTING.md` 4.2・9 章)。`IOS_APP.md`「シェアする・AIに再編集を依頼をオーナーの原画に」 |
| **5.2.2 第三者のサービス** | 第三者のサービスを使う・見せるなら、その利用規約で許されていること | ✅(設計、2027-01-01) | 他社のサービスの API・SDK・コンテンツは使わない。シェアするは、端末の中の他社のアプリを開く(Instagram)か iOS の共有の画面を開くだけで、他社のサービスに接続しない。印の使い方は下の 5.2.1 の行 |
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
- 画面の流れと文言は、2027-01-01 に iOS f527e36(オーナーの原画の画面、動画を編集する・シェアする・AIに再編集を依頼の後)のコードと CI の画面から写した(前は d96b6d3、2026-12-27)。写真の許可の文言は `project.yml` の値をそのまま入れた。**提出のビルドで画面の言葉が変わっていたら、写し直す**(5 章 5)。
- `<PROCESSING_TIME>`・`<TEST_DEVICE>` は、TestFlight の実機で 1 分の素材を処理した時間と、その端末の名前で埋める。**提出前に必ず埋める**(5 章 9 の検索で確かめる)。

```
All editing runs on device. No account, no server, no ads, no in-app
purchases. UI is Japanese only; labels below are quoted as on screen.

"AI" means Apple's on-device Vision, SoundAnalysis and Speech, used to pick
scenes and make subtitles. The request box in "AIに再編集を依頼" uses no
language model: the app matches fixed Japanese phrases on device (brightness,
colour, subtitles, date title, length, tempo, music, orientation) and lists
anything it cannot apply under "この内容は反映できません". The text is never
sent or stored. Nothing is generated (no images, video or people).

How to test:
1. Home: "動画を選ぶ" (choose up to 30 videos in the system picker), or
   "サンプルで試す" (the app draws three 7-second sample clips on device).
2. Pick a style: "Vlog", "SNS用（縦）" (vertical 9:16) or "ゆったり" (relaxed).
   "詳細設定" holds subtitles, date title, BGM and quality (1080p/720p).
   Tap "1本にまとめる". Processing takes about <PROCESSING_TIME> for 1 minute
   of footage on <TEST_DEVICE>; "中止" cancels.
3. Result ("できあがり"): tap the video to play.
   - "写真に保存": saves the video to Photos.
   - "この動画は、写真としても保存できます": saves the current frame as a photo.
   - "編集する" / "動画を編集する": tabs "カット" (drag start/end handles),
     "字幕" ("字幕を直す": edit or delete subtitles), "音楽" (auto, none, or
     3 moods of app-generated music), "その他" ("AIが選んだ場面": scenes used
     and why, "外す" removes one; date title; quality). "編集を完了する"
     exports once with all changes; "リセット" undoes them.
   - "AIに再編集を依頼": pick "ゆったり", "ナチュラル" (= Vlog) or
     "エネルギッシュ" (shorter cuts, brighter music and colour), optionally
     type a request, tap "再編集を依頼する". A new video is made from the same
     analysis; the old one is kept. "SNS用（縦）も作る" makes a 9:16 version.
   - "シェアする": "Instagramにシェア" saves to Photos, then opens Instagram
     via the instagram:// URL scheme if installed (the only entry in
     LSApplicationQueriesSchemes). "TikTokにシェア", "YouTubeにシェア" and
     "その他のアプリで共有" save and/or open the system share sheet. The app
     never posts and uses no third-party SDK or account.

Subtitles appear only for Japanese speech on devices with on-device Japanese
recognition; otherwise a notice is shown. The samples have no speech.
Subtitle text in the App Store screenshots is illustrative.

Permissions:
- Photos, add-only, asked on the first save (video or frame). Text:
「完成した動画と、動画の中の 1 コマ（写真）を「写真」に保存するために使います。動画は端末の外に送りません。」
  No read access; videos are chosen with the system picker.
- Speech recognition: asked on "1本にまとめる" when "会話を字幕にする" is on
  and the device supports on-device Japanese recognition
  (requiresOnDeviceRecognition; audio never leaves the device).
```
- 初版は無料・課金なしに決まったので、最後の 1 行はそのまま使う。課金を入れる版では、購入画面への行き方と「購入を復元」の場所に置き換える。
- 審査担当の言語は**未確認**なので英語で書く。
- 審査メモは公開されないので、審査担当が試せるように Instagram・TikTok・YouTube の行の名前をそのまま書いた(説明文・スクリーンショットには出さない)。
- **欄の上限は 4000 バイト**(App Store Connect ヘルプ「App Review information」: 「The Notes field can contain up to 4000 bytes.」、2027-01-01 に読んだ)。日本語は 1 文字 3 バイトなので、上の文は 3,152 バイト(UTF-8、2027-01-01)。印を埋めても 4000 バイトより小さいこと(5 章 9 のあとに `python3 -c "print(len(open(F).read().encode()))"` で確かめる)。前の版(英語の説明が長く、新しい画面を足すと 4,767 バイト)は上限を越えるので短くした

### 4.1 画面の言葉の確認(2027-01-01、iOS f527e36 のコードと CI の画面。提出のビルドでもう一度)
| 項目 | 確かめたこと | 結果 |
|---|---|---|
| ホーム | 「動画を選ぶ」「サンプルで試す」、右上の「このアプリについて」(`HomeView.swift`) | ✅ |
| 作る前の確認 | 題「選んだ動画で作る」/ サンプルのときは「サンプルで試す」(`PrepareView.swift` の `navigationTitle`。前の「仕上がりを選ぶ」は無くなった)、カード Vlog / SNS用（縦）/ ゆったり、「詳細設定」(前は「細かい設定」)の中の「会話を字幕にする」「最初に撮影日を出す」「BGM」「画質」、主ボタン「1本にまとめる」 | ✅ |
| 処理中 | 進み具合の帯と「中止」、「アプリを閉じると止まります」 | ✅ |
| できあがり | 「写真に保存」「編集する」、「他の操作もできます」の「AIに再編集を依頼」「動画を編集する」「シェアする」、ヒントの「この動画は、写真としても保存できます」(`ResultView.swift`)。前の「共有」・道具のタイル(「SNS用（縦）も作る」「字幕を直す」「音楽」「AIが選んだ場面」)は無くなった | ✅ |
| 動画を編集する | タブ「カット」「字幕」「音楽」「その他」、「リセット」「編集を完了する」、音楽の「おまかせ」「なし」「明るい」「おだやか」「エモーショナル」、その他の「AIが選んだ場面」「撮影日のタイトル」「画質」、場面のシートの「外す」「反映する」、「字幕を直す」(`EditVideoView.swift`・`SubtitleEditView.swift`) | ✅ |
| AIに再編集を依頼 | カード「ゆったり」「ナチュラル」「エネルギッシュ」(2027-01-02、iOS 856f863。前は「シネマ風」)、「修正したい内容を教えてください」、「再編集を依頼する」、「反映する内容」「この内容は反映できません」、いちばん下の「SNS用（縦）も作る」(`ReeditView.swift`) | ✅ |
| シェアする | 「写真に保存」「他の方法でシェア」「Instagramにシェア」「TikTokにシェア」「YouTubeにシェア」「その他のアプリで共有」「ホームに戻る」(`ShareView.swift`・`SocialShare.swift`) | ✅ |
| 最初の画面の黒 | 完成動画の最初のコマが黒くない(PM 決定) | 実機で(`IOS_APP.md` チェックリスト 1) |
| このアプリについて | ホームの右上から開く。プライバシーポリシーの行は URL を入れたビルドで出る | ✅(URL は 👤 待ち) |

## 5. 提出前の最終確認(リリース候補ごと)
1. 実機(iPhone と iPad)で、選択 → 準備 → 編集 → 再生 → 保存 → 共有が最後まで動く(TestFlight、👤 の端末)。「動画を編集する」のカット・音楽の雰囲気・場面を外す、「AIに再編集を依頼」の 3 つのスタイルと文の依頼、「SNS用（縦）も作る」、1 コマの写真の保存、「シェアする」の 4 つの行(Instagram が入っている端末と入っていない端末で、どの画面が開くか)も 1 回ずつ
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

10. **他のアプリの名前・最上級の言い方が無い**: App Store Connect に貼る文とスクリーンショットの見出し(`store-shots/src/make_store_shots.py` の `FRAMES`)で、`No.1|ナンバーワン|最高|最強|一番|業界|唯一|CapCut|VLLO|InShot|Quik|GoPro|Splice|1SE|Clipchamp|TikTok|Instagram|YouTube|シネマ|映画` などを探して 0 件(2026-12-27 に確認、2027-01-01 にスクリーンショット v2 の `FRAMES` と掲載情報の 0・2・3・4・5 章で確認し直した。審査メモ(公開されない)は除く)
11. スクリーンショットを、提出のビルドの画面で撮り直したときは、`make_store_shots.py` で作り直し、すべて開いて見る(大きさ・透過なし・字幕の注記)

## 6. 他社の印の決まり(シェアするの行。2027-01-01 に公式のページを読んだ要点)
**まだ素材のファイルはダウンロードもコミットもしていない**(決まりを読んでから決める、PM の指示)。引用は原文の英語、ほかは言い換え。判断に迷うときは原文を読む。法的な判断ではない。

### 6.1 Instagram(Meta)
- 出典: https://www.meta.com/brand/resources/instagram/instagram-brand/ 、https://about.meta.com/brand/resources/instagram/icons
- 使う素材: Meta のブランドリソースの素材だけ(「should only use the logos and screenshots found on our Brand Resource Center site」)。素材のパック(IG_brand_asset_pack_2023)は、決まりと条件に同意してからダウンロードする → **同意は Owner の名前ですること**(`OWNER_ACTIONS.md` ②-5)
- 共有のボタン: **glyph**(「If you're representing Instagram in any other way, you should use the glyph」)。アプリのアイコンの形は、端末の上でほかのアプリと並べて見せるときだけ。今のアプリの行の印(原画の切り出し)はアイコンの形(角丸の四角に色の段階)に見えるので、glyph に替える必要がありそう
- 色: 素材は黒と多色。glyph は 1 色に変えてよい(「You can change the glyph to any solid color, as long as all other aspects of its design stay the same」)。黒か白を勧める
- 大きさ・余白: 「never show the glyph smaller than 29x29 pixels」、まわりに glyph の半分の余白。形を変えない・回さない
- 名前: 「Instagram」(I は大文字、まわりの文と同じ書体・大きさ)。略さない・訳さない。印を言葉の代わりに使わない
- 提携: 提携・後援・推薦があるように見せない。Instagram を製品のいちばん目立つ所にしない。同じ所にほかの SNS を並べない(「Follow us on…」の並びは例外)→ **シェアするの画面は Instagram・TikTok・YouTube を同じ所に並べているので、この決まりに当たるかは原文で確かめる**(共有の行き先の並びを「Follow us」と同じと見てよいかは書かれていない。❓)
- 許可の申請が要るのは、放送・ラジオ・屋外広告・A4 より大きい印刷だけ。アプリの中は申請なしの見込み

### 6.2 TikTok
- 出典: https://developers.tiktok.com/doc/getting-started-design-guidelines (TikTok for Developers の設計の決まり。「TikTok Brand and Use Guidelines」を開発者向けにあてはめたもの)、https://developers.tiktok.com/doc/content-sharing-guidelines
- 要点: 公式の logo と button のパックの素材だけを使う(「Use only the official assets from the logo and button packs」)、描き直し・色の変更をしない、自分のアプリの印に TikTok の印や色を入れない、ほかの会社の印・名前と組み合わせない。**「You must not use TikTok logos, icons, symbols, or designs without prior written permission from TikTok.」**
- 共有のボタンの決まり: 載っていない(サインインのボタン「Continue with TikTok」の決まりだけ)。TikTok の「Share to TikTok」は Direct Post API(開発者の登録と審査が要る)の機能として書かれている。このアプリは API も Share Kit も使わない
- 元の「TikTok Brand and Use Guidelines」のページは、検索で tiktok.com の上に見つからなかった(二次の記事と、第三者が上げた PDF だけ。使っていない)
- **チームの見立て**: 書面の許可なしに TikTok の印を出すのは避ける。許可を取る(Owner の名前で申し込む。無料かどうか・窓口は未確認)か、**印を外して文字の行だけにする・「その他のアプリで共有」にまとめる**

### 6.3 YouTube
- 出典: https://developers.google.com/youtube/branding (YouTube API Services の Branding Guidelines。API の利用規約の一部で、「YouTube API Clients」向け)。ブランドリソース https://www.youtube.com/howyoutubeworks/resources/brand-resources/ は https://brand.youtube/ に転送され、**本文(決まり)を読めなかった**(取れたのは画像のファイル名だけ)
- 要点(API 向けの決まり): SNS の印の並びには「YouTube Icon」、YouTube の機能を示すときは YouTube のロゴ。色を変えない(「You cannot modify the colors of the YouTube logos or YouTube Icons」)。デジタルでは高さ 100 画素以上(「Keep YouTube logos and YouTube Icons at least 100px tall for digital use」。Data API の実装では Icon 12 画素まで)。まわりに三角の大きさ以上の余白。ほかの製品との提携・推薦を思わせない、いちばん目立つ所にしない。**アプリの中の印は YouTube のコンテンツか YouTube の部分へのリンクにする**
- このアプリは YouTube の API を使わないので、この決まりがそのまま当たるかは❓。ただ「100 画素以上」「リンク先は YouTube」は今の行(印は 63×49 の原画の切り出し、押すと iOS の共有の画面)と合わない
- **チームの見立て**: brand.youtube の本文を読めるまで、YouTube の印は出さない案が安全(名前だけの行にするか、「その他のアプリで共有」にまとめる)

### 6.4 まとめ(PM・オーナーに決めてもらうこと)
| 印 | 公式の素材 | 提出の前の案 |
|---|---|---|
| Instagram | Meta のブランドリソースの glyph(同意が要る) | glyph(黒か白、29 画素以上、余白)に差し替える。並べ方が決まりに合うかを原文で確かめる |
| TikTok | 公式のパック。**書面の許可が要ると書いてある** | 許可が無ければ印を外す(文字だけ、または「その他のアプリで共有」にまとめる) |
| YouTube | brand.youtube(本文を読めなかった) | 決まりを読めるまで印を外す(文字だけ、またはまとめる) |

## 出典(このとき実際に読んだページ)
1. App Review Guidelines(2.1、2.3、3.1.1、3.1.2、4.2、5.1.1、5.1.2、5.2): https://developer.apple.com/app-store/review/guidelines/
2. Schedule 2 and 3(v127、2026-10-13、3.8(b)): https://developer.apple.com/support/downloads/terms/schedules/Schedule-2-and-3-English.pdf
3. Complying with Encryption Export Regulations: https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations.md
4. Auto-renewable Subscriptions: https://developer.apple.com/app-store/subscriptions/
5. App Privacy Details: https://developer.apple.com/app-store/app-privacy-details/
6. Describing use of required reason API: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api.md
7. Manage European Union Digital Services Act trader requirements: https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/
8. Age ratings values and definitions: https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/
9. 他社の印の決まり(2027-01-01 に読んだ。6 章):
   - Meta「Instagram brand assets and guidelines」: https://www.meta.com/brand/resources/instagram/instagram-brand/
   - Meta「Instagram icons」(glyph の決まり): https://about.meta.com/brand/resources/instagram/icons
   - TikTok for Developers「Design guidelines」: https://developers.tiktok.com/doc/getting-started-design-guidelines
   - TikTok for Developers「Content Sharing Guidelines」: https://developers.tiktok.com/doc/content-sharing-guidelines
   - YouTube API Services「Branding Guidelines」: https://developers.google.com/youtube/branding
   - YouTube のブランドリソース: https://www.youtube.com/howyoutubeworks/resources/brand-resources/ (https://brand.youtube/ へ転送。本文を読めなかった)
10. Meta の Instagram への共有の文書(2027-01-01 に読んだ。2.5.1 の行): 「Sharing to Feed」 https://developers.facebook.com/docs/instagram-platform/sharing-to-feed 、「Sharing to Reels from iOS」 https://developers.facebook.com/docs/ios/sharing-to-reels-instagram/
11. App Store Connect ヘルプ「App review information」(Notes 4000 バイト): https://developer.apple.com/help/app-store-connect/reference/app-review-information

**未確認(公式の原文を読めていないもの)**: 2.5 系(ソフトウェアの要件)の各項、Noto Sans CJK のライセンスの原文、iOS 標準フォントの焼き込みの可否、年次の自己分類報告の要否、3.1.2(a) の端末内機能の購読の審査での扱い。

# OWNER_ACTIONS — Owner にしかできないこと(残りをまとめた一覧)

作成: 2026-12-18(UTC)/ 更新: 2027-01-01(② に 5「シェアするの他社の印」を足し、最後の OK を 6 に)/ 2026-12-23(残りを ① 今・② 公開の前 の 2 つにまとめ直し、短くした。前の版は git の履歴にある)/ 担当: リリース準備
Owner の方針(2026-12-18):「俺から指示をもらうのではなく、この中で完結させて 俺が欲しいのはそのできたアプリだけ」。
ここには、**Owner のアカウント・お金・公開の OK** が要るものだけを書く。ほかは全部チームで進める。

---

## Owner への依頼文(このまま送る)

楓真さんにしかできないことは、残り下の 2 つだけです。

### ① いま: 実機で試せるようにする(費用: 年 99 米ドル)
これが済めば、楓真さんの iPhone で試せる形(TestFlight)まで、チームが自動で進めます。
1. **Apple Developer Program に個人で登録する**(年 99 米ドル。円の金額は登録の画面に出ます)
   - 2 ファクタ認証をオンにした Apple アカウントと本名が要ります。個人の登録では、App Store の「販売元」に**本名が表示**されます
2. **アプリの ID と、App Store Connect のアプリを作る**(5 分ほど)
   - developer.apple.com →「Certificates, Identifiers & Profiles」→「Identifiers」→「+」→「App IDs」→「App」で、Bundle ID(Explicit)`jp.fuma.vae.aivideoedit` を登録
   - App Store Connect →「アプリ」→「+」→「新規 App」: iOS、名前「**Clipwrap - 撮った動画をAIで1本に**」(そのまま貼り付け。「すでに使われています」と出たら予備「Tidyclip - 撮りためた動画をAIで1本に」にして教えてください)、主言語 日本語、上の Bundle ID、SKU `vae-ios-001`
3. **自動でビルドを届けるための鍵を作り、GitHub に入れる**
   - App Store Connect →「ユーザとアクセス」→「統合」→「App Store Connect API」→「チームキー」で、名前 `vae-ci`、アクセス「Admin」のキーを作る(.p8 は 1 回しかダウンロードできません)
   - GitHub `fuma-ono/my-project` →「Settings」→「Secrets and variables」→「Actions」に 4 つ登録: `ASC_KEY_ID`(キー ID)、`ASC_ISSUER_ID`(発行者 ID)、`ASC_KEY_P8`(.p8 の中身を全部)、`APPLE_TEAM_ID`(「メンバーシップの詳細」の 10 文字のチーム ID)
   - **鍵はチャットに貼らないでください。** Secrets に入れればチームにも中身は見えません。キーはいつでも取り消せます
4. **iPhone に「TestFlight」アプリを入れる**(無料)。招待が届いたら、自分の動画で 1 回作って「最後までできた / 止まった」「字幕が出た / 出なかった」「だいたい何秒か」だけ教えてください

### ② 公開の前に(TestFlight で動いた後。今は不要)
1. **問い合わせ用のメールアドレス**: 無料のメールで、本名の入らない名前で作り、アドレスだけ教えてください(プライバシーポリシーとサポートのページに載せます)
2. **ページを無料の場所に公開する OK**: プライバシーポリシーとサポートのページ(本文はチームが用意済み)を、新しい公開の GitHub リポジトリ(GitHub Pages、無料)に置きます。誰でも見られる場所になるので、リポジトリは楓真さんが作るか、楓真さんの OK の後にチームが作ります。置く中身はチームが用意します
3. **著作権の表示名**: App Store の「著作権」欄に出す名前(例「2027 〇〇」。販売元と同じ名前が普通です)。あわせて、App Store Connect で持ち主しかできない入力(EU の「事業者かどうか」の申告など)があれば、答えの案をチームが用意するので入れてください
5. **「シェアする」の Instagram・TikTok・YouTube の印**(2027-01-01 に足した): 今の印は楓真さんの原画から切り出したもので、提出の前に各社の公式のものに替える必要があります。各社の決まりはチームが読みました(`REVIEW_CHECKLIST.md` 6 章)。楓真さんにお願いするのは次のどれかです
   - Instagram: Meta の公式の印(glyph)のダウンロードには、決まりへの同意が要ります。同意してダウンロードするか、チームが同意してよいか教えてください
   - TikTok: 決まりに「TikTok の書面の許可なしに印を使わない」とあります。許可を申し込むか、印を外して文字だけにするか(チームの案は、印を外す)
   - YouTube: 決まりの本文が読めなかったので、チームの案は印を外して文字だけにする
   - 印を外すと原画と見た目が変わります。よいか教えてください
6. **「公開して良い」の最後の OK**: 審査への提出と公開は、この OK の後だけ行います

---

## 決まったこと(Owner の作業は不要)
- 名前「Clipwrap - 撮った動画をAIで1本に」(2026-12-23「ClipwrapでOK」)/ 初版は無料・課金なし・広告なし、日本だけ(2026-12-19「全部OK」)
- 課金(Pro)を入れるときだけ、もう一度お願いする: 値段の OK、有料 App 契約・税・銀行口座の登録、Small Business Program(無料、手数料 15%)。値段と中身の案は `PRICING_ONDEVICE.md` 7 章
- Mac・Xcode は不要(GitHub Actions の macOS で、ビルド・テスト・TestFlight への送信をする)。スクリーンショット・審査用の映像はアプリのサンプル動画を使うので、Owner の動画は不要
- 無料の代わり: Mac があれば、登録なしで自分の iPhone に入れて試せる(毎回 Mac につなぐ必要があり、TestFlight と公開はできない)

## 根拠・注意(チーム向け)
- 費用: Apple の日本語のページに「年間登録料は、99米ドル(または現地通貨の同等額)」(出典 1・2)。円の金額は未確認。
- 個人の登録は本名が販売元に表示・2 ファクタ認証が必要(出典 3)。Bundle ID は最初のビルドの後は変えられない(出典 6)。
- App Store Connect の画面の名前(「ユーザとアクセス」「統合」など)は、この環境から画面を見ていないので未確認。API キーを「Admin」にするのは CI で署名の証明書を作るため(App Manager で足りるかは未確認)。アプリの新規作成は API ではできない見込み(未確認)なので Owner の作業にした。
- 鍵(.p8)はリポジトリにもチャットにも置かない(公開リポジトリ。`../API_KEY_SAFETY.md`)。
- EU の事業者の申告は、日本だけの配信でも必要(出典 5)。案は「事業者ではない」、最終の判断は Owner。
- ページの公開は外部への公開なので Owner の OK が要る。今のリポジトリは他の事業と同居しているので、別のリポジトリにする。

## 出典(このとき実際に読んだページ)
1. Apple Developer Program のメンバーシップ(日本語、2026-12-18 に取得): https://developer.apple.com/jp/programs/whats-included/
2. Apple Developer Program(日本語、無料アカウントの「Xcodeを使用した自分のデバイスでのアプリのテスト」、2026-12-18 に取得): https://developer.apple.com/jp/programs/
3. 登録の条件: https://developer.apple.com/help/account/membership/program-enrollment/
4. GitHub Actions の料金(公開リポジトリの標準ランナーは無料): https://docs.github.com/en/billing/concepts/product-billing/github-actions
5. EU デジタルサービス法の事業者の要件: https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/
6. App Store Connect ヘルプ「App information」: https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/

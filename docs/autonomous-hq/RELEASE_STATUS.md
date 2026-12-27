# RELEASE_STATUS

最終更新: 2026-12-27(UTC)

| 環境 | 状態 | 備考 |
|---|---|---|
| main | VAE は 2026-11-21 の PR #6・#16(Python のエンジン・ローカルの Web 版)まで | iOS(#23)・エンジン(#17・#20・#21)・公開の準備(#22)はどれも下書きで未マージ。マージは Owner の判断 |
| 開発ブランチ | iOS `claude/video-autoedit-ios-app`(PR #23、f5f6e8e)/ エンジン `claude/video-autoedit-q06-sports`(PR #21、4f36c92)/ 公開の準備 `claude/video-autoedit-release-prep`(PR #22、98e4b56) | 詳細は `HANDOVER.md` 2 章 |
| CI | `video-auto-edit-ios`(macOS)・`video-auto-edit-ci`(Linux)とも最新のコードで成功(iOS run 51900250919、エンジン run 51879891661) | macOS のランナーの取り消しは再実行で通す |
| TestFlight | **準備済み・未実行**。`claude/video-autoedit-ios-testflight` への push で送る | 秘密情報 4 つ(`ASC_KEY_ID`・`ASC_ISSUER_ID`・`ASC_KEY_P8`・`APPLE_TEAM_ID`)が無いので、送っても最初の確認で止まる |
| App Store | **未提出** | 名前「Clipwrap - 撮った動画をAIで1本に」、無料・課金なし・日本のみ。掲載情報は PR #22 の `release/APP_STORE_LISTING.md` |
| サーバー・ホスティング | **不要**(すべて端末内で処理) | 公開するのはプライバシーポリシーとサポートのページだけ(GitHub Pages の予定、Owner の OK 待ち) |

## リリースまでに Owner が要ること
1. いま: Apple Developer Program の登録(年 99 米ドル)、バンドル ID `jp.fuma.vae.aivideoedit`、App Store Connect のアプリ、API キー → 秘密情報 4 つ(PR #22 の `release/OWNER_ACTIONS.md` ①)
2. 公開の前: 問い合わせのメールアドレス、ページ公開の OK、著作権の表示名、App Store Connect の持ち主だけの入力、提出と公開の最後の OK(同 ②)

## チームが提出の前にすること
- TestFlight の実機の確認(`IOS_APP.md` のチェックリスト)と直し
- プライバシーポリシーの URL を `AppInfo.privacyPolicyURL` に入れ、アプリ内に行が出ることを確かめる
- 提出のビルドでスクリーンショットを撮り直す、審査メモの処理時間を実機の値で埋める(`release/REVIEW_CHECKLIST.md` の印をすべて埋める)

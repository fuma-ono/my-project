# BLOCKERS(障害・未解決の問題)

最終更新: 2026-12-27(UTC)。いま本当に止めているのは **B-8(Owner の Apple Developer の登録)** だけ。

| ID | 状態 | 内容 | 影響 | 必要な対応 |
|---|---|---|---|---|
| B-1 | 一部(実機待ち) | 聴感(BGM と元の音のバランス・カットの自然さ・字幕と声のタイミング)を自動では判定できない。音は数値(-16 LUFS・ピーク -3 dBFS 以下)だけで確かめた | 「完成」の最終の判定 | Owner は 1〜5 点の評価をしない(2026-12-07)・判断はチームで(2026-12-18)。TestFlight で Owner に一言だけ聞く(`IOS_APP.md` チェックリスト 14) |
| B-2 | 解決(不要) | DEV・本番のホスティング先が無い | — | v1 は端末内で処理するのでサーバーは不要(2026-12-06・12-19)。公開するのはプライバシーポリシーとサポートのページだけ(GitHub Pages、Owner の OK 待ち。PR #22 の `release/OWNER_ACTIONS.md` ②-2) |
| B-3 | v1 では対象外 | 課金・決済・アカウント | — | v1 は無料・アプリ内課金なし(Owner 2026-12-19)。課金を入れるかは v1 の後に Owner が決める(PR #22 の `release/PRICING_ONDEVICE.md`) |
| B-4 | 記録のみ | 既存 `bgm-pipeline` の `core.widen` が一部の長さで失敗する | iOS は使わない(BGM はアプリの中で合成) | bgm-pipeline は変更しない方針 |
| B-5 | 解決済み | 中断した `git fetch` の一時ファイル(約 25GB)でディスクが一杯になった | — | 以後は要るブランチだけ fetch |
| B-6 | 実機待ち | 長い動画(1 分以上)・30 本・可変フレームレートの素材での速さ・メモリ・熱 | 実機での使い勝手 | TestFlight で確かめる(チェックリスト 12) |
| B-7 | **解決**(2026-12-18) | iOS アプリには Mac と Xcode が要る | — | GitHub Actions の macOS ランナー(Xcode 26.3)でビルド・テスト・スクリーンショット・TestFlight への送信を行う(`video-auto-edit-ios`・`video-auto-edit-ios-testflight`)。Mac は不要 |
| B-8 | **未解決(Owner・有料)** | Apple Developer Program の登録(年 99 米ドル)、バンドル ID `jp.fuma.vae.aivideoedit`、App Store Connect のアプリ、API キー → GitHub の秘密情報 `ASC_KEY_ID`・`ASC_ISSUER_ID`・`ASC_KEY_P8`・`APPLE_TEAM_ID` | **実機で動かせない・TestFlight に送れない・提出できない** | Owner に依頼済み(2026-12-19、`release/OWNER_ACTIONS.md` ①)。登録されたら `claude/video-autoedit-ios-testflight` に push(`HANDOVER.md` 4 章) |
| B-9 | v1 では対象外 | App Store Server Notifications の受け先・ルート証明書(サーバーの購読の検証) | — | v1 は課金なし・サーバーなし |
| B-10 | 回避済み | 評価用の動画の取得 | — | 公開の動画(YouTube UGC Dataset、CC BY 4.0、音声なし)15 本と Owner の動画 3 本で評価(`QUALITY_REPORT_2026-12-06.md`、`eval/ugc_ledger.md`)。日本語の会話は合成音声だけで確かめた |
| B-11 | 対象外 | Sonnet 版(Claude API)の比較 | — | 製品は端末内だけで有料 API を使わない。比較実験をするなら有料 API の承認が要る(ROADMAP 6 章) |
| B-12 | v1 は解決 | BGM の音源 | — | アプリの BGM はコードで合成(`VAECore` の MusicSynth、外部の音源ファイルなし。PR #22 の `release/REVIEW_CHECKLIST.md`)。音の良さは耳で未確認(B-1) |
| B-13 | 回避済み(2026-12-06) | このクラウド環境は huggingface.co・Dropbox のダウンロード・Wikimedia・archive.org・YouTube・drive.google.com などを拒否する。Owner の環境の設定にネットワークの項目は無い | 素材・モデルの取得の経路が限られる | モデルは GitHub の公式配布から(CLIP = OpenCLIP `tools/build_clip_onnx.py`、文字起こし = ReazonSpeech `--model reazon`)。設定の変更は提案しない |

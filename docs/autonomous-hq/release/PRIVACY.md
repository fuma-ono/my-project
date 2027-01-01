# PRIVACY — プライバシー情報・プライバシーマニフェスト・許可の文言・プライバシーポリシー(案)

作成: 2026-12-18(UTC)/ 更新: 2027-01-01(リリース担当: iOS f527e36 に合わせた。写真の許可の文言が 1 コマの写真の保存を足して変わった(2 章)。シェアする(Instagram を開く・iOS の共有の画面)、AIに再編集を依頼の文の欄、動画を編集するが「データの収集なし」の答えを変えないことを 1 章に書いた)/ 2026-12-29(リリース担当: 3 章を今のコードに合わせた。理由が必要な API が 3 つ要るようになったのでマニフェストに書き(iOS 53eb795)、理由のコードを Apple の原文で確かめ、CI の確かめ方を書いた。0 章・出典 3)/ 2026-12-18(QA の指摘 R3 に合わせ、2・3 章を iOS のマイルストーン 2 のコミット 7edd660 の `project.yml` と `App/PrivacyInfo.xcprivacy` に合わせた)/ 担当: リリース準備 / 状態: **案**(1 章の条件を提出のたびに確かめる)
前提: 処理はすべて端末内。サーバー・アカウント・解析 SDK・広告 SDK・クラッシュ収集 SDK は使わない(`../DECISIONS.md` 2026-12-06)。

## 0. 結論
- App Store の「App のプライバシー」は **「データの収集なし」(Data Not Collected)** と答える。
- `PrivacyInfo.xcprivacy` は、トラッキングなし・収集データなし。**理由が必要な API は 3 つ**: 空き容量 `E174.1`・ファイルの日時 `3B52.1`/`C617.1`・起動からの時間 `35F9.1`(3 章。2026-12-29 まで空だったが、QA が 2026-12-28 に足した空き容量の確認などで要るようになった。空のままだと App Store Connect が受け付けない)。CI が毎回、コードと Release の実行ファイルで確かめる。
- 許可は 2 つだけ: **写真への追加のみ**(`NSPhotoLibraryAddUsageDescription`。完成した動画と、2027-01-01 からは動画の中の 1 コマ(写真)の保存)と**音声認識**(`NSSpeechRecognitionUsageDescription`)。動画は PhotosPicker で選ぶので、**写真の読み取りの許可(`NSPhotoLibraryUsageDescription`)は外した**。
- 字幕のための音声認識は**端末内の認識だけ**(`requiresOnDeviceRecognition = true`)。端末内の日本語モデルが無い端末では音声認識を使わず、字幕なしで知らせる。音声は Apple のサーバーにも送らない。

## 1. App Store Connect の「App のプライバシー」の答え
Apple の定義(出典 1):
- 「収集」は、データを端末の外に送り、リアルタイムの処理に必要な時間より長く、開発者や提携先が読める状態にすること。
- 「**端末の中だけで処理するデータは収集に当たらず、答える必要が無い**。そこから何かを作って端末の外に送る場合は、別に考える」。
- 「Apple が収集するデータについて、開発者は開示の責任を負わない」。

| 質問 | 答え | 根拠 |
|---|---|---|
| このアプリ(とその中の第三者のコード)はデータを収集しますか | **いいえ(データの収集なし)** | 動画・音声・編集結果・設定は端末内だけ。アプリは自前の通信をしない |
| 写真または動画 | 収集しない | 端末内で処理し、送らない |
| 購入履歴 | 収集しない | 購入は Apple が処理する(StoreKit)。アプリは購入情報を外部に送らない |
| 診断(クラッシュ・パフォーマンス) | 収集しない | 自前・第三者のクラッシュ収集 SDK を入れない。Apple 経由のクラッシュ情報(利用者が共有を許可した場合)は Apple が収集するもの |
| 使用状況(操作の記録) | 収集しない | 解析 SDK を入れない |
| トラッキング | しない | App Tracking Transparency の許可も求めない |

**この答えが成り立つ条件**(iOS 担当とレビューで毎回確かめる。破ると答えを変える必要がある):
1. アプリが `URLSession` などで自前の通信をしない(StoreKit 以外)
2. 解析・広告・クラッシュ収集・ログ送信の SDK を入れない(Firebase など)
3. 音声認識は端末内だけ(2 章)
4. 「良かった / 微妙」の評価(ROADMAP 3-6)は端末内だけで使い、外部に送らない
5. 問い合わせはアプリの外(メール)で受ける。アプリ内のフォームで送信しない
6. 「AIに再編集を依頼」の文の欄(200 字まで)は、端末の中の決まった言葉の読み替えだけに使い(VAECore `ReeditRequest`。AI のモデル・通信は使わない)、保存も送信もしない
7. 「シェアする」は、利用者が押したときに、完成した動画を「写真」に保存し、利用者が選んだほかのアプリに iOS の仕組みで渡すだけ(Instagram は `instagram://library?LocalIdentifier=<保存した動画の目印>` で開く、ほかは iOS の共有の画面)。アプリは投稿せず、各社の SDK・アカウントの連携・通信を使わない。渡した先のアプリでの扱いはそのアプリのもの(Apple の定義の「収集」は、開発者や提携先が端末の外でデータを読める状態にすることなので、利用者の操作でほかのアプリに渡すことは当たらない、と判断。**Apple の原文にこの場合の例は無い**)
8. `LSApplicationQueriesSchemes` は `instagram` だけ(`canOpenURL` で Instagram が入っているかを確かめ、入っていなければ共有の画面にする)。入っているアプリを調べて端末の外に送ることはしない

**2027-01-01 に確かめたこと(iOS f527e36)**: `App/`・`VAECore/Sources/` に `URLSession`・`import StoreKit`・`import WebKit` は 0 件。外へ開くアドレスは `instagram://library?LocalIdentifier=`(シェアする)と `photos-redirect://`(「写真で見る」で「写真」を開く)の 2 つだけで、どちらも端末の中のアプリを開くだけ。

## 2. 許可の文言(Info.plist)— アプリに実際に入っているもの
Info.plist は `project.yml` の `targets.AIVideoEdit.info.properties` から作られる(`.xcodeproj` はコミットしない)。
Apple の説明(出典 2): `PHPickerViewController`(SwiftUI では PhotosPicker)は別のプロセスで動くため、**利用者がアプリに写真ライブラリへのアクセスを許可する必要が無い**。ライブラリに追加するだけのアプリは `NSPhotoLibraryAddUsageDescription` を使う。文言が無いままアクセスするとアプリが落ちる。

| キー | アプリにあるか | 文言(`project.yml` の値そのまま) | いつ許可を求めるか(コード) |
|---|---|---|---|
| `NSPhotoLibraryAddUsageDescription` | **ある** | 完成した動画と、動画の中の 1 コマ（写真）を「写真」に保存するために使います。動画は端末の外に送りません。(2027-01-01 の `project.yml`。前は「完成した動画を「写真」に保存するために使います。動画は端末の外に送りません。」) | 次のどれかを押したとき(最初の 1 回だけ聞かれる): できあがりの「写真に保存」、「シェアする」の「写真に保存」と Instagram・TikTok・YouTube の行(先に写真に保存する)、できあがりの「この動画は、写真としても保存できます」(止めている所のコマを、動画と同じ大きさの JPEG にして足す。`EditorModel.saveStill`・`PhotoSaver.add(imageData:)`)。どれも `PHPhotoLibrary.requestAuthorization(for: .addOnly)`(`App/Pipeline/PickedMovie.swift` の `PhotoSaver`)。拒否されたら「設定アプリ →「Clipwrap」→「写真」で「追加のみ」を許可してください」と表示 |
| `NSSpeechRecognitionUsageDescription` | **ある** | 動画の中の会話を文字にして、字幕を作るために使います。音声は端末の中だけで認識し、外部に送りません。 | 「詳細設定」(2027-01-01 に「細かい設定」から名前が変わった)の「会話を字幕にする」がオンで「1本にまとめる」を押し、**端末内の日本語の認識が使える端末のときだけ**(`App/EditorModel.swift`、`SpeechDetector.requestAuthorization()`)。拒否・未対応なら字幕なしで作り、「音声認識が許可されていないため、字幕は付けていません」などを表示 |
| `NSPhotoLibraryUsageDescription`(読み取り) | **無い(外した)** | — | 動画は PhotosPicker で選ぶ。撮影日は、受け取った動画ファイルのメタデータ(`com.apple.quicktime.creationdate`、無ければ AVAsset の creationDate)から読む。**PhotosPicker で受け取ったファイルに撮影日が残るかは実機で未確認**。残らない場合はタイトルの日付が出ないか違う日になるだけで、読み取りの許可は足さない方針 |
| `NSMicrophoneUsageDescription` | 無い | — | 録音しない |
| `NSCameraUsageDescription` | 無い | — | 撮影しない |

- 会話らしい区間の検出(SoundAnalysis の内蔵の分類器)は**許可が不要**で、字幕がオフでも端末内で動く。
- 保存した動画の目印(PHAsset の localIdentifier)は、追加のみの許可でも、足したときの placeholder から受け取れる(写真の読み取りの許可は要らない)。Instagram を開くアドレスに入れるだけで、端末の外に送らない。
- **この文言は、審査メモ(`REVIEW_CHECKLIST.md` 4 章)と公開するプライバシーポリシー(`pages/privacy-policy.md` 4 章)と合わせる**(2027-01-01 に合わせた)。
- アプリは日本語だけ(英語の文言は無い)。英語の表示を足すときの文言の案: 追加のみ「Used to save your finished video, and single frames from it as photos, to Photos. Your videos never leave this device.」、音声認識「Used to turn speech in your videos into captions. Speech is recognized only on this device.」
- 許可は利用者の操作のときに求めていて、起動直後には求めない(出典 2 の勧めどおり)。
- iOS 26 以降の新しい音声認識の API(SpeechAnalyzer など)に移す場合は、許可の文言の要否を確かめ直す(**未確認**)。今は `SFSpeechRecognizer` だけ。

## 3. プライバシーマニフェスト(PrivacyInfo.xcprivacy)
- 2024-05-01 以降、理由の書かれていない「理由が必要な API」を使うアプリは App Store Connect が受け付けない(出典 3)。
- 第三者の SDK は、それぞれの SDK のマニフェストに書く必要がある(出典 3)。**外部の Swift パッケージ・SDK は使っていない**(`IOS_APP.md`「外部の Swift パッケージは使っていない」)ので、アプリのマニフェストだけでよい。

**今のアプリのマニフェスト**(`App/PrivacyInfo.xcprivacy`、iOS のコミット 53eb795 から。リソースとしてアプリに入る):
| キー | 値 |
|---|---|
| `NSPrivacyTracking` | `false` |
| `NSPrivacyTrackingDomains` | 空 |
| `NSPrivacyCollectedDataTypes` | 空 |
| `NSPrivacyAccessedAPITypes` | 下の 3 つ |

| 分類(NSPrivacyAccessedAPIType) | 使っている場所(iOS のコード) | 理由のコード | 理由のコードの意味(Apple の原文の要約) |
|---|---|---|---|
| `NSPrivacyAccessedAPICategoryDiskSpace` | `App/Pipeline/DiskSpace.swift` の `volumeAvailableCapacityForImportantUsageKey`(写真から受け取る前・書き出しの前に足りるか確かめ、足りなければ「端末の空き容量が足りません…」と出す。QA が 2026-12-28 に足した) | `E174.1` | 書き込むのに足りる空きがあるかを確かめる。空きによって利用者に見える動きが変わること。端末の外に出さない。空きの数字は画面に出さないので `85F4.1`(表示)は書かない |
| `NSPrivacyAccessedAPICategoryFileTimestamp` | `App/Pipeline/PickedMovie.swift` の `FileManager.attributesOfItem(atPath:)`(写真から受け取った動画の大きさを読むだけ。この API は Apple の一覧の `creationDate`・`modificationDate` も返すので、念のため書く) | `3B52.1`・`C617.1` | `3B52.1`: 利用者がアクセスを許したファイル(書類の選択の画面など)の日時・大きさなど。`C617.1`: アプリのコンテナの中のファイルの日時・大きさなど |
| `NSPrivacyAccessedAPICategorySystemBootTime` | `App/Pipeline/PerfStats.swift` の `DispatchTime.now().uptimeNanoseconds`(段階ごとの処理時間の計測。一覧の `systemUptime`・`mach_absolute_time()` そのものではないが、起動からの時間なので念のため書く) | `35F9.1` | アプリの中の出来事の間の経過時間を測る・タイマーの計算。端末の外に出さない |

- `UserDefaults`(`@AppStorage` を含む)と有効なキーボードの一覧は使っていない。
- 撮影日は AVFoundation の動画のメタデータ(`asset.load(.creationDate)`)で、Apple の一覧のファイルの日時の API ではない(一覧の `creationDate` は FileManager のファイルの属性)。
- 理由のコードと API の一覧は、2026-12-29 に Apple の公式ドキュメント(出典 3 の `NSPrivacyAccessedAPIType`・`NSPrivacyAccessedAPITypeReasons` のページ)の本文で確かめた。前の版の「公式の表を取得できなかった」は解消。

**毎回の確かめ(CI)**: `ios/ci/check_release_compliance.py`(テスト `ios/ci/test_check_release_compliance.py`)。
- iOS の CI の VAECore のジョブ: コード(`App/`・`VAECore/Sources/`。`#if DEBUG` の中は除く)から理由が必要な API を探し、マニフェストに理由があること・理由のコードがその分類のものであること・トラッキングなし・収集なし・通信(URLSession など)・WebKit・広告 ID のコードが無いこと・Release に入る print が無いこと
- iOS の CI の App のジョブ: Release のアプリで、実行ファイルの記号(`nm -u`)・文字列からも探す。アプリの中のマニフェストがコミットしたものと同じこと。広告・トラッキング・Web の表示のフレームワークをつないでいないこと。Info.plist の許可の文言(2 章)
- TestFlight のワークフロー: archive したアプリで同じことを確かめてから送る(問題があれば送らない)
- 審査に出すビルドは `--store-submission` も付けて、アプリ内のプライバシーポリシーの URL が入っていることを確かめる(`REVIEW_CHECKLIST.md` 5 章)
- 理由のコードを足す・消すときは、マニフェスト・この章・`check_release_compliance.py` の表を一緒に直す。新しく UserDefaults などを使うコードを足すと CI が止まる

**ほかに足すことになりそうな理由**(まだ使っていない):
| 分類 | 足すことになりそうな場面 | 理由のコード |
|---|---|---|
| `NSPrivacyAccessedAPICategoryUserDefaults` | 設定(最後に選んだスタイル、字幕・タイトルのオンオフ)を覚える | `CA92.1`(アプリ自身だけが読み書きする情報) |
| `NSPrivacyAccessedAPICategoryFileTimestamp` | 古い一時ファイルを日時で選んで片付ける | `C617.1`(書いてある) |
| `NSPrivacyAccessedAPICategoryDiskSpace` | 空き容量の数字を画面に出す | `85F4.1` |

## 4. プライバシーポリシー(案。無料のページに置く。公開は Owner の承認の後)
> **2026-12-19**: 初版の最終の下書きは `pages/privacy-policy.md`(と同じ内容の `.html`)に移した。下の文は経緯のための元の案で、提出・公開には `pages/` の方を使う。

`[ ]` は公開前に埋める。**個人の氏名や個人のメールアドレスを書かない**ことを勧める(問い合わせ専用のアドレスを用意する。`OWNER_ACTIONS.md`)。

---

### プライバシーポリシー

[アプリ名](以下「本アプリ」)の運営者 [運営者の表示名](以下「運営者」)は、本アプリの利用者(以下「お客様」)のプライバシーを大切にし、次のとおり取り扱います。

**1. 基本方針**
本アプリは、お客様が選んだ動画の解析と編集を、すべてお客様の端末の中で行います。運営者はサーバーを使っておらず、お客様の動画・写真・音声・編集結果を受け取ることはありません。

**2. 運営者が取得しない情報**
本アプリは、次の情報を端末の外に送らず、運営者も取得しません。
- お客様が選んだ動画・写真、その中の音声や会話の内容
- 完成した動画、編集の設定、アプリの利用状況
- 氏名、メールアドレス、電話番号、位置情報などの個人情報
本アプリには会員登録・ログインの機能はありません。広告、利用状況の解析、トラッキングのための仕組み(第三者のものを含む)も組み込んでいません。

**3. 端末の中で扱う情報**
本アプリは、編集のために次の情報を端末の中だけで扱います。
- お客様が選んだ動画の写し(撮影日時などのメタデータを含む)と、その解析結果(場面の特徴、顔の位置（人物の識別はしない）、会話の有無、会話の文字起こしなど)
- 完成した動画
これらは本アプリの一時的な作業領域にだけ置かれます。選んだ動画の写しは編集が終わると消し、完成した動画などは、次の編集を始めたときや「最初から」を押したときに消します。iOS が自動で消すこともあり、本アプリを削除するとすべて消えます。「写真」に保存した完成動画は、お客様が「写真」で管理できます。元の動画を変更することはありません。

**4. 写真ライブラリへのアクセス**
動画の選択には、iOS の写真の選択画面を使います。本アプリが写真ライブラリ全体を読むことはありません。完成した動画を「写真」に保存するときだけ、保存の許可をお願いします。許可は iOS の「設定」でいつでも変更できます。

**5. 音声の認識**
「会話を字幕にする」をオンにして編集するとき、字幕を作るために、iOS の音声認識の機能を、端末の中だけで認識する設定で使います。音声は端末の外(Apple を含む)に送りません。お使いの端末で端末の中だけの認識が使えないときは、音声認識を使わず、字幕を付けずに編集します。会話のある場面を見つけるための音の分析も、端末の中だけで行います。音声認識の許可は、iOS の「設定」でいつでも変更できます。

**6. 購入**[App 内課金を入れる版だけ。初版を課金なしで出す場合はこの項を削る]
有料の機能の購入は、Apple の App Store を通じて行われます。お支払いの情報は Apple が取り扱い、運営者はお客様の氏名やお支払いの情報を受け取りません。購入の状態は、端末の中で App Store の情報を使って確かめます。

**7. Apple から提供される情報**
お客様が端末の設定で、Apple を通じて App デベロッパと情報を共有することを許可している場合、Apple から運営者に、個人を特定しない形のクラッシュの情報や利用の統計が提供されることがあります。運営者は、これを不具合の修正と品質の改善にだけ使います。

**8. 第三者への提供**
運営者は、お客様の情報を取得しないため、第三者に提供することはありません。

**9. お問い合わせ**
お客様がメールで運営者に問い合わせた場合、運営者は、いただいたメールアドレスと内容を、回答のためにだけ使います。回答が終わり、必要が無くなった後、[保存期間: 例 1 年]以内に削除します。削除のご依頼は、下の窓口で受け付けます。

**10. 子どもの利用**
本アプリは、年齢を問わず使えます。本アプリは、お子様を含め、どなたの個人情報も取得しません。

**11. このポリシーの変更**
本アプリの機能を変更し、情報の取り扱いが変わる場合は、このポリシーを改定し、このページでお知らせします。端末の外に情報を送る機能を加える場合は、事前にお客様の同意をいただきます。

**12. お問い合わせ窓口**
[問い合わせ専用のメールアドレス、またはフォームの URL]

制定日: [公開日]

---

## 出典(このとき実際に読んだページ)
1. App Privacy Details: https://developer.apple.com/app-store/app-privacy-details/
2. Delivering an Enhanced Privacy Experience in Your Photos App: https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app.md
3. Describing use of required reason API: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api.md 、API と理由のコードの一覧(2026-12-29 に本文を読んだ): https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype と https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons
4. Apple Developer Forums「Need clarification for UserDefaults NSPrivacyAccessedAPITypeReasons CA92.1」(CA92.1 の公式の説明の引用): https://developer.apple.com/forums/thread/735286
5. Microsoft Learn「Apple privacy manifest」(.NET MAUI、理由のコードの一覧。二次情報): https://learn.microsoft.com/dotnet/maui/ios/privacy-manifest
6. App Review Guidelines 5.1.1・5.1.2: https://developer.apple.com/app-store/review/guidelines/

**未確認**: iOS 26 以降の音声認識 API の許可の要否、Apple 経由のクラッシュ・統計の正確な範囲。

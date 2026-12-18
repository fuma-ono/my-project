# PRIVACY — プライバシー情報・プライバシーマニフェスト・許可の文言・プライバシーポリシー(案)

作成: 2026-12-18(UTC)/ 担当: リリース準備 / 状態: **案**(iOS アプリの実装が固まったら、5 章の前提を確かめて確定する)
前提: 処理はすべて端末内。サーバー・アカウント・解析 SDK・広告 SDK・クラッシュ収集 SDK は使わない(`../DECISIONS.md` 2026-12-06)。

## 0. 結論
- App Store の「App のプライバシー」は **「データの収集なし」(Data Not Collected)** と答える。
- `PrivacyInfo.xcprivacy` は、トラッキングなし・収集データなし、使う API の理由(UserDefaults など)だけを書く。
- 動画の選択は **PhotosPicker(写真ライブラリへのアクセス許可が不要)**、保存は **追加のみの許可**(`NSPhotoLibraryAddUsageDescription`)にする。
- 字幕のために Apple の音声認識を使う場合は、**端末内の認識だけ**に固定する(`requiresOnDeviceRecognition = true`)。そうしないと音声が Apple のサーバーに送られ、「動画は端末から出ない」という約束が崩れる。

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

## 2. 写真ライブラリ・音声認識の許可の文言(Info.plist)
Apple の説明(出典 2): `PHPickerViewController`(SwiftUI では PhotosPicker)は別のプロセスで動くため、**利用者がアプリに写真ライブラリへのアクセスを許可する必要が無い**。
ライブラリに追加するだけのアプリは `NSPhotoLibraryAddUsageDescription`、それ以外は `NSPhotoLibraryUsageDescription` を使う。文言が無いままアクセスするとアプリが落ちる。

| キー | 必要か | 日本語の文言(案) | 英語の文言(案、英語の表示を出す場合) |
|---|---|---|---|
| `NSPhotoLibraryAddUsageDescription` | **必要**(完成動画を写真に保存する) | 完成した動画を「写真」に保存するために使います。動画は端末の外に送りません。 | Used to save your finished video to Photos. Your videos never leave this device. |
| `NSPhotoLibraryUsageDescription` | **できれば不要にする**。PhotosPicker で選び、撮影日時は動画ファイルのメタデータ(AVAsset)から読む。**PhotosPicker で受け取ったファイルに撮影日時が残るかは未確認(実機で確かめる)**。残らなければこのキーが必要 | 選んだ動画の撮影日時を読み取り、撮影の順に並べて編集するために使います。動画は端末の中だけで処理し、外部に送りません。 | Used to read when your selected videos were recorded so they can be edited in order. Videos are processed only on this device. |
| `NSSpeechRecognitionUsageDescription` | Apple の音声認識(Speech フレームワーク)で字幕を作る場合だけ必要 | 動画の中の会話を文字にして、字幕を作るために使います。音声は端末の中だけで認識し、外部に送りません。 | Used to turn speech in your videos into captions. Speech is recognized only on this device. |
| `NSMicrophoneUsageDescription` | 不要(録音しない) | — | — |
| `NSCameraUsageDescription` | 不要(撮影しない) | — | — |

注意:
- 許可は、利用者の操作(保存ボタンなど)のときに求める。起動直後に求めない(出典 2)。
- 許可が「制限付き(限られた写真)」のときも動くようにする(出典 2)。
- iOS 26 以降の新しい音声認識の API で許可の文言が必要かは**未確認**。使う API を決めたら確かめる。

## 3. プライバシーマニフェスト(PrivacyInfo.xcprivacy)
- 2024-05-01 以降、理由の書かれていない「理由が必要な API」を使うアプリは App Store Connect が受け付けない(出典 3)。
- 第三者の SDK は、それぞれの SDK のマニフェストに書く必要がある(出典 3)。**SDK を入れない**方針なので、アプリのマニフェストだけでよい見込み。
- 理由のコードの一覧は、Apple の公式ページの本文(表)をこの環境では取得できなかった。下のコードは、公式の開発者フォーラムに引用された説明(出典 4)と Microsoft の公式ドキュメント(出典 5)で確認したもの。**Xcode の「プライバシーレポート」で最終確認する。**

| 分類(NSPrivacyAccessedAPIType) | アプリで使いそうな場面 | 理由のコード(案) |
|---|---|---|
| `NSPrivacyAccessedAPICategoryUserDefaults` | 設定(最後に選んだスタイルなど)の保存 | `CA92.1`(アプリ自身だけが読める情報の読み書き) |
| `NSPrivacyAccessedAPICategoryFileTimestamp` | 作業フォルダの古い一時ファイルの片付け(作成・更新日時を見る) | `C617.1`(アプリのコンテナ内のファイル) |
| `NSPrivacyAccessedAPICategoryDiskSpace` | 書き出しの前に空き容量を確かめる | `E174.1`(ファイルの書き込み・削除のため)。空き容量を画面に表示するなら `85F4.1` も(二次情報、要確認) |
| `NSPrivacyAccessedAPICategorySystemBootTime` | 処理時間の計測・残り時間の表示(`ProcessInfo.systemUptime` など) | `35F9.1`(経過時間の計測) |

使わない分類は書かない。実装で使う API が分かってから、該当する行だけを残す。

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>NSPrivacyTracking</key>
  <false/>
  <key>NSPrivacyTrackingDomains</key>
  <array/>
  <key>NSPrivacyCollectedDataTypes</key>
  <array/>
  <key>NSPrivacyAccessedAPITypes</key>
  <array>
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategoryUserDefaults</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array><string>CA92.1</string></array>
    </dict>
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array><string>C617.1</string></array>
    </dict>
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategoryDiskSpace</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array><string>E174.1</string></array>
    </dict>
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategorySystemBootTime</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array><string>35F9.1</string></array>
    </dict>
  </array>
</dict>
</plist>
```

## 4. プライバシーポリシー(案。無料のページに置く。公開は Owner の承認の後)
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
- お客様が選んだ動画(撮影日時などのメタデータを含む)と、その解析結果(場面の特徴、会話の文字起こしなど)
- 完成した動画、編集の設定、購入の状態
これらは本アプリの領域に保存され、本アプリを削除すると消えます。「写真」に保存した完成動画は、お客様が「写真」で管理できます。

**4. 写真ライブラリへのアクセス**
動画の選択には、iOS の写真の選択画面を使います。本アプリが写真ライブラリ全体を読むことはありません。完成した動画を「写真」に保存するときだけ、保存の許可をお願いします。許可は iOS の「設定」でいつでも変更できます。

**5. 音声の認識**[字幕の機能で iOS の音声認識を使う場合]
字幕を作るために、iOS の音声認識の機能を、端末の中だけで認識する設定で使います。音声は端末の外に送りません。

**6. 購入**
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
3. Describing use of required reason API: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api.md
4. Apple Developer Forums「Need clarification for UserDefaults NSPrivacyAccessedAPITypeReasons CA92.1」(CA92.1 の公式の説明の引用): https://developer.apple.com/forums/thread/735286
5. Microsoft Learn「Apple privacy manifest」(.NET MAUI、理由のコードの一覧。二次情報): https://learn.microsoft.com/dotnet/maui/ios/privacy-manifest
6. App Review Guidelines 5.1.1・5.1.2: https://developer.apple.com/app-store/review/guidelines/

**未確認**: 理由のコードの公式の一覧表(出典 3 の本文からはコードの表を取得できなかった)、iOS 26 以降の音声認識 API の許可の要否、Apple 経由のクラッシュ・統計の正確な範囲。

# 公開素材の台帳(YouTube UGC Dataset)

評価用に使う公開動画の出典・ライセンス・作者表示。**動画ファイルは Git に入れない・製品に同梱しない。**
置き場はローカルの `${VAE_TESTDATA}/ugc/`(この環境では `/home/claude/vae-testdata/ugc/`。コンテナが変わると消える)。

## 出典と確認したこと(2026-12-06)
- データセット: YouTube UGC Dataset(Google)。公開の Cloud Storage バケット `gs://ugc-dataset`(`https://storage.googleapis.com/ugc-dataset/`)
- 取得したファイル: `original_videos_h264/<id>_crf_10_ss_00_t_20.0.mp4`(20 秒の抜粋、H.264)
- ライセンス: バケットの `ATTRIBUTION` に、クリップごとに「元動画の名前・作者・CC BY 4.0」が書かれている(1,069 本すべて CC BY 4.0)。
  バケットの `LICENSE` は Creative Commons の利用許諾(データセット全体)。**どのクリップも音声は取り除かれている**(ATTRIBUTION に "audio-removed excerpt" とある)
- CC BY 4.0 は、複製・加工・解析を、作者表示を条件に認めている。社内の品質評価に使うのは範囲内。
  **出力(編集結果・サムネイル)を外に出すときは、下の作者表示を付ける**
- 子どもがはっきり写る動画(題名や中身で判断)は選ばなかった。候補から外したもの: `VerticalVideo_720P-2efc`(3 歳の子)、`VerticalVideo_720P-1ada`(家族)、`Sports_720P-5833`(観客・選手に子どもが含まれるか判断できない)
- 取得したが評価セットに入れなかったもの(撮影素材ではなく、作った映像のため): `HowTo_1080P-63ec`・`HowTo_1080P-64f7`・`HowTo_1080P-6cbf`

## 限界
- 音声が無いので、会話・字幕・文の途中のカット(Q-04)・BGM の会話よけは測れない
- 海外の投稿動画で、日本語の会話や、Owner が撮るような場面(結婚式・家族の行事)の代表ではない
- 20 秒の抜粋なので、1 本が長い動画の扱いは測れない

## 一覧(作者表示)
| セット | ID | 元動画の名前 | 作者 | ライセンス | SHA-256(先頭16桁) |
|---|---|---|---|---|---|
| UGC-VLOG | `Vlog_1080P-1e70` | VLOG : Конный Завод | TheDashaTyunina | CC BY 4.0 | `b92d5da96ec8391c` |
| UGC-VLOG | `Vlog_720P-11c5` | LAGO DO MAICÁ SANTARÉM | Lucas Campos | CC BY 4.0 | `9fde854e45097b48` |
| UGC-VLOG | `Vlog_720P-372d` | Weekday Vlog: Juicing, Cooking, and More! | christopher allen | CC BY 4.0 | `2162568da1b3414a` |
| UGC-VLOG | `Vlog_720P-4e3d` | [-9-] VLOG aneb Cesta ze Stachelberku do Trutnova | Goro488 | CC BY 4.0 | `5e229832a2d61a12` |
| UGC-VLOG | `Vlog_720P-60f8` | CRETE WEEKLY VLOG 🌊✨ - La settimana piu' SFIGATA della mia VITA! | Ilamakeup02 ♡ | CC BY 4.0 | `14919f0febca6f30` |
| UGC-VERT | `VerticalVideo_1080P-3d96` | TT Vlog: гуляем под дождем | Tatiana Tolmacheva | CC BY 4.0 | `b0551ca192afc02a` |
| UGC-VERT | `VerticalVideo_720P-42f2` | my condo | onetthome | CC BY 4.0 | `ea7d1bdfac6f1309` |
| UGC-VERT | `VerticalVideo_720P-4730` | Home renovations video blog #9 | Miles Athea | CC BY 4.0 | `f703cf5a92e8e465` |
| UGC-VERT | `VerticalVideo_720P-6580` | VLOG 2 | MiSSxo STEPH | CC BY 4.0 | `1e91d0d32a4e7b23` |
| UGC-VERT | `VerticalVideo_720P-7859` | ¡Hola, VideoSelfie! / Vlog, Ophelia Pastrana | Ophelia Pastrana | CC BY 4.0 | `bdfbc8e79646275d` |
| UGC-DAILY | `VerticalVideo_1080P-1ac1` | Vlog 2 ở Mỹ: Đi chợ Việt Nam " Hong Kong Food Market". - Tân KR | Tan KR | CC BY 4.0 | `df85d6039e360cd5` |
| UGC-DAILY | `Vlog_1080P-23cb` | Hatcher's Pass! (Alaska Week 1)- Voyager Vlog 4 | Molecular Narwhal | CC BY 4.0 | `aef58f0690549dc7` |
| UGC-DAILY | `Vlog_1080P-62fc` | Vlog #4: paseo a baños Taira al noreste de Calama | Simon Zlachevsky | CC BY 4.0 | `83d89aea1fa3ba2a` |
| UGC-DAILY | `Vlog_1080P-3744` | VLOGS - PILIH GO CAR ATAU BLUE BIRD ? ATAU LAINNYA ?? | bobz capulet /  gorilla pro | CC BY 4.0 | `70f373bbb51158c7` |
| UGC-DAILY | `VerticalVideo_480P-34b9` | Vlog Four- What Is Your Why? | WUNOrillia | CC BY 4.0 | `4382b03a0e967f42` |
| UGC-DAILY | `Vlog_1080P-7e8c` | Tanzania Safari | PowersToTravel | CC BY 4.0 | `8a713e9f388acdeb` |
| UGC-SPORT | `Sports_720P-0104` | 10112018    2 gudauri paragliding полет гудаури بالمظلات، جورجيا بالمظلات gudauriparagliding com | Atlantida Paragliding Company | CC BY 4.0 | `536770a9e8c5cc30` |
| UGC-SPORT | `Sports_720P-4b69` | Sõmerpalu motokross - VID 20150708 184828 | Kuus Arvutiabi | CC BY 4.0 | `569d25df51aab0fe` |
| UGC-SPORT | `Sports_720P-531c` | 春先ゴルフは◯◯との戦い【太平洋クラブ美野里コース H4-6】 | リンゴルフ | CC BY 4.0 | `f94f4a6f617296ac` |
| UGC-SPORT | `LiveMusic_720P-289b` | Rammstein 2012 US tour small sample of a must see show | mrtorben | CC BY 4.0 | `f79bb6ebd237f0e8` |
| UGC-SPORT | `LiveMusic_720P-653e` | Troisième extrait du concert de KICK | Eric ÉGÉ | CC BY 4.0 | `e6b84508cea27035` |

## 追加(2026-12-11): UGC-DAILY
- Owner から「自分で動画を探してきて」と依頼(実際の日本語の会話入りの動画は、この環境から届く場所に、使用許可がはっきりしたものが見つからなかった。
  GitHub の検索、Google の公開バケットを確認。Wikimedia・archive.org・Hugging Face などは環境から届かない)。同じデータセットから「外出・買い物・人が話す場面」を足した
- 下見で外したもの(子どもがはっきり写る、または写る可能性が高い): `Vlog_2160P-255c`、`Vlog_2160P-3019`、`Vlog_360P-1e5b`、`VerticalVideo_360P-0d29`。
  使わなかったもの: `VerticalVideo_1080P-73b6`(鳥小屋。他と重なる)
- どれも音声は無い。会話・字幕の評価は、引き続き合成の SYN-1 だけ

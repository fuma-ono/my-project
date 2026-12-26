import Foundation

/// 解析のフレームの間隔(1 秒あたり)。Python の `analyze.FPS` と同じ
public let analysisFPS: Double = 2.0

/// 顔の位置(画面の幅に対する割合)。切り抜きの中心を決めるのに使う
public struct FaceBox: Codable, Equatable, Sendable {
    public var x0: Double
    public var x1: Double
    /// 画面の面積に対する顔の面積の割合
    public var area: Double

    public init(x0: Double, x1: Double, area: Double) {
        self.x0 = x0
        self.x1 = x1
        self.area = area
    }
}

/// 解析した 1 フレームの特徴。項目名は Python の `analyze.frame_stats` に合わせる
public struct FrameStats: Codable, Equatable, Sendable {
    public var t: Double
    /// 鮮明さ(ラプラシアンの分散。短辺 360 画素の灰色画像で測る)
    public var sharp: Double
    /// 明るさ(灰色画像の平均、0〜255)
    public var bright: Double
    /// 明るさのます目(縦横 8 等分、上の行から・各行は左から。Python の `bright_grid`、Q-36)。空なら画面全体の `bright` を使う
    public var brightGrid: [Double]
    /// 彩度(HSV の S の平均、0〜255)
    public var sat: Double
    /// 前のフレームとの差(灰色画像の差の絶対値の平均)
    public var motion: Double
    public var faces: Int
    public var faceArea: Double
    public var faceBoxes: [FaceBox]
    /// 見どころの度合い(Python では CLIP。端末では iOS 18 の美しさの評価。無ければ 0)
    public var appeal: Double
    /// 音の大きさ(dBFS)
    public var loud: Double
    /// 床・地面の映像か(端末では未対応。常に false)
    public var ground: Bool
    public var groundMargin: Double
    /// 文字だけの画面への近さ(端末では iOS 18 の「実用の画像」判定を 0.12 として使う)
    public var textMargin: Double
    /// 場面の種類の確率(Python の CATEGORIES の鍵)
    public var cat: [String: Double]
    /// 採点の結果(frameScores が入れる)
    public var score: Double
    public var top: String

    public init(t: Double, sharp: Double, bright: Double, sat: Double = 0, motion: Double, faces: Int = 0,
                faceArea: Double = 0, faceBoxes: [FaceBox] = [], appeal: Double = 0, loud: Double = -60,
                ground: Bool = false, groundMargin: Double = -1, textMargin: Double = -1, cat: [String: Double] = [:],
                brightGrid: [Double] = []) {
        self.t = t
        self.sharp = sharp
        self.bright = bright
        self.brightGrid = brightGrid
        self.sat = sat
        self.motion = motion
        self.faces = faces
        self.faceArea = faceArea
        self.faceBoxes = faceBoxes
        self.appeal = appeal
        self.loud = loud
        self.ground = ground
        self.groundMargin = groundMargin
        self.textMargin = textMargin
        self.cat = cat
        self.score = 0
        self.top = ""
    }
}

/// 場面の区切り(フレーム番号、終わりは含まない)
public struct ShotRange: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int
    public init(_ start: Int, _ end: Int) {
        self.start = start
        self.end = end
    }
}

/// 1 本の動画の解析結果。Python の `Analyzer.clip_file` の戻り値に相当する
public struct ClipAnalysis: Codable, Sendable {
    public var idx: Int
    public var name: String
    public var duration: Double
    /// 表示の向きでの幅・高さ(回転を反映済み)
    public var width: Int
    public var height: Int
    public var hasAudio: Bool
    /// 撮影日時(UNIX 秒)
    public var created: Double
    public var createdSource: String
    public var frames: [FrameStats]
    /// フレームごとの見た目の特徴(正規化済み)。Python では CLIP の埋め込み
    public var emb: [[Double]]
    public var shots: [ShotRange]
    /// 元動画の中の切り替わりの時刻(秒)
    public var cuts: [Double]
    /// 話している区間(秒)。端末の音声認識の発話と、音の分類で会話らしい区間を合わせたもの
    public var speech: [[Double]]
    /// 文字起こしの語(端末の音声認識。使えなければ空)
    public var words: [TranscriptWord]
    /// 文の区切り(秒)。Python の tsegments
    public var tsegments: [[Double]]
    /// 撮影日("2026-11-01")。動画のメタデータだけから決める。わからなければ nil(タイトルを出さない)
    public var captureDate: String?
    /// フレームごとの Vision の画像の特徴量(長さ 1 にそろえたもの)。使えなければ空
    public var features: [[Double]]

    public init(idx: Int, name: String, duration: Double, width: Int, height: Int, hasAudio: Bool, created: Double,
                createdSource: String = "metadata", frames: [FrameStats], emb: [[Double]], shots: [ShotRange],
                cuts: [Double] = [], speech: [[Double]] = [], words: [TranscriptWord] = [], tsegments: [[Double]] = [],
                captureDate: String? = nil, features: [[Double]] = []) {
        self.idx = idx
        self.name = name
        self.duration = duration
        self.width = width
        self.height = height
        self.hasAudio = hasAudio
        self.created = created
        self.createdSource = createdSource
        self.frames = frames
        self.emb = emb
        self.shots = shots
        self.cuts = cuts
        self.speech = speech
        self.words = words
        self.tsegments = tsegments
        self.captureDate = captureDate
        self.features = features
    }
}

/// EditPlan の 1 区間。項目名は Python の EDL(planner.plan の segments)に合わせる(JSON は snake_case)
public struct PlanSegment: Codable, Equatable, Sendable {
    public var clip: Int
    public var name: String
    public var start: Double
    public var end: Double
    public var score: Double
    public var cat: String
    public var catJa: String
    public var faces: Int
    public var speech: Bool
    public var created: Double
    public var unusable: Double
    public var sharp: Double
    public var motion: Double
    public var dur: Double
    public var beats: Int?
    public var chapter: Int
    public var reason: String
    // 書き出しの判断(RenderPlanner が入れる。Python の render が EDL に書き足す項目と同じ名前)
    public var exposureGamma: Double?
    public var matchGamma: Double?
    public var kenBurns: Bool?
    public var dissolveOut: Bool?
    public var cropX: Double?
}

/// 編集計画(EDL)。Python の `planner.plan` の戻り値と同じ項目名
public struct EditPlan: Codable, Equatable, Sendable {
    public var targetSec: Double
    public var materialGoodSec: Double
    public var mood: String
    public var warning: String?
    public var style: String
    public var clipsExcludedUnusable: [Int]
    public var totalSec: Double
    public var segments: [PlanSegment]
    public var rejected: [PlanSegment]
    public var nCandidates: Int
    /// 拍の長さ(秒)。拍に合わせていなければ nil
    public var beat: Double?

    /// Python と同じ snake_case の JSON
    public func jsonData(pretty: Bool = true) throws -> Data {
        let enc = JSONEncoder()
        enc.keyEncodingStrategy = .convertToSnakeCase
        enc.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return try enc.encode(self)
    }

    public static func from(json: Data) throws -> EditPlan {
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        return try dec.decode(EditPlan.self, from: json)
    }
}

/// 小数第 3 位に丸める(Python の round(x, 3) と同じ用途)
@inline(__always) func r3(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
@inline(__always) func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

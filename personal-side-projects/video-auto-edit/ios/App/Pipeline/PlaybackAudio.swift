import AVFoundation

/// できあがりの動画の再生の音(AVAudioSession)。
/// 既定の「soloAmbient」では、消音のスイッチ(マナーモード)を入れていると、できあがりの動画が無音で再生される
/// (選んだ音楽・会話の大きさを確かめられない)。動画の再生のアプリと同じ「playback」にして、消音のスイッチに関係なく音を出す。
/// ここでは音の処理を始めない(ほかのアプリの音楽は、再生を始めたときに止まる。前と同じ)。音を録らないので、マイクの許可は要らない
enum PlaybackAudio {
    static func configure(_ session: AVAudioSession = .sharedInstance()) {
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
        } catch {
            // 設定できなくても再生はできる(消音のスイッチで音が出ないだけ)
        }
    }
}

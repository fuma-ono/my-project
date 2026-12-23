import AVKit
import PhotosUI
import SwiftUI
import VAECore

struct ContentView: View {
    @StateObject private var model = EditorModel()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var showAbout = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    if sizeClass == .regular {
                        // iPad・横長の画面: 左に設定、右にできあがり
                        HStack(alignment: .top, spacing: 28) {
                            controls.frame(maxWidth: 440)
                            resultArea.frame(maxWidth: .infinity)
                        }
                        .padding(24)
                    } else {
                        VStack(alignment: .leading, spacing: 20) {
                            controls
                            resultArea
                        }
                        .padding()
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity)
                    }
                }
                .onChange(of: model.phase) { _, newPhase in
                    // iPhone では、できあがりが設定の下にあって見えないので、できたらそこまで送る
                    if newPhase == .done && sizeClass != .regular {
                        withAnimation { proxy.scrollTo("result", anchor: .top) }
                    }
                }
            }
            .navigationTitle(AppInfo.displayName)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAbout = true
                    } label: {
                        Label("このアプリについて", systemImage: "info.circle")
                    }
                    .accessibilityIdentifier("aboutButton")
                }
            }
            .sheet(isPresented: $showAbout) { AboutView() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // 裏に回ると長い処理は続けられない(書き出しが中断される)。きれいに止めて、戻ったらやり直せるようにする
            if newPhase == .background { model.enteredBackground() }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 20) {
            pickSection
            styleSection
            optionSection
            actionSection
            if case .failed(let message) = model.phase {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("errorMessage")
            }
            if case .stopped(let message) = model.phase {
                // 利用者が止めた・裏に回って止めたときは、エラーの赤ではなく、ふつうの知らせ
                Label(message, systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("stoppedMessage")
            }
            if model.canRetry {
                Button {
                    model.retry()
                } label: {
                    Label("もう一度作る", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("retryEdit")
                .accessibilityHint("同じ動画と設定で、もう一度編集します")
            }
        }
    }

    @ViewBuilder
    private var resultArea: some View {
        if model.phase == .done, let url = model.outputURL {
            VStack {
                ResultView(url: url, plan: model.plan, model: model)
                    .id(url)                                           // 字幕を直して書き出し直したら、新しい動画を再生する
            }
            .id("result")
        } else if sizeClass == .regular {
            VStack(spacing: 12) {
                Image(systemName: "film.stack").font(.system(size: 56)).foregroundStyle(.secondary)
                Text("できあがった動画はここに出ます").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.secondary.opacity(0.08)))
            .accessibilityElement(children: .combine)
        }
    }

    private var pickSection: some View {
        // ボタンの文字は先に作る(PhotosPicker の label の閉包は Sendable なので、その中で model を読まない)
        let pickLabel = model.pickerItems.isEmpty ? "動画を選ぶ" : "\(model.pickerItems.count) 本の動画を選択中"
        return VStack(alignment: .leading, spacing: 8) {
            Text("1. 動画を選ぶ").font(.headline).accessibilityAddTraits(.isHeader)
            // 写真の読み取りの許可は求めない(PhotosPicker は許可不要)。.current: 動画を変換せずに受け取る(画質・HDR・撮影日時を保つ)
            PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos, preferredItemEncoding: .current) {
                Label(pickLabel, systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(model.isBusy)
            .accessibilityIdentifier("pickVideos")
            .accessibilityHint("写真から編集する動画を選びます")
            Text("旅行や一日の思い出など、一度に30本まで選べます。処理はすべてこの端末の中で行い、動画を外に送りません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                model.startWithSamples()
            } label: {
                Label("サンプル動画で試す", systemImage: "sparkles.tv")
            }
            .buttonStyle(.borderless)
            .disabled(model.isBusy)
            .accessibilityIdentifier("trySamples")
            .accessibilityHint("アプリが描いた見本の動画 3 本で、自動編集を試します")
        }
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("2. 仕上がりを選ぶ").font(.headline).accessibilityAddTraits(.isHeader)
            Picker("スタイル", selection: $model.styleID) {
                ForEach(EditStyle.all, id: \.id) { s in
                    Text(shortLabel(s)).tag(s.id)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isBusy)
            .accessibilityIdentifier("stylePicker")
            Text(model.style.summary)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var optionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $model.subtitlesOn) {
                Label("会話を字幕にする", systemImage: "captions.bubble")
            }
            .accessibilityIdentifier("subtitlesToggle")
            .accessibilityHint("動画の中の会話を、この端末の中だけで文字にして字幕を付けます")
            if model.style.id != "sns" {
                Toggle(isOn: $model.titleOn) {
                    Label("最初に撮影日を出す", systemImage: "calendar")
                }
                .accessibilityIdentifier("titleToggle")
            }
            Text("音声は端末の中だけで認識し、外部に送りません。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .disabled(model.isBusy)
    }

    private func shortLabel(_ s: EditStyle) -> String {
        switch s.id {
        case "sns": return "SNS"
        case "cinema": return "ゆったり"   // 中の名前は cinema のまま(2026-12-23、映画の言葉を画面に出さない)
        default: return "Vlog"
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("3. 作る").font(.headline).accessibilityAddTraits(.isHeader)
            if model.isBusy {
                ProgressView(value: model.progress) {
                    Text(model.status)
                } currentValueLabel: {
                    Text("\(Int(model.progress * 100))%")
                }
                .accessibilityIdentifier("progress")
                .accessibilityValue("\(Int(model.progress * 100)) パーセント、\(model.status)")
                Button("中止", role: .cancel) { model.cancel() }
                    .buttonStyle(.bordered)
                    .accessibilityHint("編集を途中でやめます")
            } else {
                Button {
                    model.start()
                } label: {
                    Label("AI で編集する", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canStart)
                .accessibilityIdentifier("startEdit")
                .accessibilityHint("選んだ動画から、良い場面を選んで 1 本の動画にします")
            }
        }
    }
}

struct ResultView: View {
    let url: URL
    let plan: EditPlan?
    @ObservedObject var model: EditorModel
    @State private var player: AVPlayer?
    @State private var showScenes = false
    @State private var showSubtitleEditor = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("できあがり").font(.headline)
            VideoPlayer(player: player)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxHeight: 520)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("できあがった動画")
                .accessibilityIdentifier("resultVideo")
                .onAppear {
                    let p = AVPlayer(url: url)
                    player = p
                    p.play()
                }
                .onDisappear { player?.pause() }
            Text(model.status).font(.footnote).foregroundStyle(.secondary)
            ForEach(model.notes, id: \.self) { n in
                Label(n, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    model.saveToPhotos()
                } label: {
                    Label(model.savedToPhotos ? "保存しました" : "写真に保存", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.savedToPhotos)
                ShareLink(item: url) {
                    Label("共有", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                Spacer()
                Button("最初から") { model.reset() }
            }
            if let msg = model.saveMessage {
                Text(msg).font(.footnote)
            }
            if model.canEditSubtitles, let edits = model.subtitleEdits {
                Button {
                    showSubtitleEditor = true
                } label: {
                    Label("字幕を直す(\(edits.items.count))", systemImage: "captions.bubble")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("editSubtitles")
                .accessibilityHint("字幕の文字を直したり、消したりして、動画を書き出し直します")
            }
            if let msg = model.subtitleMessage {
                Label(msg, systemImage: "pause.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("subtitleMessage")
            }
            if let plan {
                DisclosureGroup("使った場面(\(plan.segments.count))", isExpanded: $showScenes) {
                    ForEach(Array(plan.segments.enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(s.name) \(String(format: "%.1f", s.start))〜\(String(format: "%.1f", s.end)) 秒・\(s.catJa)")
                                .font(.subheadline)
                            Text(s.reason).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .sheet(isPresented: $showSubtitleEditor) { subtitleEditor }
    }

    @ViewBuilder
    private var subtitleEditor: some View {
        if let edits = model.subtitleEdits, let ctx = model.renderContext {
            SubtitleEditView(model: model, edits: edits, layout: ctx.subtitleLayout)
        }
    }

    private var aspect: CGFloat {
        model.outputSize.height > 0 ? model.outputSize.width / model.outputSize.height : 16.0 / 9.0
    }
}

import AVKit
import PhotosUI
import SwiftUI
import VAECore

struct ContentView: View {
    @StateObject private var model = EditorModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    pickSection
                    styleSection
                    actionSection
                    if case .failed(let message) = model.phase {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("errorMessage")
                    }
                    if model.phase == .done, let url = model.outputURL {
                        ResultView(url: url, plan: model.plan, model: model)
                    }
                }
                .padding()
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("AI動画自動編集")
        }
    }

    private var pickSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1. 動画を選ぶ").font(.headline)
            PhotosPicker(selection: $model.pickerItems, maxSelectionCount: 30, matching: .videos, photoLibrary: .shared()) {
                Label(model.pickerItems.isEmpty ? "動画を選ぶ" : "\(model.pickerItems.count) 本の動画を選択中",
                      systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(model.isBusy)
            .accessibilityIdentifier("pickVideos")
            Text("旅行や一日の思い出など、何本でも選べます。処理はすべてこの端末の中で行い、動画を外に送りません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("2. 仕上がりを選ぶ").font(.headline)
            Picker("スタイル", selection: $model.styleID) {
                ForEach(EditStyle.all, id: \.id) { s in
                    Text(shortLabel(s)).tag(s.id)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isBusy)
            Text(model.style.summary)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func shortLabel(_ s: EditStyle) -> String {
        switch s.id {
        case "sns": return "SNS"
        case "cinema": return "シネマ"
        default: return "Vlog"
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("3. 作る").font(.headline)
            if model.isBusy {
                ProgressView(value: model.progress) {
                    Text(model.status)
                } currentValueLabel: {
                    Text("\(Int(model.progress * 100))%")
                }
                .accessibilityIdentifier("progress")
                Button("中止", role: .cancel) { model.cancel() }
                    .buttonStyle(.bordered)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("できあがり").font(.headline)
            VideoPlayer(player: player)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxHeight: 520)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .onAppear {
                    let p = AVPlayer(url: url)
                    player = p
                    p.play()
                }
                .onDisappear { player?.pause() }
            Text(model.status).font(.footnote).foregroundStyle(.secondary)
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
    }

    private var aspect: CGFloat {
        model.outputSize.height > 0 ? model.outputSize.width / model.outputSize.height : 16.0 / 9.0
    }
}

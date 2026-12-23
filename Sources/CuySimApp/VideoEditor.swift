import AVKit
import CuySimCore
import SwiftUI
import UniformTypeIdentifiers

struct EditedVideo: Identifiable {
    let url: URL
    var id: URL { url }
}

extension AppModel {
    func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("CuySim")
        if panel.runModal() == .OK, let url = panel.url { editedVideo = EditedVideo(url: url) }
    }
}

struct VideoEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var player = AVPlayer()
    @State private var clip: Clip?
    @State private var fps = 15.0
    @State private var width = 480
    /// Entre 0 y 1; el recorte no informa del suyo.
    @State private var progress: Double?
    @State private var saving: Task<Void, Never>?
    @State private var saved: URL?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
            PlayerView(player: player).frame(height: 360)
            if let clip {
                Grid(alignment: .leading, verticalSpacing: 8) {
                    GridRow {
                        Text(L("Inicio", "Start"))
                        controls(L("Inicio", "Start"), clip.start, clip.duration, drag: { $0.dragStart(to: $1) }, type: { $0.typeStart($1) }, show: \.start)
                    }
                    GridRow {
                        Text(L("Final", "End"))
                        controls(L("Final", "End"), clip.end, clip.duration, drag: { $0.dragEnd(to: $1) }, type: { $0.typeEnd($1) }, show: \.end)
                    }
                }
                HStack {
                    Button(L("Ver el tramo", "Play Selection"), systemImage: "play.fill") { playSelection() }
                    Spacer()
                    Text(L("Dura \(seconds(clip.length))", "Lasts \(seconds(clip.length))"))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Divider()
                HStack {
                    Picker(L("Ancho del GIF", "GIF width"), selection: $width) {
                        ForEach([320, 480, 640], id: \.self) { Text(verbatim: "\($0) px").tag($0) }
                    }
                    Picker(L("Fluidez", "Smoothness"), selection: $fps) {
                        ForEach([10.0, 15, 25], id: \.self) { Text(L("\(Int($0)) por segundo", "\(Int($0)) per second")).tag($0) }
                    }
                }
                .fixedSize()
            } else if error == nil { ProgressView().frame(maxWidth: .infinity) }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            if let saved {
                HStack {
                    Label(L("Guardado. El original sigue intacto.", "Saved. The original is untouched."), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button(L("Ver en Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                }
            }
            HStack {
                Button(saving == nil ? L("Listo", "Done") : L("Cancelar", "Cancel")) {
                    if let saving { saving.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                if saving != nil {
                    if let progress { ProgressView(value: progress).frame(width: 100) } else { ProgressView().controlSize(.small) }
                }
                Group {
                    Button(L("Guardar GIF", "Save GIF")) { save("gif") }
                    Button(L("Guardar video", "Save Video")) { save("mp4") }.buttonStyle(.borderedProminent)
                }
                .disabled(clip == nil || saving != nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .interactiveDismissDisabled(saving != nil)
        .task {
            do {
                let length = try await VideoEdit.duration(url)
                player.replaceCurrentItem(with: AVPlayerItem(url: url))
                clip = Clip(duration: length)
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear {
            saving?.cancel()
            player.replaceCurrentItem(with: nil)
        }
    }

    /// Al cambiar un extremo, el video enseña ese momento.
    @ViewBuilder private func controls(_ name: String, _ value: Double, _ duration: Double,
                                       drag: @escaping (inout Clip, Double) -> Void, type: @escaping (inout Clip, Double) -> Void,
                                       show edge: KeyPath<Clip, Double>) -> some View {
        let binding = { (change: @escaping (inout Clip, Double) -> Void) in
            Binding(get: { value }, set: { new in
                guard var edited = clip else { return }
                change(&edited, new)
                guard edited != clip else { return }
                clip = edited
                player.pause()
                show(edited[keyPath: edge])
            })
        }
        Slider(value: binding(drag), in: 0...duration)
            .labelsHidden()
            .accessibilityLabel(name)
            .accessibilityValue(seconds(value))
        HStack(spacing: 4) {
            TextField(name, value: binding(type), format: .number.precision(.fractionLength(1)))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 52)
            Text("s")
        }
    }

    private func seconds(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + " s" }

    private func show(_ time: Double) {
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func playSelection() {
        AppModel.finishTyping()
        guard let clip else { return }
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: clip.end, preferredTimescale: 600)
        show(clip.start)
        player.play()
    }

    private func save(_ kind: String) {
        AppModel.finishTyping()
        guard let clip else { return }
        let (url, start, end, fps, width) = (url, clip.start, clip.end, fps, width)
        error = nil
        saved = nil
        progress = nil
        saving = Task {
            defer { saving = nil }
            do {
                let output = try model.newFile(kind)
                if kind == "gif" {
                    progress = 0
                    try await VideoEdit.gif(url, from: start, to: end, fps: fps, width: width, output: output) { value in
                        Task { @MainActor in progress = value }
                    }
                } else {
                    try await VideoEdit.trim(url, from: start, to: end, output: output)
                }
                saved = output
                model.lastFile = output
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

import AppKit
import AVFoundation
import Recording
import Studio
import SwiftUI

/// Estado de uma janela do Studio (tela 09). O tempo da linha do tempo é o do vídeo original;
/// o player toca a composição já sem os cortes.
@MainActor
@Observable
final class StudioModel {
    enum Tab: String, CaseIterable { case background = "Fundo", cursor = "Cursor", zoom = "Zoom", camera = "Câmera" }

    var project: StudioProject { didSet { if project != oldValue { projectChanged(from: oldValue) } } }
    let telemetry: RecordingTelemetry?
    let title: String
    let player = AVPlayer()
    var tab: Tab = .zoom
    /// Playhead em tempo do original.
    var time: Double = 0
    var playing = false
    var selectedZoom: UUID?
    var selectedPiece: StudioProject.Range?
    var waveform: [Float] = []
    var pxPerSecond: CGFloat = 0          // 0 = cabe na largura
    var exporting: Double?

    @ObservationIgnored private var undoStack: [StudioProject] = []
    @ObservationIgnored private var redoStack: [StudioProject] = []
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var builtCuts: [StudioProject.Range]?
    @ObservationIgnored private var gesture: StudioProject?
    let projectURL: URL

    init(project: StudioProject, telemetry: RecordingTelemetry?, projectURL: URL) {
        self.project = project
        self.telemetry = telemetry
        self.projectURL = projectURL
        title = project.videoURL.deletingPathExtension().lastPathComponent
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                self.time = self.project.sourceTime(t.seconds)
                if self.player.rate == 0 { self.playing = false }
            }
        }
        rebuild(immediately: true)
        Task {
            let w = await StudioComposer.waveform(project.videoURL, bins: 600)
            if !w.isEmpty { waveform = w }
        }
    }

    var subtitle: String {
        let d = project.keptDuration
        return "Studio · \(Int(project.width)) × \(Int(project.height)) · \(Int(d) / 60):\(String(format: "%02d", Int(d) % 60)) · \(Int(project.fps.rounded())) fps"
    }

    var hasTelemetry: Bool { telemetry != nil }

    // MARK: Edição (undo/redo)

    private func projectChanged(from old: StudioProject) {
        if !applying, gesture == nil {
            undoStack.append(old)
            if undoStack.count > 100 { undoStack.removeFirst() }
            redoStack = []
        }
        rebuild(immediately: false)
        scheduleSave()
    }

    /// Arrastar um segmento vira um passo só no undo.
    func beginGesture() { if gesture == nil { gesture = project } }
    func endGesture() {
        guard let g = gesture else { return }
        gesture = nil
        if g != project { undoStack.append(g); redoStack = [] }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func undo() {
        guard let p = undoStack.popLast() else { return }
        redoStack.append(project)
        applying = true; project = p; applying = false
    }

    func redo() {
        guard let p = redoStack.popLast() else { return }
        undoStack.append(project)
        applying = true; project = p; applying = false
    }

    func setAutoZoom(_ on: Bool) { var p = project; p.autoZoom = on; p.regenerateAutoZoom(telemetry); project = p }
    func setIntensity(_ v: Double) {
        var p = project
        p.intensity = v
        p.regenerateAutoZoom(telemetry)
        project = p
    }

    func addZoom() {
        var p = project
        p.addZoom(at: time)
        project = p
        selectedZoom = project.zooms.first { $0.start <= time + 0.01 && time < $0.end }?.id
        tab = .zoom
    }

    func split() {
        var p = project
        p.split(at: time)
        project = p
    }

    func toggleCut(_ piece: StudioProject.Range) {
        var p = project
        p.toggleCut(piece)
        project = p
        selectedPiece = project.pieces.first { $0.contains(piece.start + 0.001) }
    }

    func deleteSelection() {
        if let id = selectedZoom {
            project.zooms.removeAll { $0.id == id }
            selectedZoom = nil
        } else if let piece = selectedPiece {
            toggleCut(piece)
        }
    }

    func updateZoom(_ id: UUID, _ f: (inout StudioProject.Zoom) -> Void) {
        guard let i = project.zooms.firstIndex(where: { $0.id == id }) else { return }
        var z = project.zooms[i]
        f(&z)
        z.manual = true
        z.start = max(0, min(z.start, project.duration - 0.2))
        z.end = min(project.duration, max(z.end, z.start + 0.2))
        project.zooms[i] = z
    }

    // MARK: Player

    private func rebuild(immediately: Bool) {
        rebuildTask?.cancel()
        let p = project
        rebuildTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled, let self else { return }
            guard let (comp, vc) = try? await StudioComposer.build(p, telemetry: self.telemetry), !Task.isCancelled else { return }
            if self.builtCuts == p.cuts, let item = self.player.currentItem {
                item.videoComposition = vc            // só o visual mudou: não troca o item (sem piscar)
            } else {
                let item = AVPlayerItem(asset: comp)
                item.videoComposition = vc
                self.player.replaceCurrentItem(with: item)
                self.builtCuts = p.cuts
            }
            if !self.playing { self.seek(self.time) }
        }
    }

    /// Vai para `t` (tempo do original); dentro de um corte pula para o fim dele.
    func seek(_ t: Double) {
        var s = min(max(0, t), project.duration)
        if project.outputTime(s) == nil, let c = project.cuts.first(where: { $0.contains(s) }) { s = min(c.end, project.duration) }
        time = s
        let out = project.outputTime(s) ?? project.keptDuration
        player.seek(to: CMTime(seconds: out, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlay() {
        if playing { pause(); return }
        if (project.outputTime(time) ?? project.keptDuration) >= project.keptDuration - 0.05 { seek(0) }
        player.rate = 1
        playing = true
    }

    func pause() { player.pause(); playing = false; time = project.sourceTime(player.currentTime().seconds) }

    /// J/K/L.
    func shuttle(_ rate: Float) {
        guard rate != 0 else { pause(); return }
        player.rate = rate
        playing = true
    }

    func step(_ frames: Int) {
        pause()
        seek(time + Double(frames) / max(project.fps, 1))
    }

    // MARK: Projeto

    private func scheduleSave() {
        saveTask?.cancel()
        let p = project, url = projectURL
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            try? p.save(to: url)
        }
    }

    func saveNow() { try? project.save(to: projectURL) }

    func close() {
        pause()
        saveNow()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.replaceCurrentItem(with: nil)
    }

    // MARK: Abrir

    static func open(video: URL) async throws -> StudioModel {
        let url = StudioProject.projectURL(for: video)
        let tel = try? RecordingTelemetry.read(InputMonitor.telemetryURL(for: video))
        if var p = try? StudioProject.load(url) {   // reabrir mantém tudo editável
            p.videoPath = video.path
            return StudioModel(project: p, telemetry: tel, projectURL: url)
        }
        let asset = AVURLAsset(url: video)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw StudioComposer.Failure.noVideo }
        let size = try await track.load(.naturalSize)
        let fps = Double(try await track.load(.nominalFrameRate))
        let duration = try await asset.load(.duration).seconds
        var p = StudioProject(videoPath: video.path, duration: duration, size: size, fps: fps > 0 ? fps : 30)
        p.regenerateAutoZoom(tel)
        return StudioModel(project: p, telemetry: tel, projectURL: url)
    }
}

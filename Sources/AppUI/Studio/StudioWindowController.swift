import AppKit
import AVFoundation
import Studio
import SwiftUI

/// Uma janela do Studio por vídeo. Atalhos: Espaço, J/K/L, ←/→, S, Z, ⌫, ⌘Z/⇧⌘Z, ⌘E exporta.
@MainActor
final class StudioWindowController: NSObject, NSWindowDelegate {
    let model: StudioModel
    let window: NSWindow
    private let capture: CaptureService
    private let prefs: Preferences
    private var keyMonitor: Any?
    var onClose: (StudioWindowController) -> Void = { _ in }

    init(model: StudioModel, capture: CaptureService, prefs: Preferences) {
        self.model = model
        self.capture = capture
        self.prefs = prefs
        window = AppController.window(size: CGSize(width: 1320, height: 830), title: model.title)
        super.init()
        window.styleMask.formUnion([.resizable, .miniaturizable, .fullSizeContentView])
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = CGSize(width: 1040, height: 680)
        window.delegate = self
        window.contentView = NSHostingView(rootView: StudioView(model: model, onExport: { [weak self] in self?.export() }))
        window.setFrameAutosaveName("Studio")
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            return self.handle(e) ? nil : e
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        if window.firstResponder is NSTextView { return false }
        let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if cmd {
            if ch == "z" { shift ? model.redo() : model.undo(); return true }
            return false
        }
        switch e.keyCode {
        case 49: model.togglePlay()                                   // Espaço
        case 123: model.step(shift ? -10 : -1)                        // ←
        case 124: model.step(shift ? 10 : 1)                          // →
        case 51, 117: model.deleteSelection()                         // ⌫ ⌦
        case 53: model.selectedZoom = nil; model.selectedPiece = nil  // Esc
        default:
            switch ch {
            case "j": model.shuttle(model.player.rate < 0 ? max(-8, model.player.rate * 2) : -1)
            case "k": model.pause()
            case "l": model.shuttle(model.player.rate > 0 ? min(8, model.player.rate * 2) : 1)
            case "s": model.split()
            case "z": model.addZoom()
            default: return false
            }
        }
        return true
    }

    // MARK: Exportar em segundo plano (o Quick Access recebe o resultado)

    func export() {
        guard model.exporting == nil else { return }
        model.pause()
        model.saveNow()
        let p = model.project, tel = model.telemetry, gif = p.output == .gif
        let dest = FileNameTemplate.uniqueURL(in: prefs.saveFolder, name: "\(model.title) (Studio)", ext: gif ? "gif" : "mp4")
        let mp4 = gif ? FileManager.default.temporaryDirectory.appendingPathComponent("studio-\(UUID().uuidString).mp4") : dest
        model.exporting = 0
        ProgressToast.show("Exportando · 0%")
        let model = self.model, capture = self.capture
        Task { @MainActor in
            do {
                try await StudioComposer.exportMP4(p, telemetry: tel, to: mp4) { f in
                    Task { @MainActor in
                        let v = gif ? f * 0.6 : f
                        model.exporting = v
                        ProgressToast.show("Exportando · \(Int(v * 100))%")
                    }
                }
                if gif {
                    _ = try await GIFExporter.export(source: mp4, to: dest, quality: .social) { f in
                        Task { @MainActor in
                            model.exporting = 0.6 + f * 0.4
                            ProgressToast.show("Exportando GIF · \(Int((0.6 + f * 0.4) * 100))%")
                        }
                    }
                    try? FileManager.default.removeItem(at: mp4)
                }
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: gif ? dest : mp4))
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 960, height: 600)
                let thumb = try? await gen.image(at: CMTime(seconds: min(0.5, p.keptDuration / 2), preferredTimescale: 600)).image
                ProgressToast.hide()
                model.exporting = nil
                if let thumb {
                    capture.deliverMovie(url: dest, thumbnail: thumb, pixelSize: p.canvasSize, duration: p.keptDuration, kind: gif ? .gif : .video, app: nil)
                } else {
                    Toast.show("Exportado: \(dest.lastPathComponent)")
                }
            } catch {
                ProgressToast.hide()
                model.exporting = nil
                Toast.show("Não deu para exportar: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", style: .warning)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        model.close()
        onClose(self)
    }
}

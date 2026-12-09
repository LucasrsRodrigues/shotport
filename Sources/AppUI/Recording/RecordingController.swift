import AppKit
import AVFoundation
import Capture
import DesignSystem
import KeyboardShortcuts
import Recording
import Studio
import SwiftUI

/// Estado da gravação que a barra de controles, o contorno e a barra de menu mostram (tela 08).
@MainActor
@Observable
final class RecState {
    enum Phase { case idle, countdown, recording, paused, finishing }
    var phase: Phase = .idle
    var elapsed: Double = 0
    var gif = false
    var mic = false
    var system = true
    var micMuted = false
    var systemMuted = false
    var cursor = true
    var dnd = false
    var camera = false
    var cameraHidden = false
    var clicks = false
    var keys = false
    var level: Float = 0
    var progress: Double?          // exportando (GIF/MP4)
    var isActive: Bool { phase != .idle }
    var clock: String { String(format: "%02d:%02d", Int(elapsed) / 60, Int(elapsed) % 60) }
}

/// Gravação de tela (Onda 5): área, janela ou tela → MP4 (mic + áudio do sistema misturados) ou GIF.
@MainActor
final class RecordingController {
    let state = RecState()
    private let capture: CaptureService
    private let prefs: Preferences
    private var recorder: ScreenRecorder?
    private var target: RecordTarget?
    private var app: String?
    private var tempURL: URL?
    private var panels: [NSPanel] = []
    private var ticker: Task<Void, Never>?
    private var countdownCancel: (() -> Void)?
    private let mediaKeys = MediaKeys()
    // Onda 7: telemetria e janelas que entram no vídeo.
    private var input: InputMonitor?
    private var rings: ClickRings?
    private var keysHUD: KeystrokeHUD?
    private var cameraBubble: CameraBubble?
    private var effectsReady: Task<Void, Never>?
    var onChange: () -> Void = {}
    var onFinish: () -> Void = {}

    init(capture: CaptureService, prefs: Preferences) {
        self.capture = capture
        self.prefs = prefs
    }

    static var tempDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Shotport/Recordings")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // MARK: Começar (contagem 3-2-1, desligável)

    func begin(_ target: RecordTarget, gif: Bool, app: String?) {
        guard !state.isActive else { return }
        self.target = target
        self.app = app
        state.gif = gif
        state.mic = prefs.recordMicrophone && !gif
        state.system = prefs.recordSystemAudio && !gif
        state.micMuted = false; state.systemMuted = false
        state.cursor = prefs.recordShowsCursor
        state.dnd = prefs.doNotDisturbWhileRecording
        state.elapsed = 0
        state.progress = nil
        let isArea: Bool = if case .area = target { true } else { false }
        state.camera = prefs.recordCamera && isArea
        state.cameraHidden = false
        state.clicks = prefs.recordHighlightClicks && isArea
        state.keys = prefs.recordKeystrokes && isArea && InputMonitor.canReadKeys
        showRegion()
        effectsReady = Task { await self.showEffects() }
        guard prefs.recordCountdown else { Task { await startRecorder() }; return }
        state.phase = .countdown
        onChange()
        // Esc cancela durante a contagem (atalho temporário: o foco está no app que vai ser gravado).
        KeyboardShortcuts.setShortcut(.init(.escape), for: .cancelRecording)
        KeyboardShortcuts.onKeyUp(for: .cancelRecording) { [weak self] in self?.countdownCancel?() }
        countdownCancel = Countdown.run(seconds: 3, around: frameRect(target), caption: "Antes de gravar · Esc cancela") { [weak self] in
            self?.endCountdownShortcut()
            Task { await self?.startRecorder() }
        } cancelled: { [weak self] in
            self?.endCountdownShortcut()
            self?.reset()
        }
    }

    private func endCountdownShortcut() {
        countdownCancel = nil
        KeyboardShortcuts.removeHandler(for: .cancelRecording)
        KeyboardShortcuts.setShortcut(nil, for: .cancelRecording)
    }

    private func frameRect(_ t: RecordTarget) -> CGRect {
        switch t { case .area(let r, _): r; case .window(let w): w.frame }
    }

    /// Câmera (pede permissão na primeira vez), anéis e teclas aparecem já na contagem.
    private func showEffects() async {
        guard let target, case .area(let r, _) = target else { return }
        let region = Self.appKitRect(r)
        if state.clicks { let c = ClickRings(); c.show(); rings = c }
        if state.keys { let k = KeystrokeHUD(region: region, allKeys: prefs.recordAllKeys); k.show(); keysHUD = k }
        if state.camera {
            guard await CameraBubble.requestAccess() else {
                state.camera = false
                Toast.show("Sem acesso à câmera: libere em Ajustes do Sistema › Privacidade e Segurança", symbol: "web.camera", style: .warning)
                return
            }
            guard state.isActive, let b = CameraBubble(region: region, shape: CameraShape(rawValue: prefs.recordCameraShape) ?? .circle) else {
                state.camera = false; return
            }
            b.show()
            cameraBubble = b
        }
    }

    private func hideEffects() {
        effectsReady?.cancel(); effectsReady = nil
        input?.stop(); input = nil
        rings?.close(); rings = nil
        keysHUD?.close(); keysHUD = nil
        cameraBubble?.close(); cameraBubble = nil
    }

    private var effectWindowIDs: [CGWindowID] {
        (rings?.windowIDs ?? []) + [keysHUD?.windowID, cameraBubble?.windowID].compactMap { $0 }
    }

    func toggleCamera() {
        guard let cameraBubble else { return }
        state.cameraHidden.toggle()
        cameraBubble.setHidden(state.cameraHidden)
        onChange()
    }

    static func appKitRect(_ r: CGRect) -> CGRect {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: mainH - r.maxY, width: r.width, height: r.height)
    }

    private func startRecorder() async {
        await effectsReady?.value
        guard let target else { return }
        let url = Self.tempDir.appendingPathComponent("\(UUID().uuidString).mov")
        let rec = ScreenRecorder(outputURL: url)
        let display: DisplayInfo?
        var cfg: RecordingConfig
        switch target {
        case .area(let r, let d):
            display = d
            cfg = RecordingConfig(displayID: d.id)
            cfg.sourceRect = CGRect(x: r.minX - d.frame.minX, y: r.minY - d.frame.minY, width: r.width, height: r.height)
        case .window(let w):
            display = ScreenGeometry.display(for: w.frame, in: DisplayInfo.all()) ?? DisplayInfo.all().first
            cfg = RecordingConfig(displayID: display?.id ?? CGMainDisplayID())
            cfg.windowID = w.id
        }
        cfg.fps = state.gif ? 30 : prefs.recordingFPS
        cfg.maxSize = state.gif ? CGSize(width: 1920, height: 1920) : CGSize(width: 3840, height: 2160)
        cfg.bitsPerPixel = 0.08
        cfg.showsCursor = state.cursor
        cfg.systemAudio = state.system
        cfg.microphone = state.mic
        cfg.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "app.shotport.mac"]
        cfg.includedWindowIDs = effectWindowIDs
        _ = display
        do {
            try await rec.start(cfg)
        } catch {
            reset()
            capture.onError?("Não deu para começar a gravar: \(error.localizedDescription)")
            return
        }
        recorder = rec
        tempURL = url
        let monitor = InputMonitor(region: frameRect(target))
        monitor.onClick = { [weak self] p, b in self?.rings?.ring(at: p, right: b == .right) }
        monitor.onKey = { [weak self] k in self?.keysHUD?.key(k) }
        monitor.start()
        input?.stop()
        input = monitor
        if state.dnd { FocusMode.set(true) }
        state.phase = .recording
        mediaKeys.onKey = { [weak self] k in
            switch k {
            case .playPause: self?.togglePause()
            case .next: self?.stop()
            case .previous: break   // reiniciar apagaria a gravação: fica só no botão
            }
        }
        mediaKeys.start()
        onChange()
        ticker = Task { @MainActor [weak self] in
            var n = 0
            while let self, self.state.phase == .recording || self.state.phase == .paused, !Task.isCancelled {
                self.state.elapsed = rec.elapsed()
                self.state.level = rec.audioLevel()
                if n % 4 == 0 { self.mediaKeys.update(paused: self.state.phase == .paused, elapsed: self.state.elapsed) }
                self.onChange()
                n += 1
                if n % 8 == 0, Self.freeBytes(self.prefs.saveFolder) < 500_000_000 { self.diskFull(); return }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    // MARK: Controles

    func togglePause() {
        guard let recorder else { return }
        switch state.phase {
        case .recording: state.phase = .paused; recorder.setPaused(true); input?.pause()
        case .paused: state.phase = .recording; recorder.setPaused(false); input?.resume()
        default: return
        }
        mediaKeys.update(paused: state.phase == .paused, elapsed: state.elapsed)
        onChange()
    }

    func setMuted(mic: Bool? = nil, system: Bool? = nil) {
        if let mic { state.micMuted = mic }
        if let system { state.systemMuted = system }
        recorder?.setMuted(microphone: state.micMuted, system: state.systemMuted)
    }

    /// Parar e salvar (⌘⇧2 de novo, ■ ou clique na barra de menu).
    func stop() {
        guard let recorder, let tempURL, state.phase == .recording || state.phase == .paused else {
            if state.phase == .countdown { countdownCancel?() }
            return
        }
        self.recorder = nil
        ticker?.cancel()
        mediaKeys.stop()
        state.phase = .finishing
        input?.stop()
        let telemetry = input?.telemetry
        hideEffects()
        hideRegion()
        onChange()
        let gif = state.gif, app = self.app
        Task { @MainActor in
            do {
                let stats = try await recorder.stop()
                try await self.export(tempURL, gif: gif, duration: stats.duration, size: stats.videoSize, app: app, telemetry: telemetry)
            } catch {
                self.capture.onError?("A gravação não pôde ser salva: \(error.localizedDescription)")
            }
            self.reset()
        }
    }

    /// ↻ Reiniciar: joga fora o que foi gravado e começa de novo, sem contagem.
    func restart() {
        guard let recorder, let tempURL else { return }
        self.recorder = nil
        ticker?.cancel()
        Task { @MainActor in
            _ = try? await recorder.stop()
            try? FileManager.default.removeItem(at: tempURL)
            self.state.elapsed = 0
            await self.startRecorder()
        }
    }

    /// 🗑 Descartar.
    func discard() {
        guard let recorder, let tempURL else { reset(); return }
        self.recorder = nil
        ticker?.cancel()
        Task { @MainActor in
            _ = try? await recorder.stop()
            try? FileManager.default.removeItem(at: tempURL)
            self.reset()
            Toast.show("Gravação descartada", symbol: "trash", style: .info)
        }
    }

    private func reset() {
        ticker?.cancel()
        mediaKeys.stop()
        recorder = nil
        hideEffects()
        if state.dnd, tempURL != nil || state.phase != .idle { FocusMode.set(false) }
        tempURL = nil
        hideRegion()
        state.phase = .idle
        state.progress = nil
        ProgressToast.hide()
        onChange()
        onFinish()
    }

    // MARK: Exportar (MP4 com áudio misturado, ou GIF)

    private func export(_ mov: URL, gif: Bool, duration: Double, size: CGSize, app: String?, telemetry: RecordingTelemetry?) async throws {
        let name = FileNameTemplate(prefs.fileNameTemplate).render(date: Date(), app: app, mode: gif ? "GIF" : "Gravação")
        let dest = FileNameTemplate.uniqueURL(in: prefs.saveFolder, name: name, ext: gif ? "gif" : "mp4")
        // Cursor, cliques e teclas para o Studio (Onda 8). Não atrapalha se falhar.
        try? telemetry?.write(to: InputMonitor.telemetryURL(for: dest))
        if gif {
            ProgressToast.show("Exportando GIF · 0%")
            _ = try await GIFExporter.export(source: mov, to: dest, quality: .social) { p in
                Task { @MainActor in ProgressToast.show("Exportando GIF · \(Int(p * 100))%") }
            }
        } else {
            ProgressToast.show("Salvando vídeo…")
            do { try await MovieFinalizer.finalize(mov, to: dest) } catch {
                // Plano B: guarda o .mov original (o vídeo continua bom, só com 2 faixas de áudio).
                try FileManager.default.moveItem(at: mov, to: dest.deletingPathExtension().appendingPathExtension("mov"))
                ProgressToast.hide()
                try await deliver(dest.deletingPathExtension().appendingPathExtension("mov"), from: nil, gif: false, duration: duration, size: size, app: app)
                return
            }
        }
        ProgressToast.hide()
        try await deliver(dest, from: mov, gif: gif, duration: duration, size: size, app: app)
        try? FileManager.default.removeItem(at: mov)
    }

    private func deliver(_ url: URL, from mov: URL?, gif: Bool, duration: Double, size: CGSize, app: String?) async throws {
        let thumbSource = mov ?? url
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: thumbSource))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 600)
        let thumb = (try? await gen.image(at: CMTime(seconds: min(0.5, duration / 2), preferredTimescale: 600)).image)
            ?? Self.blank(size)
        capture.deliverMovie(url: url, thumbnail: thumb, pixelSize: size, duration: duration, kind: gif ? .gif : .video, app: app)
    }

    private static func blank(_ size: CGSize) -> CGImage {
        let ctx = CGContext(data: nil, width: 16, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.2, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 10))
        return ctx.makeImage()!
    }

    // MARK: Disco cheio (tela 13 E): para com < 500 MB e guarda o que já foi gravado

    static func freeBytes(_ folder: URL) -> Int64 {
        (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
    }

    private func diskFull() {
        let secs = state.elapsed
        stop()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Gravação parada: disco quase cheio"
        alert.informativeText = "Salvamos os primeiros \(String(format: "%d:%02d", Int(secs) / 60, Int(secs) % 60)) com segurança.\nLibere espaço para continuar gravando."
        alert.addButton(withTitle: "Mostrar no Finder")
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(prefs.saveFolder) }
    }

    // MARK: Contorno (vermelho tracejado, fora escurece 18%) e barra de controles

    private func showRegion() {
        guard let target else { return }
        hideRegion()
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let r = frameRect(target)
        let region = CGRect(x: r.minX, y: mainH - r.maxY, width: r.width, height: r.height)
        let fullscreen = NSScreen.screens.contains { $0.frame == region }
        for screen in NSScreen.screens where !fullscreen {
            let p = Self.panel(screen.frame, mouse: false)
            p.contentView = RecordFrameView(hole: region.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
            panels.append(p)
        }
        let screen = NSScreen.screens.first { $0.frame.intersects(region) } ?? NSScreen.screens[0]
        let host = NSHostingView(rootView: RecordControls(state: state, controller: self))
        let s = host.fittingSize
        var y = region.minY - s.height - 4
        if y < screen.visibleFrame.minY { y = region.minY + 12 }          // tela cheia: dentro, embaixo
        let x = min(max(screen.visibleFrame.minX, region.midX - s.width / 2), screen.visibleFrame.maxX - s.width)
        let bar = Self.panel(CGRect(x: x, y: y, width: s.width, height: s.height), mouse: true)
        bar.contentView = host
        bar.isMovableByWindowBackground = true
        panels.append(bar)
        for p in panels { p.orderFrontRegardless() }
    }

    private func hideRegion() {
        for p in panels { p.orderOut(nil) }
        panels = []
    }

    private static func panel(_ frame: CGRect, mouse: Bool) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = !mouse
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

final class RecordFrameView: NSView {
    let hole: CGRect
    init(hole: CGRect) { self.hole = hole; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(rect: bounds)
        p.append(NSBezierPath(rect: hole))
        p.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.18).setFill()
        p.fill()
        let b = NSBezierPath(rect: hole.insetBy(dx: -2, dy: -2))
        b.lineWidth = 2
        b.setLineDash([6, 4], count: 2, phase: 0)
        DS.Status.rec.nsColor.setStroke()
        b.stroke()
    }
}

// MARK: - Barra de controles + fontes (tela 08 itens 2 e 4)

struct RecordControls: View {
    let state: RecState
    let controller: RecordingController

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                HStack(spacing: 6) {
                    RecDot(paused: state.phase == .paused)
                    Text(verbatim: state.clock).font(DS.Font.mono).foregroundStyle(DS.Label.primary).monospacedDigit()
                }
                .padding(.horizontal, 8)
                button(state.phase == .paused ? "play.fill" : "pause.fill", state.phase == .paused ? "Continuar (⏯)" : "Pausar (⏯)") { controller.togglePause() }
                button("stop.fill", "Parar e salvar (⏭ ou ⌘⇧2)") { controller.stop() }
                button("arrow.counterclockwise", "Reiniciar") { controller.restart() }
                button("trash", "Descartar") { controller.discard() }
            }
            .padding(4)
            .background(DS.Background.elevated, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.separator))

            HStack(spacing: 2) {
                source(state.micMuted ? "mic.slash.fill" : "mic.fill", on: state.mic && !state.micMuted, enabled: state.mic,
                       help: state.mic ? "Microfone (clique: mudo)" : "Microfone desligado (Ajustes › Gravação)") { controller.setMuted(mic: !state.micMuted) }
                source(state.systemMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", on: state.system && !state.systemMuted, enabled: state.system,
                       help: state.system ? "Áudio do sistema (clique: mudo)" : "Áudio do sistema desligado") { controller.setMuted(system: !state.systemMuted) }
                source(state.cameraHidden ? "video.slash.fill" : "web.camera", on: state.camera && !state.cameraHidden, enabled: state.camera,
                       help: state.camera ? "Câmera (clique: esconde/mostra)" : "Câmera desligada (Ajustes › Gravação)") { controller.toggleCamera() }
                source("cursorarrow", on: state.cursor, enabled: false, help: state.cursor ? "Cursor aparece no vídeo" : "Cursor escondido") {}
                source("keyboard", on: state.clicks || state.keys, enabled: false,
                       help: state.clicks || state.keys ? "Destacando \([state.clicks ? "cliques" : nil, state.keys ? "teclas" : nil].compactMap { $0 }.joined(separator: " e "))" : "Cliques e teclas desligados (Ajustes › Gravação)") {}
                source("moon.fill", on: state.dnd, enabled: false, help: state.dnd ? "Não Perturbe ligado" : "Não Perturbe desligado") {}
                LevelMeter(level: state.level).frame(width: 26, height: 14).padding(.horizontal, 4)
            }
            .padding(4)
            .background(DS.Background.elevated, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.separator))
        }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        .padding(10)
    }

    private func button(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.Label.primary)
                .frame(width: 26, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private func source(_ symbol: String, on: Bool, enabled: Bool, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(DS.accent) : AnyShapeStyle(DS.Label.tertiary))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).help(help)
    }
}

/// Ponto vermelho que pulsa a 1 Hz; amarelo e parado quando pausado.
struct RecDot: View {
    let paused: Bool
    @State private var dim = false
    var body: some View {
        Circle().fill(paused ? AnyShapeStyle(DS.Status.warning) : AnyShapeStyle(DS.Status.rec))
            .frame(width: 8, height: 8)
            .opacity(paused ? 1 : (dim ? 0.35 : 1))
            .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) { dim = true } }
    }
}

struct LevelMeter: View {
    let level: Float
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                let on = Float(i) < level * 7
                RoundedRectangle(cornerRadius: 1).fill(on ? AnyShapeStyle(DS.Status.success) : AnyShapeStyle(DS.Label.tertiary.opacity(0.5)))
                    .frame(width: 3, height: CGFloat(5 + i * 2))
            }
        }
        .animation(.linear(duration: 0.1), value: level)
    }
}

// MARK: - Progresso de exportação (tela 13 D)

@MainActor
enum ProgressToast {
    private static var panel: NSPanel?
    private static var host: NSHostingView<ToastView>?

    static func show(_ text: String) {
        let view = ToastView(text: text, symbol: "arrow.down.circle", style: .info)
        if let host, let panel {
            host.rootView = view
            let s = host.fittingSize
            panel.setFrame(CGRect(x: panel.frame.midX - s.width / 2, y: panel.frame.minY, width: s.width, height: s.height), display: true)
            return
        }
        let h = NSHostingView(rootView: view)
        let s = h.fittingSize
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let p = NSPanel(contentRect: CGRect(x: screen.visibleFrame.midX - s.width / 2, y: screen.visibleFrame.minY + 40, width: s.width, height: s.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = h
        p.orderFrontRegardless()
        panel = p; host = h
    }

    static func hide() { panel?.orderOut(nil); panel = nil; host = nil }
}

// MARK: - Não Perturbe

/// O macOS não tem API pública para o Foco. Se a pessoa criou no app Atalhos os atalhos
/// "Shotport Não Perturbe Ligar" e "Shotport Não Perturbe Desligar", eles são usados.
enum FocusMode {
    static let onName = "Shotport Não Perturbe Ligar"
    static let offName = "Shotport Não Perturbe Desligar"

    static func set(_ on: Bool) {
        let name = on ? onName : offName
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["run", name]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }

    /// Os dois atalhos existem?
    static func isConfigured() -> Bool {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["list"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return out.contains(onName) && out.contains(offName)
    }
}

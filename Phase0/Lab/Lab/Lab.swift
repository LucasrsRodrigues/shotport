import AppKit
import AVFoundation
import Capture
import Carbon.HIToolbox
import Combine
import Recording
import SwiftUI
import UniformTypeIdentifiers

func secs(_ d: Duration) -> Double { Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
func ms(_ d: Duration) -> Double { secs(d) * 1000 }
func pct(_ a: [Double], _ p: Double) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count - 1) * p))] }

@MainActor
final class Lab: ObservableObject {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Shotport-Lab")
    static let logURL = dir.appendingPathComponent("results.log")
    static let outDir = dir.appendingPathComponent("out")

    @Published var log = ""
    @Published var screenPermission = false
    @Published var axPermission = false
    let overlay = OverlayController()
    private var hotKey: EventHotKeyRef?

    init() {
        try? FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        log = (try? String(contentsOf: Self.logURL, encoding: .utf8)) ?? ""
    }

    func say(_ s: String) {
        let line = "[\(Date().formatted(date: .omitted, time: .standard))] \(s)\n"
        log += line
        if let h = try? FileHandle(forWritingTo: Self.logURL) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: Self.logURL) }
    }

    func refreshPermissions() { screenPermission = CGPreflightScreenCaptureAccess(); axPermission = AXIsProcessTrusted() }
    func requestPermissions() {
        CGRequestScreenCaptureAccess()
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        refreshPermissions()
    }

    func run(_ name: String) async {
        refreshPermissions()
        say("── \(name) · Gravação de Tela \(screenPermission ? "sim" : "NÃO") · Acessibilidade \(axPermission ? "sim" : "não")")
        do {
            switch name {
            case "capture": try await captureTest()
            case "scroll": try await scrollTest(auto: false)
            case "autoscroll": try await scrollTest(auto: true)
            case "record15": try await recordTest(seconds: 15)
            case "record600": try await recordTest(seconds: 600)
            case "overlay": await overlayTest(source: "botão")
            case "signature": signatureTest()
            case "request": requestPermissions()
            case "pixeltest": try await pixelTest()
            default: say("prova desconhecida")
            }
        } catch { say("ERRO: \(error.localizedDescription)") }
    }

    // MARK: 1 · Captura de área

    func captureTest() async throws {
        let displays = DisplayInfo.all()
        say("monitores: " + displays.map { "#\($0.id) \(Int($0.frame.width))×\(Int($0.frame.height)) pt @\(Int($0.scale))x" }.joined(separator: ", "))
        let capturer = AreaCapturer(excludingBundleIDs: [Bundle.main.bundleIdentifier ?? ""])
        let t0 = ContinuousClock.now
        try await capturer.refresh()
        say(String(format: "SCShareableContent (fora do clique): %.0f ms", ms(ContinuousClock.now - t0)))

        for d in displays {
            let f = d.frame
            let full = try await capturer.capture(rect: f, on: d)
            let rects: [(String, CGRect)] = [
                ("400×300", CGRect(x: f.midX - 200, y: f.midY - 150, width: 400, height: 300)),
                ("fracionária", CGRect(x: f.minX + 123.3, y: f.minY + 77.7, width: 333.5, height: 201.25)),
                ("tela toda", f),
            ]
            for (label, r) in rects {
                for method in AreaCapturer.Method.allCases {
                    var times: [Double] = [], thumbs: [Double] = []
                    var image: CGImage?
                    for _ in 0..<20 {
                        let c = ContinuousClock.now
                        let img = try await capturer.capture(rect: r, on: d, method: method)
                        let afterCapture = ContinuousClock.now
                        _ = Thumbnail.make(img)   // miniatura 240×150 do Quick Access
                        times.append(ms(afterCapture - c)); thumbs.append(ms(ContinuousClock.now - c)); image = img
                    }
                    guard let image else { continue }
                    let src = ScreenGeometry.sourceRect(for: r, on: d)
                    let expect = ScreenGeometry.pixelSize(of: src, scale: d.scale)
                    let sizeOK = image.width == expect.width && image.height == expect.height
                    // Pixel exato: a área tem que ser igual ao mesmo pedaço da captura da tela toda.
                    let crop = full.cropping(to: CGRect(x: src.minX * d.scale, y: src.minY * d.scale, width: CGFloat(expect.width), height: CGFloat(expect.height)))
                    let diff = crop.map { PixelDiff.fraction($0, image) } ?? -1
                    say(String(format: "#%d %@ %@: %d×%d px (esperado %d×%d %@) · captura mediana %.0f ms p95 %.0f · com miniatura %.0f ms · difere da tela toda %.2f%%",
                               d.id, label, method.rawValue, image.width, image.height, expect.width, expect.height, sizeOK ? "✓" : "✗",
                               pct(times, 0.5), pct(times, 0.95), pct(thumbs, 0.5), diff * 100))
                    if method == .filter, label == "fracionária" { try PNG.write(image, to: Self.outDir.appendingPathComponent("captura-\(d.id).png")) }
                }
            }
        }
        // Clique → miniatura na tela: captura + painel flutuante exibido.
        if let d = displays.first {
            var t: [Double] = []
            for _ in 0..<10 {
                let c = ContinuousClock.now
                let img = try await capturer.capture(rect: CGRect(x: d.frame.midX - 300, y: d.frame.midY - 200, width: 600, height: 400), on: d)
                let panel = ThumbnailPanel(image: Thumbnail.make(img))
                panel.show()
                t.append(ms(ContinuousClock.now - c))
                try await Task.sleep(for: .milliseconds(120))
                panel.close()
            }
            say(String(format: "clique → miniatura visível: mediana %.0f ms, p95 %.0f ms (critério < 150 ms)", pct(t, 0.5), pct(t, 0.95)))
        }
    }

    /// Diferenças entre capturas feitas uma logo após a outra: ruído da tela × método × cor.
    func pixelTest() async throws {
        guard let d = DisplayInfo.all().first else { return }
        let cap = AreaCapturer(excludingBundleIDs: [Bundle.main.bundleIdentifier ?? ""])
        try await cap.refresh()
        let r = CGRect(x: d.frame.midX - 200, y: d.frame.midY - 150, width: 400, height: 300)
        let a = try await cap.capture(rect: d.frame, on: d), b = try await cap.capture(rect: d.frame, on: d)
        say(String(format: "tela toda filter×filter seguidas: %.2f%% (bytes crus %.2f%%) · espaço %@", PixelDiff.fraction(a, b) * 100, PixelDiff.raw(a, b) * 100, a.colorSpace?.name as String? ?? "?"))
        let f = try await cap.capture(rect: r, on: d), g = try await cap.capture(rect: r, on: d, method: .rect)
        say(String(format: "400×300 filter×rect seguidas: %.2f%% (crus %.2f%%) · espaços %@ / %@ · bpc %d/%d", PixelDiff.fraction(f, g) * 100, PixelDiff.raw(f, g) * 100,
                   f.colorSpace?.name as String? ?? "?", g.colorSpace?.name as String? ?? "?", f.bitsPerComponent, g.bitsPerComponent))
        let src = ScreenGeometry.sourceRect(for: r, on: d)
        let full = try await cap.capture(rect: d.frame, on: d)
        let area = try await cap.capture(rect: r, on: d)
        let crop = full.cropping(to: CGRect(x: src.minX * d.scale, y: src.minY * d.scale, width: CGFloat(area.width), height: CGFloat(area.height)))!
        say(String(format: "área × recorte da tela toda (filter, seguidas): %.2f%% (crus %.2f%%)", PixelDiff.fraction(crop, area) * 100, PixelDiff.raw(crop, area) * 100))
        try PNG.write(area, to: Self.outDir.appendingPathComponent("px-area.png")); try PNG.write(crop, to: Self.outDir.appendingPathComponent("px-crop.png"))
    }

    // MARK: 2 · Rolagem real

    func scrollTest(auto: Bool) async throws {
        guard let (owner, bounds) = FrontWindow.find() else { say("nenhuma janela de outro app na frente"); return }
        // Área: janela sem a barra de título (28 pt), como o usuário selecionaria o conteúdo.
        let area = CGRect(x: bounds.minX, y: bounds.minY + 28, width: bounds.width, height: bounds.height - 28)
        let displays = DisplayInfo.all()
        guard let d = ScreenGeometry.display(for: area, in: displays) else { say("janela fora das telas"); return }
        say("rolagem em \(owner): \(Int(area.width))×\(Int(area.height)) pt · \(auto ? "rolagem automática" : "role você por 20 s")")
        let capturer = AreaCapturer(excludingBundleIDs: [Bundle.main.bundleIdentifier ?? ""])
        try await capturer.refresh()
        let session = ScrollSession(method: .auto)
        let start = ContinuousClock.now
        var step = 0
        var captureMs: [Double] = []
        while ContinuousClock.now - start < .seconds(auto ? 40 : 20), !session.isFull {
            let c = ContinuousClock.now
            let frame = try await capturer.capture(rect: area, on: d)
            captureMs.append(ms(ContinuousClock.now - c))
            let r = session.add(frame)
            if auto {
                if case .noChange = r, step > 3 { break }   // chegou ao fim da página
                // Passos variados: devagar, médio e "trackpad rápido" (até ~80% da área).
                let px = [-120, -260, -420, -600, -200][step % 5]
                ScrollEvent.post(pixels: Int32(px), at: CGPoint(x: area.midX, y: area.midY))
                step += 1
                try await Task.sleep(for: .milliseconds(150))
            } else {
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        let s = session.stats
        let url = Self.outDir.appendingPathComponent("rolagem-\(owner.replacingOccurrences(of: " ", with: "_"))-\(Int(Date().timeIntervalSince1970)).png")
        if let img = session.image { try PNG.write(img, to: url) }
        say(String(format: "rolagem: %d quadros, juntou %d, iguais %d, falhas %d, subiu %d, Vision %d · fixos topo %d/rodapé %d px · altura %d px · captura mediana %.0f ms → %@",
                   s.frames, s.stitched, s.unchanged, s.failed, s.reversed, s.visionFallbacks, session.fixed?.header ?? 0, session.fixed?.footer ?? 0,
                   session.height, pct(captureMs, 0.5), url.lastPathComponent))
    }

    // MARK: 3 · Gravação

    func recordTest(seconds: Int) async throws {
        guard let d = DisplayInfo.all().first else { return }
        let url = Self.outDir.appendingPathComponent("gravacao-\(seconds)s.mov")
        let rec = ScreenRecorder(outputURL: url)
        var cfg = RecordingConfig(displayID: d.id)
        cfg.excludedBundleIDs = []
        cfg.excludesOwnAudio = false
        let beeper = SyncBeacon()
        let cpu0 = CPU.now()
        let wall0 = ContinuousClock.now
        try await rec.start(cfg)
        say("gravando \(seconds) s em 1080p60 com mic + áudio do sistema (flash + bipe a cada 2 s para medir a sincronia)")
        beeper.start()
        for i in 0..<seconds {
            try await Task.sleep(for: .seconds(1))
            if i % 60 == 59 { say("  \(i + 1) s: \(rec.snapshot())") }
        }
        beeper.stop()
        let stats = try await rec.stop()
        let cpu = (CPU.now() - cpu0) / secs(ContinuousClock.now - wall0)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        say(String(format: "gravação: %@ · CPU do processo %.0f%% de um núcleo · arquivo %.1f MB", stats.description, cpu * 100, Double(size) / 1_048_576))
        let r = beeper.rectInVideo(display: d, videoSize: stats.videoSize)
        say("sincronia: rode  Phase0/.build/release/shot sync \"\(url.path)\" \(Int(r.midX)) \(Int(r.midY))")
    }

    // MARK: 6 · Overlay

    func overlayTest(source: String) async {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let dt = overlay.show()
        try? await Task.sleep(for: .milliseconds(250))
        let after = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let key = NSApp.isActive
        say(String(format: "overlay (%@): visível em %.1f ms em %d tela(s) · app da frente antes %@ / depois %@ · Shotport ativo %@",
                   source, dt, NSScreen.screens.count, front, after, key ? "SIM (roubou o foco)" : "não"))
        try? await Task.sleep(for: .milliseconds(900))
        overlay.hide()
    }

    func registerHotKey() {
        // ⌃⌥⌘S global (Carbon, sem permissão).
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in await (NSApp.delegate as? AppDelegate)?.lab.overlayTest(source: "atalho") }
            return noErr
        }, 1, &spec, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x53485054, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }

    // MARK: 7 · Assinatura

    func signatureTest() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-dr", "-", Bundle.main.bundlePath]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try? p.run(); p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let req = out.split(separator: "\n").first { $0.contains("designated") }.map(String.init) ?? out
        say("assinatura: \(req.trimmingCharacters(in: .whitespaces)) · Gravação de Tela \(CGPreflightScreenCaptureAccess() ? "concedida" : "NÃO")")
    }
}

import AppKit
import ApplicationServices
import AVFoundation
import DesignSystem
import QuartzCore
import Recording
import SwiftUI

// Onda 7 — gravação rica (tela 08 itens 5–7): telemetria, anéis nos cliques, teclas e webcam.
// As janelas daqui entram no vídeo (RecordingConfig.includedWindowIDs); o resto do app fica de fora.

// MARK: - Telemetria (cursor 60 Hz, cliques, teclas)

/// Ouve o mouse e o teclado durante a gravação. Cliques não precisam de permissão; teclas só com
/// Acessibilidade liberada (sem ela, o monitor global de teclado não recebe nada).
@MainActor
final class InputMonitor {
    /// Área gravada em coordenadas globais do CoreGraphics (y para baixo).
    private let region: CGRect
    private var clock = TelemetryClock()
    private(set) var telemetry: RecordingTelemetry
    private var monitors: [Any] = []
    private var poll: Timer?
    private var last = CGPoint(x: -1, y: -1)
    var onClick: (CGPoint, RecordingTelemetry.Click.Button) -> Void = { _, _ in }   // ponto global CG
    var onKey: (KeyStroke) -> Void = { _ in }

    init(region: CGRect) {
        self.region = region
        telemetry = RecordingTelemetry(size: region.size)
    }

    static var canReadKeys: Bool { AXIsProcessTrusted() }

    func start() {
        clock.begin(at: Self.now)
        let mouse = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            let button: RecordingTelemetry.Click.Button = e.type == .leftMouseDown ? .left : e.type == .rightMouseDown ? .right : .other
            MainActor.assumeIsolated { self?.click(button) }
        }
        let keys = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard let k = KeyStroke(event: e) else { return }
            MainActor.assumeIsolated { self?.key(k) }
        }
        monitors = [mouse, keys].compactMap { $0 }
        poll = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        poll?.invalidate(); poll = nil
    }

    func pause() { clock.pause(at: Self.now) }
    func resume() { clock.resume(at: Self.now) }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private static func mouseCG() -> CGPoint {
        let m = NSEvent.mouseLocation
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: m.x, y: h - m.y)
    }

    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - region.minX, y: p.y - region.minY) }

    private func sample() {
        guard let t = clock.time(at: Self.now) else { return }
        let p = Self.mouseCG()
        guard p != last else { return }
        last = p
        let l = local(p)
        telemetry.cursor.append(.init(t: t, x: l.x, y: l.y))
    }

    private func click(_ b: RecordingTelemetry.Click.Button) {
        let p = Self.mouseCG()
        guard let t = clock.time(at: Self.now) else { return }
        let l = local(p)
        telemetry.clicks.append(.init(t: t, x: l.x, y: l.y, button: b))
        onClick(p, b)
    }

    private func key(_ k: KeyStroke) {
        guard let t = clock.time(at: Self.now) else { return }
        telemetry.keys.append(.init(t: t, text: k.caps.joined(), hasModifier: k.hasModifier))
        onKey(k)
    }

    /// Onde fica o .json de uma gravação salva: `Application Support/Shotport/Telemetry/<arquivo>.json`.
    static func telemetryURL(for video: URL) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shotport/Telemetry/\(video.deletingPathExtension().lastPathComponent).json")
    }
}

/// Uma tecla como aparece na tela: ["⌘", "⇧", "K"].
struct KeyStroke: Equatable {
    var caps: [String]
    var hasModifier: Bool

    init(caps: [String], hasModifier: Bool) { self.caps = caps; self.hasModifier = hasModifier }

    init?(event e: NSEvent) {
        guard let key = Self.name(keyCode: e.keyCode, chars: e.charactersIgnoringModifiers) else { return nil }
        self = Self.make(flags: e.modifierFlags, key: key)
    }

    static func make(flags: NSEvent.ModifierFlags, key: String) -> KeyStroke {
        var caps: [String] = []
        if flags.contains(.control) { caps.append("⌃") }
        if flags.contains(.option) { caps.append("⌥") }
        if flags.contains(.shift) { caps.append("⇧") }
        if flags.contains(.command) { caps.append("⌘") }
        // ⇧ sozinho com letra é só uma maiúscula: não conta como atalho.
        let real = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)
        caps.append(key)
        return KeyStroke(caps: caps, hasModifier: real)
    }

    static func name(keyCode: UInt16, chars: String?) -> String? {
        switch keyCode {
        case 36, 76: return "↩"
        case 48: return "⇥"
        case 49: return "Espaço"
        case 51: return "⌫"
        case 117: return "⌦"
        case 53: return "⎋"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 115: return "↖"
        case 119: return "↘"
        case 116: return "⇞"
        case 121: return "⇟"
        case 122: return "F1"; case 120: return "F2"; case 99: return "F3"; case 118: return "F4"
        case 96: return "F5"; case 97: return "F6"; case 98: return "F7"; case 100: return "F8"
        case 101: return "F9"; case 109: return "F10"; case 103: return "F11"; case 111: return "F12"
        default:
            guard let c = chars, !c.isEmpty, c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
            return c.uppercased()
        }
    }
}

// MARK: - Painéis que entram no vídeo

@MainActor
enum EffectPanel {
    static func make(_ frame: CGRect, mouse: Bool) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = !mouse
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

/// Anel accent 0 → 44 pt em 400 ms ease-out; botão direito azul (tela 08 item 6).
@MainActor
final class ClickRings {
    private var panels: [NSPanel] = []

    init() {
        for s in NSScreen.screens {
            let p = EffectPanel.make(s.frame, mouse: false)
            let v = NSView(frame: CGRect(origin: .zero, size: s.frame.size))
            v.wantsLayer = true
            p.contentView = v
            panels.append(p)
        }
    }

    var windowIDs: [CGWindowID] { panels.map { CGWindowID($0.windowNumber) } }
    func show() { panels.forEach { $0.orderFrontRegardless() } }
    func close() { panels.forEach { $0.orderOut(nil) }; panels = [] }

    /// `p` em coordenadas globais do CoreGraphics.
    func ring(at p: CGPoint, right: Bool) {
        let h = NSScreen.screens.first?.frame.height ?? 0
        let cocoa = CGPoint(x: p.x, y: h - p.y)
        guard let panel = panels.first(where: { $0.frame.contains(cocoa) }), let layer = panel.contentView?.layer else { return }
        let c = CGPoint(x: cocoa.x - panel.frame.minX, y: cocoa.y - panel.frame.minY)
        let color = right ? NSColor.systemBlue : DS.accent.nsColor
        let ring = CAShapeLayer()
        ring.frame = CGRect(x: c.x - 22, y: c.y - 22, width: 44, height: 44)
        ring.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 44, height: 44), transform: nil)
        ring.fillColor = color.withAlphaComponent(0.22).cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 3
        layer.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.05; grow.toValue = 1
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]; fade.keyTimes = [0, 0.6, 1]
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.4
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.opacity = 0
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "click")
        CATransaction.commit()
    }
}

/// Teclas na tela (tela 08 item 7): some 1,2 s depois da última tecla, fade 200 ms.
@MainActor
final class KeystrokeHUD {
    @Observable final class Model { var caps: [String] = []; var visible = false }
    private let model = Model()
    private let panel: NSPanel
    private let all: Bool
    private var hideTask: Task<Void, Never>?

    /// `region` em coordenadas do AppKit (y para cima).
    init(region: CGRect, allKeys: Bool) {
        all = allKeys
        let size = CGSize(width: 420, height: 64)
        panel = EffectPanel.make(CGRect(x: region.midX - size.width / 2, y: region.minY + 24, width: size.width, height: size.height), mouse: false)
        panel.contentView = NSHostingView(rootView: KeystrokeView(model: model))
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }
    func show() { panel.orderFrontRegardless() }
    func close() { hideTask?.cancel(); panel.orderOut(nil) }

    func key(_ k: KeyStroke) {
        guard all || k.hasModifier else { return }
        model.caps = k.caps
        withAnimation(.easeOut(duration: 0.12)) { model.visible = true }
        hideTask?.cancel()
        hideTask = Task { @MainActor [model] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { model.visible = false }
        }
    }
}

struct KeystrokeView: View {
    let model: KeystrokeHUD.Model
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(model.caps.enumerated()), id: \.offset) { _, c in
                Text(verbatim: c).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(minWidth: 30, minHeight: 30).padding(.horizontal, c.count > 1 ? 8 : 0)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.18)))
            }
        }
        .padding(8)
        .background(Color(hex: 0x1D1D1F).opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(model.visible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

// MARK: - Webcam (tela 08 item 5)

enum CameraShape: String, CaseIterable, Identifiable, Sendable {
    case circle, rounded, square, portrait
    var id: String { rawValue }
    var title: String {
        switch self { case .circle: "Círculo"; case .rounded: "Arredondado"; case .square: "Quadrado"; case .portrait: "Retrato" }
    }
    var size: CGSize {
        switch self {
        case .circle, .square: CGSize(width: 168, height: 168)
        case .rounded: CGSize(width: 220, height: 160)
        case .portrait: CGSize(width: 140, height: 240)
        }
    }
    func radius(for s: CGSize) -> CGFloat {
        switch self { case .circle: min(s.width, s.height) / 2; case .rounded, .portrait: 22; case .square: 8 }
    }
}

/// A sessão da câmera vive fora do MainActor (startRunning bloqueia).
private final class CameraSession: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.shotport.camera")

    func configure() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.beginConfiguration()
        session.sessionPreset = .high
        session.addInput(input)
        session.commitConfiguration()
        return true
    }

    func start() { queue.async { self.session.startRunning() } }
    func stop() { queue.async { self.session.stopRunning() } }
}

/// Bolha da câmera: arrasta e encaixa no canto mais perto da área; clique alterna o modo
/// apresentação (300 ms ease-in-out).
@MainActor
final class CameraBubble {
    private let camera = CameraSession()
    private let panel: NSPanel
    private let view: CameraView
    private let shape: CameraShape
    private let region: CGRect           // AppKit (y para cima)
    private var presenting = false
    private var corner = 3               // 0 ↖, 1 ↗, 2 ↙, 3 ↘

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    init?(region: CGRect, shape: CameraShape) {
        guard camera.configure() else { return nil }
        self.region = region
        self.shape = shape
        view = CameraView(session: camera.session, shape: shape)
        panel = EffectPanel.make(CGRect(origin: .zero, size: shape.size), mouse: true)
        panel.contentView = view
        view.onClick = { [weak self] in self?.togglePresentation() }
        view.onDragEnd = { [weak self] in self?.snap() }
        panel.setFrame(frame(corner: corner, size: shape.size), display: false)
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }
    var isVisible: Bool { panel.isVisible }

    func show() { camera.start(); panel.orderFrontRegardless() }
    func setHidden(_ hidden: Bool) {
        // Sem orderOut: a janela precisa continuar existindo para o filtro da gravação.
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = hidden ? 0 : 1 }
    }
    var hidden: Bool { panel.alphaValue < 0.5 }
    func close() { camera.stop(); panel.orderOut(nil) }

    private func frame(corner: Int, size: CGSize) -> CGRect {
        let m: CGFloat = 20
        let x = corner % 2 == 0 ? region.minX + m : region.maxX - m - size.width
        let y = corner < 2 ? region.maxY - m - size.height : region.minY + m
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func snap() {
        let c = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let left = c.x < region.midX, top = c.y > region.midY
        corner = (top ? 0 : 2) + (left ? 0 : 1)
        animate(to: presenting ? presentationFrame() : frame(corner: corner, size: shape.size))
    }

    private func presentationFrame() -> CGRect {
        let k = min(region.width * 0.6 / shape.size.width, region.height * 0.6 / shape.size.height, 3.2)
        let s = CGSize(width: shape.size.width * k, height: shape.size.height * k)
        return frame(corner: corner, size: s)
    }

    private func togglePresentation() {
        presenting.toggle()
        animate(to: presenting ? presentationFrame() : frame(corner: corner, size: shape.size))
    }

    private func animate(to f: CGRect) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrame(f, display: true)
        }
    }
}

final class CameraView: NSView {
    private let preview: AVCaptureVideoPreviewLayer
    private let shape: CameraShape
    private let border = CAShapeLayer()
    private var downAt: NSPoint?
    private var moved = false
    var onClick: () -> Void = {}
    var onDragEnd: () -> Void = {}

    init(session: AVCaptureSession, shape: CameraShape) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        self.shape = shape
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        preview.videoGravity = .resizeAspectFill
        if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true            // como um espelho, igual ao FaceTime
        }
        layer?.addSublayer(preview)
        border.fillColor = nil
        border.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        border.lineWidth = 3
        layer?.addSublayer(border)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        let r = shape.radius(for: bounds.size)
        layer?.cornerRadius = r
        layer?.cornerCurve = .continuous
        border.frame = bounds
        border.path = CGPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: max(0, r - 1.5), cornerHeight: max(0, r - 1.5), transform: nil)
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with e: NSEvent) { downAt = NSEvent.mouseLocation; moved = false }
    override func mouseDragged(with e: NSEvent) {
        guard let w = window, let start = downAt else { return }
        let m = NSEvent.mouseLocation
        if hypot(m.x - start.x, m.y - start.y) > 3 { moved = true }
        guard moved else { return }
        w.setFrameOrigin(NSPoint(x: w.frame.minX + e.deltaX, y: w.frame.minY - e.deltaY))
    }
    override func mouseUp(with e: NSEvent) {
        if moved { onDragEnd() } else { onClick() }
        downAt = nil
    }
}

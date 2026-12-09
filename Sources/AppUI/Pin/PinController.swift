import AppKit
import DesignSystem
import SwiftUI

/// Pins flutuantes (tela 07): imagem sempre no topo, em todas as Spaces, sem roubar o foco.
@MainActor
final class PinController {
    @Observable final class Pin: Identifiable {
        let id = UUID()
        let image: CGImage
        let scale: CGFloat
        var opacity: Double = 1 { didSet { apply() } }
        var locked = false { didSet { apply() } }
        var zoom: CGFloat = 1
        var hudVisible = false
        @ObservationIgnored weak var panel: PinPanel?
        @ObservationIgnored var hud: NSPanel?
        @ObservationIgnored var hovering = false
        @ObservationIgnored var overHUD = false
        @ObservationIgnored var hoverTask: Task<Void, Never>?

        init(image: CGImage, scale: CGFloat) { self.image = image; self.scale = scale }

        var naturalSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
        var title: String { "\(Int(naturalSize.width)) × \(Int(naturalSize.height))" }

        func apply() {
            panel?.ignoresMouseEvents = locked
            // Bloqueado = 60% + selo; os cliques passam para o app de baixo.
            panel?.alphaValue = locked ? min(opacity, 0.6) : opacity
            panel?.contentView?.needsDisplay = true
        }
    }

    private(set) var pins: [Pin] = []
    var onAnnotate: (CGImage, CGFloat) -> Void = { _, _ in }
    private var optionMonitor: Any?
    private var allHidden = false

    /// `rect` em pontos, espaço CoreGraphics (onde a captura estava). Sem ele, centraliza na tela do cursor.
    func pin(image: CGImage, scale: CGFloat, at rect: CGRect?) {
        let p = Pin(image: image, scale: scale)
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        var frame: CGRect
        if let r = rect {
            frame = CGRect(x: r.minX, y: mainH - r.maxY, width: r.width, height: r.height)
        } else {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
            var s = p.naturalSize
            let maxS = CGSize(width: screen.visibleFrame.width * 0.6, height: screen.visibleFrame.height * 0.6)
            let k = min(1, maxS.width / s.width, maxS.height / s.height)
            s = CGSize(width: s.width * k, height: s.height * k)
            p.zoom = k
            frame = CGRect(x: screen.visibleFrame.midX - s.width / 2, y: screen.visibleFrame.midY - s.height / 2, width: s.width, height: s.height)
        }
        let panel = PinPanel(frame: frame, controller: self, pin: p)
        p.panel = panel
        pins.append(p)
        // Entrada: scale 0,96 → 1 + fade 200 ms.
        panel.alphaValue = 0
        panel.setFrame(frame.insetBy(dx: frame.width * 0.02, dy: frame.height * 0.02), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
        installOptionMonitor()
    }

    func close(_ p: Pin) {
        p.hud?.orderOut(nil)
        p.panel?.orderOut(nil)
        pins.removeAll { $0 === p }
    }

    func copy(_ p: Pin) {
        CaptureService.copy(image: p.image, url: nil)
        Toast.show("Copiado para a área de transferência")
    }

    /// ⌥⌘P: mostrar/ocultar todos.
    func toggleAll() {
        allHidden.toggle()
        for p in pins { if allHidden { p.panel?.orderOut(nil); p.hud?.orderOut(nil) } else { p.panel?.orderFrontRegardless() } }
    }

    func setZoom(_ p: Pin, _ z: CGFloat) {
        guard let panel = p.panel else { return }
        let zoom = min(4, max(0.1, z))
        p.zoom = zoom
        let s = CGSize(width: p.naturalSize.width * zoom, height: p.naturalSize.height * zoom)
        let f = panel.frame
        panel.setFrame(CGRect(x: f.midX - s.width / 2, y: f.midY - s.height / 2, width: s.width, height: s.height), display: true)
        positionHUD(p)
    }

    // MARK: HUD no hover (aparece após 300 ms parado; some 600 ms após sair)

    func hoverChanged(_ p: Pin) {
        p.hoverTask?.cancel()
        let inside = p.hovering || p.overHUD
        p.hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(inside ? 300 : 600))
            guard !Task.isCancelled else { return }
            if inside { self?.showHUD(p) } else { p.hud?.orderOut(nil); p.hudVisible = false }
        }
        p.panel?.contentView?.needsDisplay = true
    }

    private func showHUD(_ p: Pin) {
        guard !p.locked, let panel = p.panel else { return }
        if p.hud == nil {
            let host = NSHostingView(rootView: PinHUD(pin: p, controller: self))
            let hp = HoverPanel(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            hp.level = .floating
            hp.isOpaque = false
            hp.backgroundColor = .clear
            hp.hidesOnDeactivate = false
            hp.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            hp.contentView = host
            hp.onHover = { [weak self] h in p.overHUD = h; self?.hoverChanged(p) }
            p.hud = hp
            panel.addChildWindow(hp, ordered: .above)
        }
        positionHUD(p)
        p.hud?.alphaValue = 0
        p.hud?.orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.12; p.hud?.animator().alphaValue = 1 }
        p.hudVisible = true
    }

    private func positionHUD(_ p: Pin) {
        guard let hud = p.hud, let f = p.panel?.frame else { return }
        let s = hud.frame.size
        hud.setFrameOrigin(CGPoint(x: f.maxX - s.width, y: f.maxY + 4))
    }

    // MARK: Desbloquear com ⌥ clique (o pin bloqueado não recebe eventos)

    private func installOptionMonitor() {
        guard optionMonitor == nil else { return }
        optionMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard e.modifierFlags.contains(.option) else { return }
            let loc = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self, let p = self.pins.last(where: { $0.locked && ($0.panel?.frame.contains(loc) ?? false) }) else { return }
                p.locked = false
                Toast.show("Pin desbloqueado", symbol: "lock.open.fill")
            }
        }
    }

    /// Itens do submenu "Pins" na barra de menu.
    func menuItems(target: AnyObject, toggle: Selector, lock: Selector, close: Selector) -> [NSMenuItem] {
        pins.enumerated().map { i, p in
            let item = NSMenuItem(title: "Pin \(i + 1) — \(p.title)\(p.locked ? " (bloqueado)" : "")", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let l = NSMenuItem(title: p.locked ? "Desbloquear" : "Bloquear (clique atravessa)", action: lock, keyEquivalent: "")
            let c = NSMenuItem(title: "Fechar", action: close, keyEquivalent: "")
            for m in [l, c] { m.target = target; m.representedObject = p.id; sub.addItem(m) }
            item.submenu = sub
            return item
        }
    }

    func pin(id: UUID) -> Pin? { pins.first { $0.id == id } }
}

final class HoverPanel: NSPanel {
    var onHover: (Bool) -> Void = { _ in }
    override func awakeFromNib() { super.awakeFromNib() }
    override var contentView: NSView? {
        didSet {
            guard let v = contentView else { return }
            v.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
    }
    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
}

/// Janela do pin: arrastar move; ⌘ rolagem ou pinça dão zoom; setas movem; Esc fecha; ⌘1…⌘9 opacidade.
final class PinPanel: NSPanel {
    unowned let controller: PinController
    let pin: PinController.Pin

    init(frame: CGRect, controller: PinController, pin: PinController.Pin) {
        self.controller = controller
        self.pin = pin
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = PinImageView(pin: pin, controller: controller)
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if e.keyCode == 53 { controller.close(pin); return }
        if flags == [.command], let n = Int(e.charactersIgnoringModifiers ?? ""), (1...9).contains(n) { pin.opacity = Double(n) / 10; return }
        if flags == [.command], e.charactersIgnoringModifiers == "0" { pin.opacity = 1; return }
        if flags == [.command], e.charactersIgnoringModifiers == "c" { controller.copy(pin); return }
        let k: CGFloat = flags.contains(.shift) ? 10 : 1
        switch e.keyCode {
        case 123: setFrameOrigin(CGPoint(x: frame.minX - k, y: frame.minY))
        case 124: setFrameOrigin(CGPoint(x: frame.minX + k, y: frame.minY))
        case 125: setFrameOrigin(CGPoint(x: frame.minX, y: frame.minY - k))
        case 126: setFrameOrigin(CGPoint(x: frame.minX, y: frame.minY + k))
        default: super.keyDown(with: e)
        }
    }
}

final class PinImageView: NSView {
    let pin: PinController.Pin
    unowned let controller: PinController

    init(pin: PinController.Pin, controller: PinController) {
        self.pin = pin
        self.controller = controller
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with e: NSEvent) { pin.hovering = true; controller.hoverChanged(pin) }
    override func mouseExited(with e: NSEvent) { pin.hovering = false; controller.hoverChanged(pin) }
    override func mouseDown(with e: NSEvent) {
        window?.makeKey()
        if e.clickCount == 2 { controller.onAnnotate(pin.image, pin.scale); return }
        super.mouseDown(with: e)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func scrollWheel(with e: NSEvent) {
        guard e.modifierFlags.contains(.command) else { return }
        controller.setZoom(pin, pin.zoom * (1 + e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.08)))
    }

    override func magnify(with e: NSEvent) { controller.setZoom(pin, pin.zoom * (1 + e.magnification)) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(pin.image, in: bounds)
        if pin.hovering && !pin.locked {
            DS.accent.nsColor.setStroke()
            let b = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.stroke()
        }
        if pin.locked {
            let s = NSAttributedString(string: "🔒 Click-through", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.white])
            let box = CGRect(x: 6, y: bounds.maxY - 24, width: s.size().width + 12, height: 18)
            NSColor.black.withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).fill()
            s.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 3))
        }
    }
}

/// HUD do pin: Fechar · Copiar · Anotar · Opacidade · Bloquear · zoom %.
struct PinHUD: View {
    @Bindable var pin: PinController.Pin
    let controller: PinController

    var body: some View {
        HStack(spacing: 4) {
            button("xmark", "Fechar (Esc)") { controller.close(pin) }
            button("doc.on.doc", "Copiar (⌘C)") { controller.copy(pin) }
            button("pencil", "Anotar") { controller.onAnnotate(pin.image, pin.scale) }
            Rectangle().fill(DS.separator).frame(width: 1, height: 16)
            Text("Opacidade").font(.system(size: 10)).foregroundStyle(DS.Label.secondary)
            Slider(value: $pin.opacity, in: 0.2...1).tint(DS.accent).controlSize(.mini).frame(width: 80)
            Text(verbatim: "\(Int(pin.opacity * 100))%").font(DS.Font.monoSmall).foregroundStyle(DS.Label.primary).frame(width: 32, alignment: .trailing)
            Rectangle().fill(DS.separator).frame(width: 1, height: 16)
            button("lock", "Bloquear: os cliques atravessam (⌥ clique desbloqueia)") { pin.locked = true; pin.hud?.orderOut(nil) }
            Text(verbatim: "\(Int((pin.zoom * 100).rounded()))%").font(DS.Font.monoSmall).foregroundStyle(DS.Label.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(DS.Background.elevated, in: RoundedRectangle(cornerRadius: DS.Radius.r8))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r8).strokeBorder(DS.separator))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        .padding(10)
    }

    private func button(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(DS.Label.primary).frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
}

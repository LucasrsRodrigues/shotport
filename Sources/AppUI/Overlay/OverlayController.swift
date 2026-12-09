import AppKit
import Capture
import DesignSystem
import SwiftUI

/// Modos do HUD All-in-One (tela 02 item 5, teclas 1–7).
public enum OverlayMode: Int, CaseIterable, Sendable {
    case area = 1, window, fullscreen, scrolling, timer, text, record, translate

    var title: String {
        switch self {
        case .area: "Área"
        case .window: "Janela"
        case .fullscreen: "Tela"
        case .scrolling: "Rolagem"
        case .timer: "Timer"
        case .text: "Texto"
        case .record: "Gravar"
        case .translate: "Traduzir"
        }
    }

    var symbol: String {
        switch self {
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .fullscreen: "display"
        case .scrolling: "arrow.down.to.line"
        case .timer: "timer"
        case .text: "text.viewfinder"
        case .record: "record.circle"
        case .translate: "translate"
        }
    }

    /// Onda em que o modo funciona (os outros aparecem apagados no HUD).
    var wave: Int {
        switch self {
        case .area, .window, .fullscreen, .timer: 2
        case .scrolling, .text: 4
        case .record: 5
        case .translate: 9
        }
    }

    var isAvailable: Bool { wave <= AppController.currentWave }
    var usesSelection: Bool { self == .area || self == .timer || self == .text || self == .scrolling || self == .record || self == .translate }
}

/// Overlay de seleção (tela 02): um painel por monitor, seleção de área com alças, modo Janela,
/// lupa, medidas e o HUD All-in-One. Coordenadas sempre globais do CoreGraphics (y para baixo).
@MainActor
@Observable
final class OverlayController {
    enum Drag { case none, creating(start: CGPoint), moving(start: CGPoint, rect: CGRect), resizing(Handle, CGRect) }

    // Estado que o HUD mostra.
    var mode: OverlayMode = .area
    var ratio: AspectRatio = .free
    var hud = false
    let prefs: Preferences

    @ObservationIgnored let capture: CaptureService
    @ObservationIgnored var onClose: () -> Void = {}
    @ObservationIgnored private(set) var isOpen = false
    @ObservationIgnored var selection: CGRect?
    @ObservationIgnored var cursor: CGPoint = .zero
    @ObservationIgnored var drag: Drag = .none
    @ObservationIgnored var hoveredWindow: WindowInfo?
    /// Modo Gravar: Espaço alterna entre área e janela; `recordGIF` vem do atalho ⌥⌘⇧2.
    @ObservationIgnored var recordWindow = false
    @ObservationIgnored var recordGIF = false
    var picksWindow: Bool { mode == .window || (mode == .record && recordWindow) }
    /// Destino escolhido no modo Gravar.
    @ObservationIgnored var onRecord: (RecordTarget, Bool, String?) -> Void = { _, _, _ in }
    @ObservationIgnored var shift = false
    @ObservationIgnored var option = false
    @ObservationIgnored var displays: [DisplayInfo] = []
    @ObservationIgnored var frozen: [CGDirectDisplayID: CGImage] = [:]
    @ObservationIgnored private var windows: [WindowInfo] = []
    @ObservationIgnored private var panels: [OverlayPanel] = []
    @ObservationIgnored private var hudHost: NSHostingView<AnyView>?
    @ObservationIgnored private var spaceHeld = false
    @ObservationIgnored private var lastDragPoint: CGPoint = .zero
    @ObservationIgnored private var previousApp: NSRunningApplication?
    @ObservationIgnored private var hudShownOnce = false

    /// "Lembra último modo e seleção" (tela 02).
    @ObservationIgnored private static var lastMode: OverlayMode = .area
    @ObservationIgnored private static var lastSelection: CGRect?

    init(capture: CaptureService, prefs: Preferences) {
        self.capture = capture
        self.prefs = prefs
    }

    var activeDisplay: DisplayInfo? { displays.first { $0.frame.contains(cursor) } ?? displays.first }

    // MARK: Abrir e fechar

    /// `hud` = All-in-One (⌘⇧5); sem HUD, a área captura ao soltar o mouse (⌘⇧4).
    func open(mode: OverlayMode?, hud: Bool) {
        guard !isOpen else { return }
        isOpen = true
        self.hud = hud
        self.mode = mode ?? Self.lastMode
        ratio = .free
        drag = .none
        hudShownOnce = false
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        displays = DisplayInfo.all()
        windows = WindowList.onScreen()
        cursor = Self.mouseCG()
        selection = hud ? Self.lastSelection.flatMap { s in displays.contains { $0.frame.contains(s) } ? s : nil } : nil
        recordWindow = false
        hoveredWindow = picksWindow ? WindowList.topmost(at: cursor, in: windows) : nil

        Task {
            // Congelar: a foto da tela vem antes do overlay e vira o fundo. Sem congelar, a foto
            // é tirada depois (o próprio app fica fora da captura) e só alimenta a lupa.
            if prefs.freezeScreen {
                frozen = await capture.snapshotDisplays(displays)
                if frozen.isEmpty { isOpen = false; capture.reportPermissionProblem(); onClose(); return }
            }
            showPanels()
            if !prefs.freezeScreen {
                frozen = await capture.snapshotDisplays(displays)
                redraw()
            }
        }
    }

    private func showPanels() {
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let display = displays.first(where: { $0.id == id }) else { continue }
            let panel = OverlayPanel(screen: screen)
            let root = OverlayRootView(frame: CGRect(origin: .zero, size: screen.frame.size))
            if prefs.freezeScreen, let img = frozen[id] {
                let iv = NSImageView(frame: root.bounds)
                iv.image = NSImage(cgImage: img, size: screen.frame.size)
                iv.imageScaling = .scaleAxesIndependently
                iv.autoresizingMask = [.width, .height]
                root.addSubview(iv)
            }
            let view = OverlayView(frame: root.bounds, controller: self, display: display)
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
            panel.contentView = root
            panel.overlayView = view
            panels.append(panel)
        }
        NSApp.activate()
        for p in panels { p.orderFrontRegardless() }
        if let key = panels.first(where: { $0.overlayView?.display.id == activeDisplay?.id }) ?? panels.first {
            key.makeKeyAndOrderFront(nil)
            key.makeFirstResponder(key.overlayView)
        }
        NSCursor.crosshair.set()
        layoutHUD()
        redraw()
    }

    /// Esc / Cancelar (não chamado quando a captura acontece).
    @ObservationIgnored var onCancel: () -> Void = {}
    func cancel() { guard isOpen else { return }; close(); onCancel() }

    private func close() {
        guard isOpen else { return }
        isOpen = false
        Self.lastMode = mode
        if hud, mode.usesSelection, let s = selection { Self.lastSelection = s }
        let closing = panels
        panels = []
        hudHost = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            for p in closing { p.animator().alphaValue = 0 }
        }, completionHandler: {
            Task { @MainActor in for p in closing { p.orderOut(nil) } }
        })
        previousApp?.activate()
        frozen = [:]
        NSCursor.arrow.set()
        onClose()
    }

    // MARK: Capturar

    func commit() {
        guard isOpen else { return }
        let app = previousApp?.localizedName
        switch mode {
        case .window:
            guard let w = hoveredWindow else { NSSound.beep(); return }
            let shadow = prefs.windowShadow
            closeForCapture()
            capture.captureWindow(w, shadow: shadow)
        case .fullscreen:
            guard let d = activeDisplay else { return }
            let image = frozenCrop(d.frame, d)
            closeForCapture()
            if let image { capture.deliver(image, app: app, mode: "Tela cheia", sourceRect: d.frame, scale: d.scale) }
            else { capture.captureRect(d.frame, on: d, app: app, mode: "Tela cheia", showsCursor: prefs.captureShowsCursor) }
        case .area, .timer:
            guard let d = activeDisplay else { return }
            let rect = (selection.flatMap { $0.width >= 2 && $0.height >= 2 ? $0 : nil }) ?? (hud ? d.frame : nil)
            guard let rect, let display = ScreenGeometry.display(for: rect, in: displays) else { return }
            let cursorOn = prefs.captureShowsCursor
            if mode == .timer {
                closeForCapture()
                Countdown.run(seconds: 5, around: rect) { [capture] in
                    capture.captureRect(rect, on: display, app: app, mode: "Timer", showsCursor: cursorOn)
                }
                return
            }
            let image = frozenCrop(rect, display)
            closeForCapture()
            if let image { capture.deliver(image, app: app, mode: "Área", sourceRect: rect, scale: display.scale) }
            else { capture.captureRect(rect, on: display, app: app, mode: "Área", showsCursor: cursorOn) }
        case .text:
            guard let rect = selection.flatMap({ $0.width >= 4 && $0.height >= 4 ? $0 : nil }),
                  let display = ScreenGeometry.display(for: rect, in: displays) else { NSSound.beep(); return }
            let image = frozenCrop(rect, display)
            closeForCapture()
            if let image { capture.recognize(image) } else { capture.recognizeRect(rect, on: display) }
        case .translate:
            guard let rect = selection.flatMap({ $0.width >= 8 && $0.height >= 8 ? $0 : nil }),
                  let display = ScreenGeometry.display(for: rect, in: displays) else { NSSound.beep(); return }
            let image = frozenCrop(rect, display)
            closeForCapture()
            onTranslate(image, rect, display, app)
        case .scrolling:
            guard let rect = selection.flatMap({ $0.width >= 40 && $0.height >= 40 ? $0 : nil }),
                  let display = ScreenGeometry.display(for: rect, in: displays) else { NSSound.beep(); return }
            closeForCapture()
            onScrolling(rect, display, app)
        case .record:
            let gif = recordGIF
            if recordWindow {
                guard let w = hoveredWindow else { NSSound.beep(); return }
                closeForCapture()
                onRecord(.window(w), gif, w.app)
                return
            }
            let rect = (selection.flatMap { $0.width >= 16 && $0.height >= 16 ? $0 : nil }) ?? (hud ? activeDisplay?.frame : nil)
            guard let rect, let display = ScreenGeometry.display(for: rect, in: displays) else { NSSound.beep(); return }
            closeForCapture()
            onRecord(.area(rect.integral, display), gif, app)
        }
    }

    /// A captura com rolagem tem seu próprio controlador (a pessoa precisa rolar o app de baixo).
    @ObservationIgnored var onScrolling: (CGRect, DisplayInfo, String?) -> Void = { _, _, _ in }
    /// Tradução de área (tela 14): a imagem congelada, se houver; senão o controlador captura.
    @ObservationIgnored var onTranslate: (CGImage?, CGRect, DisplayInfo, String?) -> Void = { _, _, _, _ in }

    /// Com "Congelar a tela" ligado a captura sai da foto congelada (o que a pessoa viu).
    private func frozenCrop(_ rect: CGRect, _ display: DisplayInfo) -> CGImage? {
        guard prefs.freezeScreen, let img = frozen[display.id] else { return nil }
        return CaptureService.crop(img, rect: rect, display: display)
    }

    private func closeForCapture() {
        // Some na hora (sem o fade) para a captura ao vivo não pegar o overlay saindo.
        for p in panels { p.orderOut(nil) }
        close()
    }

    // MARK: Modo, proporção, opções

    func setMode(_ m: OverlayMode) {
        guard m.isAvailable else { NSSound.beep(); return }
        mode = m
        hoveredWindow = picksWindow ? WindowList.topmost(at: cursor, in: windows) : nil
        layoutHUD()
        redraw()
    }

    func cycleRatio() { setRatio(ratio.next) }

    func setRatio(_ r: AspectRatio) {
        ratio = r
        if let s = selection, let d = ScreenGeometry.display(for: s, in: displays) {
            selection = SelectionGeometry.clampMove(SelectionGeometry.apply(r, to: s, scale: d.scale), into: d.frame)
        }
        layoutHUD()
        redraw()
    }

    // MARK: Eventos (pontos globais CG)

    func mouseMoved(_ p: CGPoint) {
        cursor = p
        if picksWindow {
            let w = WindowList.topmost(at: p, in: windows)
            if w != hoveredWindow { hoveredWindow = w }
        }
        updateCursor()
        if mode == .fullscreen { layoutHUD() }
        redraw()
    }

    func mouseDown(_ p: CGPoint, clicks: Int) {
        cursor = p
        lastDragPoint = p
        if mode == .record && recordWindow { commit(); return }
        switch mode {
        case .window, .fullscreen:
            commit()
        case .area, .timer, .text, .scrolling, .record:
            if clicks >= 2, let s = selection, s.contains(p) { commit(); return }
            if hud, let s = selection {
                if let h = SelectionGeometry.handle(at: p, in: s) { drag = .resizing(h, s); return }
                if s.contains(p) { drag = .moving(start: p, rect: s); NSCursor.closedHand.set(); return }
            }
            drag = .creating(start: p)
            selection = nil
            hudHost?.isHidden = true
            redraw()
        default: break
        }
    }

    func mouseDragged(_ p: CGPoint) {
        let bounds = (displays.first { $0.frame.contains(lastDragPoint) } ?? activeDisplay)?.frame ?? .infinite
        let q = CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
        cursor = q
        switch drag {
        case .none: break
        case .creating(var start):
            if spaceHeld {
                // Espaço segurado move a seleção que está sendo desenhada.
                start.x += q.x - lastDragPoint.x
                start.y += q.y - lastDragPoint.y
                drag = .creating(start: start)
            }
            let r = SelectionGeometry.drag(from: start, to: q, ratio: ratio.ratio, lockRatio: shift, fromCenter: option)
            selection = r.intersection(bounds)
        case .moving(let start, let rect):
            selection = SelectionGeometry.clampMove(rect.offsetBy(dx: q.x - start.x, dy: q.y - start.y), into: bounds)
        case .resizing(let h, let rect):
            let lock = shift && rect.height > 0 ? rect.width / rect.height : ratio.ratio
            selection = SelectionGeometry.resize(rect, handle: h, to: q, ratio: lock, fromCenter: option).intersection(bounds)
        }
        lastDragPoint = q
        if hud { layoutHUD() }
        redraw()
    }

    func mouseUp(_ p: CGPoint) {
        let wasCreating: Bool
        if case .creating = drag { wasCreating = true } else { wasCreating = false }
        drag = .none
        if let s = selection, s.width < 4 || s.height < 4 { selection = nil }
        // Gravar: um clique sem arrastar grava a tela inteira daquele monitor.
        if wasCreating, mode == .record, selection == nil, let d = displays.first(where: { $0.frame.contains(p) }) {
            selection = d.frame
            if !hud { commit(); return }
        }
        if wasCreating, !hud, selection != nil { commit(); return }
        hudHost?.isHidden = false
        layoutHUD()
        updateCursor()
        redraw()
    }

    func keyDown(_ e: NSEvent) {
        switch e.keyCode {
        case 53: cancel()                                  // Esc
        case 36, 76: commit()                              // Return / Enter
        case 49:                                           // Espaço
            if case .creating = drag { spaceHeld = true; return }
            guard !e.isARepeat else { return }
            if mode == .area { setMode(.window) } else if mode == .window { setMode(.area) }
            else if mode == .record {
                recordWindow.toggle()
                hoveredWindow = recordWindow ? WindowList.topmost(at: cursor, in: windows) : nil
                redraw()
            }
        case 123, 124, 125, 126:                           // setas movem 1 pt (⇧ = 10 pt)
            guard var s = selection, let d = ScreenGeometry.display(for: s, in: displays) else { return }
            let k: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            switch e.keyCode {
            case 123: s.origin.x -= k
            case 124: s.origin.x += k
            case 125: s.origin.y += k
            default: s.origin.y -= k
            }
            selection = SelectionGeometry.clampMove(s, into: d.frame)
            layoutHUD()
            redraw()
        default:
            let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
            if ch == "g", mode == .record { recordGIF.toggle(); redraw() }
            else if ch == "r", mode.usesSelection { cycleRatio() }
            else if ch == "c" { copyColor() }
            else if hud, let n = Int(ch), let m = OverlayMode(rawValue: n) { setMode(m) }
        }
    }

    func keyUp(_ e: NSEvent) { if e.keyCode == 49 { spaceHeld = false } }

    func flagsChanged(_ e: NSEvent) {
        shift = e.modifierFlags.contains(.shift)
        option = e.modifierFlags.contains(.option)
        redraw()
    }

    /// C copia o hex do pixel sob o cursor (lupa).
    private func copyColor() {
        guard let d = activeDisplay, let img = frozen[d.id], let hex = Magnifier.hex(in: img, at: cursor, display: d) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        Toast.show("Cor \(hex) copiada")
    }

    // MARK: Desenho e HUD

    func redraw() { for p in panels { p.overlayView?.needsDisplay = true } }

    private func updateCursor() {
        if hud, mode.usesSelection, case .none = drag, let s = selection {
            if let h = SelectionGeometry.handle(at: cursor, in: s) {
                NSCursor.frameResize(position: h.cursorPosition, directions: .all).set(); return
            }
            if s.contains(cursor) { NSCursor.openHand.set(); return }
        }
        NSCursor.crosshair.set()
    }

    private func layoutHUD() {
        guard hud, isOpen else { return }
        let anchor = (mode.usesSelection ? selection : nil).flatMap { ScreenGeometry.display(for: $0, in: displays) } ?? activeDisplay
        guard let display = anchor, let panel = panels.first(where: { $0.overlayView?.display.id == display.id }),
              let root = panel.contentView else { return }
        let host: NSHostingView<AnyView>
        if let h = hudHost { host = h } else {
            host = NSHostingView(rootView: AnyView(HUDBar(c: self)))
            hudHost = host
        }
        if host.superview !== root { host.removeFromSuperview(); root.addSubview(host) }
        // A vista tem uma margem para a sombra; o posicionamento usa só a barra visível.
        let pad = Self.hudShadowPad
        let size = host.fittingSize
        let visible = CGSize(width: size.width - pad * 2, height: size.height - pad * 2)
        let local = (mode.usesSelection ? selection : nil)?.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let origin = SelectionGeometry.hudOrigin(size: visible, selection: local, screen: root.bounds)
        let target = CGRect(origin: CGPoint(x: origin.x - pad, y: origin.y - pad), size: size)
        if !hudShownOnce {
            // Entra 200 ms ease-out, y +8 → 0, opacidade 0 → 1.
            hudShownOnce = true
            host.frame = target.offsetBy(dx: 0, dy: 8)
            host.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                host.animator().frame = target
                host.animator().alphaValue = 1
            }
        } else {
            host.frame = target
        }
    }

    static let hudShadowPad: CGFloat = 20

    static func mouseCG() -> CGPoint {
        let m = NSEvent.mouseLocation
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: m.x, y: mainH - m.y)
    }

    // MARK: Snapshots

    /// Monta o estado da tela 02 para `swift run Snapshots`, sem abrir painéis.
    func stageForSnapshot(display: DisplayInfo, background: CGImage) {
        displays = [display]
        frozen = [display.id: background]
        isOpen = true
        hud = true
        mode = .area
        ratio = .sixteenNine
        selection = CGRect(x: 420, y: 230, width: 640, height: 380)
        cursor = CGPoint(x: 1060, y: 610)
        drag = .resizing(.bottomRight, selection!)
    }
}

extension Handle {
    var cursorPosition: NSCursor.FrameResizePosition {
        switch self {
        case .topLeft: .topLeft
        case .top: .top
        case .topRight: .topRight
        case .right: .right
        case .bottomRight: .bottomRight
        case .bottom: .bottom
        case .bottomLeft: .bottomLeft
        case .left: .left
        }
    }
}

// MARK: - Painel e vistas

final class OverlayPanel: NSPanel {
    var overlayView: OverlayView?

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class OverlayRootView: NSView {
    override var isFlipped: Bool { true }
}

final class OverlayView: NSView {
    weak var controller: OverlayController?
    let display: DisplayInfo

    init(frame: CGRect, controller: OverlayController, display: DisplayInfo) {
        self.controller = controller
        self.display = display
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }

    private func global(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x + display.frame.minX, y: p.y + display.frame.minY)
    }

    override func mouseMoved(with e: NSEvent) { controller?.mouseMoved(global(e)) }
    override func mouseEntered(with e: NSEvent) { window?.makeKey(); window?.makeFirstResponder(self); controller?.mouseMoved(global(e)) }
    override func mouseDown(with e: NSEvent) { controller?.mouseDown(global(e), clicks: e.clickCount) }
    override func mouseDragged(with e: NSEvent) { controller?.mouseDragged(global(e)) }
    override func mouseUp(with e: NSEvent) { controller?.mouseUp(global(e)) }
    override func rightMouseDown(with e: NSEvent) { controller?.cancel() }
    override func keyDown(with e: NSEvent) { controller?.keyDown(e) }
    override func keyUp(with e: NSEvent) { controller?.keyUp(e) }
    override func flagsChanged(with e: NSEvent) { controller?.flagsChanged(e) }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = controller, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let o = display.frame.origin
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -o.x, dy: -o.y) }
        let cursorHere = display.frame.contains(c.cursor)
        let cur = CGPoint(x: c.cursor.x - o.x, y: c.cursor.y - o.y)

        var hole: CGRect?
        let drawMode: OverlayMode = c.picksWindow ? .window : c.mode
        switch drawMode {
        case .window: hole = c.hoveredWindow.map { local($0.frame).intersection(bounds) }
        case .fullscreen: hole = c.activeDisplay?.id == display.id ? bounds : nil
        default: hole = c.selection.map { local($0).intersection(bounds) }
        }
        if let h = hole, h.isNull || h.isEmpty { hole = nil }

        // Escurece fora, tela limpa dentro.
        let path = CGMutablePath()
        path.addRect(bounds)
        if let h = hole { path.addRect(h) }
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.fillPath(using: .evenOdd)

        if c.mode == .record, cursorHere, c.selection == nil, case .none = c.drag {
            let kind = c.recordGIF ? "Gravando GIF · G volta para vídeo" : "Gravando vídeo · G = GIF"
            Pill.draw(c.recordWindow ? "Clique na janela para gravar · Espaço volta para área · \(kind)"
                                     : "Arraste uma área · clique = tela inteira · Espaço = janela · \(kind)",
                      centeredAt: CGPoint(x: bounds.midX, y: 60), in: bounds)
        }
        switch drawMode {
        case .window:
            if let h = hole, let w = c.hoveredWindow {
                ctx.setFillColor(DS.accent.nsColor.withAlphaComponent(0.12).cgColor)
                ctx.fill(h)
                ctx.setStrokeColor(DS.accent.nsColor.cgColor)
                ctx.setLineWidth(2)
                ctx.stroke(h.insetBy(dx: 1, dy: 1))
                let label = w.title.isEmpty ? w.app : "\(w.app) — \(w.title)"
                Pill.draw(String(label.prefix(60)), centeredAt: CGPoint(x: h.midX, y: h.minY + 22), in: bounds)
            }
        case .fullscreen:
            if let h = hole {
                ctx.setStrokeColor(DS.accent.nsColor.cgColor)
                ctx.setLineWidth(3)
                ctx.stroke(h.insetBy(dx: 1.5, dy: 1.5))
                Pill.draw("Clique ou ↩ para capturar esta tela", centeredAt: CGPoint(x: h.midX, y: h.midY), in: bounds)
            }
        default:
            if let h = hole { drawSelection(h, c: c, ctx: ctx) }
            var dragging = false
            if case .none = c.drag {} else { dragging = true }
            if cursorHere && !dragging && (c.selection == nil || !c.hud) {
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.55).cgColor)
                ctx.setLineWidth(1)
                ctx.strokeLineSegments(between: [CGPoint(x: 0, y: cur.y.rounded() + 0.5), CGPoint(x: bounds.maxX, y: cur.y.rounded() + 0.5),
                                                 CGPoint(x: cur.x.rounded() + 0.5, y: 0), CGPoint(x: cur.x.rounded() + 0.5, y: bounds.maxY)])
            }
            let showLoupe: Bool
            switch c.drag {
            case .creating, .resizing: showLoupe = true
            case .moving: showLoupe = false
            case .none: showLoupe = c.selection == nil
            }
            if cursorHere, showLoupe, let img = c.frozen[display.id] {
                Magnifier.draw(image: img, cursorLocal: cur, display: display, in: bounds)
            }
        }
    }

    private func drawSelection(_ r: CGRect, c: OverlayController, ctx: CGContext) {
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(r.insetBy(dx: -0.5, dy: -0.5))
        if c.hud {
            for h in Handle.allCases {
                let p = h.point(in: r)
                let box = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(box)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35).cgColor)
                ctx.setLineWidth(0.5)
                ctx.stroke(box)
            }
        }
        // Medida (pt; ⌥ = px) e proporção, acima da seleção; dentro se não couber.
        let scale = c.option ? display.scale : 1
        let size = "\(Int((r.width * scale).rounded())) × \(Int((r.height * scale).rounded()))\(c.option ? " px" : "")"
        let y = r.minY - 22 >= 4 ? r.minY - 13 : r.minY + 15
        let w1 = Pill.draw(size, leftAt: CGPoint(x: r.minX, y: y), in: bounds, bold: true)
        if c.mode.usesSelection {
            Pill.draw("R  \(c.ratio.label)", leftAt: CGPoint(x: r.minX + w1 + 6, y: y), in: bounds)
        }
    }
}

// MARK: - Pílulas e lupa

enum Pill {
    /// Pílula escura com texto SF Mono. Retorna a largura.
    @discardableResult
    static func draw(_ text: String, leftAt p: CGPoint, in bounds: CGRect, bold: Bool = false) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: bold ? .semibold : .regular),
            .foregroundColor: NSColor.white,
        ]
        let s = NSAttributedString(string: text, attributes: attrs)
        let ts = s.size()
        var box = CGRect(x: p.x, y: p.y - 11, width: ts.width + 14, height: 22)
        box.origin.x = min(max(box.minX, bounds.minX + 4), bounds.maxX - box.width - 4)
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        s.draw(at: CGPoint(x: box.minX + 7, y: box.midY - ts.height / 2))
        return box.width
    }

    static func draw(_ text: String, centeredAt p: CGPoint, in bounds: CGRect) {
        let w = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)]).size().width + 14
        draw(text, leftAt: CGPoint(x: p.x - w / 2, y: p.y), in: bounds)
    }
}

enum Magnifier {
    static let size: CGFloat = 132, pixels = 11

    /// Lupa 132 pt com 11 × 11 px a 12×, mira no pixel central, coordenadas e hex (tela 02 item 4).
    static func draw(image: CGImage, cursorLocal p: CGPoint, display: DisplayInfo, in bounds: CGRect) {
        let px = Int((p.x * display.scale).rounded(.down)), py = Int((p.y * display.scale).rounded(.down))
        let crop = CGRect(x: px - pixels / 2, y: py - pixels / 2, width: pixels, height: pixels)
        guard CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(crop), let cut = image.cropping(to: crop) else { return }
        var origin = CGPoint(x: p.x + 24, y: p.y + 24)
        if origin.x + size > bounds.maxX - 4 { origin.x = p.x - 24 - size }
        if origin.y + size + 30 > bounds.maxY - 4 { origin.y = p.y - 24 - size - 30 }
        let rect = CGRect(origin: origin, size: CGSize(width: size, height: size))
        let circle = NSBezierPath(ovalIn: rect)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        NSColor.white.setFill()
        circle.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: cut, size: NSSize(width: pixels, height: pixels))
            .draw(in: rect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        let cell = size / CGFloat(pixels)
        NSColor.black.withAlphaComponent(0.08).setStroke()
        let grid = NSBezierPath()
        for i in 1..<pixels {
            let d = CGFloat(i) * cell
            grid.move(to: CGPoint(x: rect.minX + d, y: rect.minY)); grid.line(to: CGPoint(x: rect.minX + d, y: rect.maxY))
            grid.move(to: CGPoint(x: rect.minX, y: rect.minY + d)); grid.line(to: CGPoint(x: rect.maxX, y: rect.minY + d))
        }
        grid.lineWidth = 0.5
        grid.stroke()
        let center = CGRect(x: rect.minX + cell * 5, y: rect.minY + cell * 5, width: cell, height: cell)
        DS.accent.nsColor.setStroke()
        let mark = NSBezierPath(rect: center)
        mark.lineWidth = 1.5
        mark.stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.setStroke()
        circle.lineWidth = 3
        circle.stroke()

        let hex = hex(of: cut) ?? "—"
        Pill.draw("\(Int(p.x)), \(Int(p.y))  ·  \(hex)", centeredAt: CGPoint(x: rect.midX, y: rect.maxY + 18), in: bounds)
    }

    static func hex(in image: CGImage, at global: CGPoint, display: DisplayInfo) -> String? {
        let x = Int(((global.x - display.frame.minX) * display.scale).rounded(.down))
        let y = Int(((global.y - display.frame.minY) * display.scale).rounded(.down))
        guard let one = image.cropping(to: CGRect(x: x - 5, y: y - 5, width: 11, height: 11)) else { return nil }
        return hex(of: one)
    }

    /// Cor do pixel central em sRGB.
    static func hex(of cut: CGImage) -> String? {
        guard let px = cut.cropping(to: CGRect(x: cut.width / 2, y: cut.height / 2, width: 1, height: 1)) else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(px, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", data[0], data[1], data[2])
    }
}

extension OverlayController {
    /// Vista da tela 02 montada sem painel, para `swift run Snapshots`.
    func snapshotView(display: DisplayInfo, background: CGImage) -> NSView {
        stageForSnapshot(display: display, background: background)
        let root = OverlayRootView(frame: CGRect(origin: .zero, size: display.frame.size))
        let iv = NSImageView(frame: root.bounds)
        iv.image = NSImage(cgImage: background, size: display.frame.size)
        iv.imageScaling = .scaleAxesIndependently
        root.addSubview(iv)
        root.addSubview(OverlayView(frame: root.bounds, controller: self, display: display))
        let host = NSHostingView(rootView: HUDBar(c: self))
        let pad = Self.hudShadowPad
        let size = host.fittingSize
        let o = SelectionGeometry.hudOrigin(size: CGSize(width: size.width - pad * 2, height: size.height - pad * 2), selection: selection, screen: root.bounds)
        host.frame = CGRect(origin: CGPoint(x: o.x - pad, y: o.y - pad), size: size)
        root.addSubview(host)
        return root
    }
}

/// O que gravar (escolhido no overlay).
enum RecordTarget {
    case area(CGRect, DisplayInfo)   // pontos, espaço CG global
    case window(WindowInfo)
}

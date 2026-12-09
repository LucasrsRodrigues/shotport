import AppKit
import ApplicationServices
import Capture
import DesignSystem
import SwiftUI

/// Estado da captura com rolagem que as peças da tela 03 mostram.
@MainActor
@Observable
final class ScrollState {
    enum Hint: Equatable { case start, reversed, tooFast, none }
    var preview: CGImage?
    var pixelWidth = 0
    var pixelHeight = 0
    var screens: Double = 1
    var hint: Hint = .start
    var auto = false
    /// Escolhido antes de rolar; trocar recomeça a junção.
    var axis: ScrollAxis = .vertical
    /// Altura da janela visível em relação à imagem unida (para o viewport da prévia).
    var viewportFraction: Double = 1
    var hintText: String? {
        switch hint {
        case .start: axis == .vertical ? "Role devagar — ou ative Auto" : "Role para a direita — ou ative Auto"
        case .reversed: axis == .vertical ? "Volte para baixo" : "Volte para a direita"
        case .tooFast: "Role mais devagar"
        case .none: nil
        }
    }
}

/// Junta os quadros fora da main thread (≈5 ms por quadro com a busca por linhas).
actor ScrollWorker {
    private let session: ScrollSession
    init(axis: ScrollAxis = .vertical) { session = ScrollSession(maxHeight: 30_000, axis: axis) }

    struct Update: Sendable {
        var result: StitchResult
        var width: Int
        var height: Int
        var failed: Int
        var isFull: Bool
    }

    func add(_ frame: CGImage) -> Update {
        let r = session.add(frame)
        // `session.height` é o comprimento ao longo da rolagem (largura, no horizontal).
        return Update(result: r, width: frame.width, height: session.height, failed: session.stats.failed, isFull: session.isFull)
    }

    func image() -> CGImage? { session.image }
    func failures() -> Int { session.stats.failed }

    /// Prévia reduzida (largura fixa no vertical, altura fixa no horizontal) — a imagem pode passar de 30 mil linhas.
    func preview(width: Int) -> CGImage? {
        guard let img = session.image else { return nil }
        let k = session.axis == .vertical ? Double(width) / Double(img.width) : Double(width) / Double(img.height)
        let h = max(1, Int(Double(img.height) * k))
        let width = max(1, Int(Double(img.width) * k))
        guard let ctx = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: h))
        return ctx.makeImage()
    }
}

/// Captura com rolagem (tela 03): a pessoa rola o app de baixo (ou liga Auto) e a imagem cresce ao vivo.
@MainActor
final class ScrollCaptureController {
    private let capture: CaptureService
    private let prefs: Preferences
    private let state = ScrollState()
    private var worker = ScrollWorker()
    private var panels: [NSPanel] = []
    private var loop: Task<Void, Never>?
    private var autoTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var rect: CGRect = .zero
    private var display: DisplayInfo?
    private var app: String?
    private var lastPreview = Date.distantPast
    private var stillFrames = 0
    private(set) var isRunning = false
    var onFinish: () -> Void = {}

    init(capture: CaptureService, prefs: Preferences) {
        self.capture = capture
        self.prefs = prefs
    }

    /// `rect` em pontos, espaço CoreGraphics global (y para baixo).
    func start(rect: CGRect, display: DisplayInfo, app: String?) {
        guard !isRunning else { return }
        self.rect = rect.integral
        self.display = display
        self.app = app
        worker = ScrollWorker(axis: state.axis)
        state.preview = nil; state.hint = .start; state.auto = false; state.screens = 1
        state.pixelWidth = Int(rect.width * display.scale); state.pixelHeight = Int(rect.height * display.scale)
        isRunning = true
        stillFrames = 0
        buildPanels()
        NSApp.activate()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            switch e.keyCode {
            case 36, 76: self.finish(); return nil
            case 53: self.cancel(); return nil
            default: return e
            }
        }
        loop = Task { @MainActor [weak self] in await self?.run() }
    }

    // MARK: Laço de captura (~8 quadros/s; prévia no máximo a 10 Hz)

    private func run() async {
        guard let display else { return }
        while isRunning && !Task.isCancelled {
            let started = Date()
            guard let frame = try? await capture.capturer.capture(rect: rect, on: display, showsCursor: false) else {
                try? await Task.sleep(for: .milliseconds(200)); continue
            }
            guard isRunning else { break }
            let u = await worker.add(frame)
            switch u.result {
            case .stitched(let dy):
                if dy > 0 { state.hint = .none }
                stillFrames = 0
            case .noChange: stillFrames += 1
            case .reversedScroll: state.hint = .reversed
            case .alignmentFailed: state.hint = .tooFast
            }
            let along = state.axis == .vertical ? frame.height : frame.width
            if state.axis == .vertical { state.pixelHeight = u.height } else { state.pixelWidth = u.height; state.pixelHeight = frame.height }
            state.screens = Double(u.height) / Double(max(1, along))
            state.viewportFraction = Double(along) / Double(max(1, u.height))
            if Date().timeIntervalSince(lastPreview) > 0.1 {
                lastPreview = Date()
                state.preview = await worker.preview(width: 320)
            }
            if u.isFull { finish(); return }
            let elapsed = Date().timeIntervalSince(started)
            try? await Task.sleep(for: .milliseconds(max(30, Int((0.12 - elapsed) * 1000))))
        }
    }

    // MARK: Auto-rolagem (½ tela a cada 250 ms; para com 2 quadros parados ou 20 telas)

    func setAuto(_ on: Bool) {
        if on, !AXIsProcessTrusted() {
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            Toast.show("Permita Acessibilidade para rolar sozinho", symbol: "hand.raised.fill", style: .info)
            state.auto = false
            return
        }
        state.auto = on
        autoTask?.cancel()
        guard on else { return }
        stillFrames = 0
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let horizontal = state.axis == .horizontal
        let step = Int32(max(40, (horizontal ? rect.width : rect.height) / 2))
        autoTask = Task { @MainActor [weak self] in
            CGWarpMouseCursorPosition(center)
            try? await Task.sleep(for: .milliseconds(150))
            while let self, self.state.auto, self.isRunning, !Task.isCancelled {
                if let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                     wheel1: horizontal ? 0 : -step, wheel2: horizontal ? -step : 0, wheel3: 0) {
                    ev.location = center
                    ev.post(tap: .cghidEventTap)
                }
                try? await Task.sleep(for: .milliseconds(250))
                if self.stillFrames >= 2 || self.state.screens >= 20 { self.state.auto = false; self.finish(); return }
            }
        }
    }

    // MARK: Concluir / Cancelar

    func finish() {
        guard isRunning, let display else { return }
        stop()
        let worker = self.worker
        let app = self.app, rect = self.rect
        Task { @MainActor in
            // Um último quadro, caso a pessoa tenha rolado e concluído em seguida.
            if let f = try? await capture.capturer.capture(rect: rect, on: display, showsCursor: false) { _ = await worker.add(f) }
            let failed = await worker.failures()
            guard let img = await worker.image() else { return }
            capture.deliver(img, app: app, mode: "Rolagem", sourceRect: nil, scale: display.scale)
            if failed > 0 {
                Toast.show("Algumas partes não alinharam", symbol: "exclamationmark.triangle.fill", style: .warning,
                           action: ("Tentar de novo", { [weak self] in self?.start(rect: rect, display: display, app: app) }))
            }
        }
    }

    func cancel() {
        guard isRunning else { return }
        stop()
    }

    /// Trocar o eixo descarta o que já foi juntado (a pessoa escolhe antes de rolar).
    func setAxis(_ axis: ScrollAxis) {
        guard axis != state.axis else { return }
        setAuto(false)
        state.axis = axis
        worker = ScrollWorker(axis: axis)
        stillFrames = 0
        state.preview = nil; state.hint = .start; state.screens = 1
        if let display { state.pixelWidth = Int(rect.width * display.scale); state.pixelHeight = Int(rect.height * display.scale) }
    }

    private func stop() {
        isRunning = false
        state.auto = false
        autoTask?.cancel()
        loop?.cancel()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for p in panels { p.orderOut(nil) }
        panels = []
        onFinish()
    }

    // MARK: Painéis (escurecido com a região, prévia, dica, barra)

    private func buildPanels() {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let region = CGRect(x: rect.minX, y: mainH - rect.maxY, width: rect.width, height: rect.height)   // Cocoa
        for screen in NSScreen.screens {
            let p = makePanel(screen.frame, mouse: false)
            p.contentView = DimView(hole: region.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
            panels.append(p)
        }
        let screen = NSScreen.screens.first { $0.frame.intersects(region) } ?? NSScreen.screens[0]
        let vis = screen.visibleFrame
        // Prévia à direita (ou à esquerda se não couber), mesma altura da região.
        let pw: CGFloat = 170
        let px = region.maxX + 12 + pw <= vis.maxX ? region.maxX + 12 : max(vis.minX, region.minX - 12 - pw)
        let preview = makePanel(CGRect(x: px, y: region.minY, width: pw, height: region.height), mouse: false)
        preview.contentView = NSHostingView(rootView: ScrollPreview(state: state))
        panels.append(preview)

        let hint = NSHostingView(rootView: ScrollHint(state: state))
        let hs = CGSize(width: 320, height: 44)
        let hintPanel = makePanel(CGRect(x: region.midX - hs.width / 2, y: region.minY + 16, width: hs.width, height: hs.height), mouse: false)
        hintPanel.contentView = hint
        panels.append(hintPanel)

        let bar = NSHostingView(rootView: ScrollBar(state: state, onAuto: { [weak self] in self?.setAuto($0) },
                                                    onAxis: { [weak self] in self?.setAxis($0) },
                                                    onCancel: { [weak self] in self?.cancel() }, onDone: { [weak self] in self?.finish() }))
        let bs = bar.fittingSize
        var by = region.minY - bs.height - 6
        if by < vis.minY { by = region.minY + 6 }
        let barPanel = makePanel(CGRect(x: region.midX - bs.width / 2, y: by, width: bs.width, height: bs.height), mouse: true)
        barPanel.contentView = bar
        panels.append(barPanel)
        for p in panels { p.orderFrontRegardless() }
        barPanel.makeKey()
    }

    private func makePanel(_ frame: CGRect, mouse: Bool) -> NSPanel {
        let p = KeyablePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// O resto da tela escurecido; a região com borda accent tracejada de 2 pt.
final class DimView: NSView {
    let hole: CGRect
    init(hole: CGRect) { self.hole = hole; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(rect: bounds)
        p.append(NSBezierPath(rect: hole))
        p.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.35).setFill()
        p.fill()
        let b = NSBezierPath(rect: hole.insetBy(dx: -1, dy: -1))
        b.lineWidth = 2
        b.setLineDash([6, 4], count: 2, phase: 0)
        DS.accent.nsColor.setStroke()
        b.stroke()
    }
}

struct ScrollPreview: View {
    let state: ScrollState
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Prévia").font(DS.Font.footnote).foregroundStyle(DS.Label.secondary)
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    if let img = state.preview, state.axis == .horizontal {
                        // Faixa larga: mostra o fim (à direita), centralizada na altura.
                        let w = geo.size.width
                        let h = min(geo.size.height, w * CGFloat(img.height) / CGFloat(img.width))
                        Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit)
                            .frame(width: w, height: h)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                    } else if let img = state.preview {
                        let ratio = CGFloat(img.height) / CGFloat(img.width)
                        let h = geo.size.width * ratio
                        // Mostra o fim (o que acabou de entrar); o viewport accent marca a tela atual.
                        Image(decorative: img, scale: 1).resizable().frame(width: geo.size.width, height: h)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom).clipped()
                        Rectangle().fill(DS.accent.opacity(0.12))
                            .overlay(Rectangle().strokeBorder(DS.accent, lineWidth: 1.5))
                            .frame(height: min(geo.size.height, h * state.viewportFraction))
                    } else {
                        RoundedRectangle(cornerRadius: 4).fill(DS.Fill.control)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(verbatim: "\(state.screens < 1.05 ? 1 : Int(state.screens.rounded(.up))) telas · \(state.pixelWidth) × \(state.pixelHeight)")
                .font(DS.Font.monoSmall).foregroundStyle(DS.Label.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(10)
        .background(DS.Background.elevated, in: RoundedRectangle(cornerRadius: DS.Radius.r8))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r8).strokeBorder(DS.separator))
    }
}

struct ScrollHint: View {
    let state: ScrollState
    var body: some View {
        ZStack {
            if let t = state.hintText {
                HStack(spacing: 6) {
                    Image(systemName: state.hint == .tooFast ? "tortoise.fill"
                          : state.axis == .vertical ? (state.hint == .reversed ? "arrow.down" : "chevron.down")
                          : (state.hint == .reversed ? "arrow.right" : "chevron.right"))
                        .font(.system(size: 10, weight: .bold))
                    Text(t).font(DS.Font.callout)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.black.opacity(0.75), in: Capsule())
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: state.hint)
    }
}

struct ScrollBar: View {
    @Bindable var state: ScrollState
    var onAuto: (Bool) -> Void
    var onAxis: (ScrollAxis) -> Void
    var onCancel: () -> Void
    var onDone: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            SegPicker(options: [(ScrollAxis.vertical, "↕"), (.horizontal, "↔")],
                      selection: Binding(get: { state.axis }, set: onAxis))
                .help("Direção da rolagem: para baixo ou para a direita")
            HStack(spacing: 6) {
                Text("Auto").font(DS.Font.callout).foregroundStyle(DS.Label.primary)
                DSToggle("Auto", isOn: Binding(get: { state.auto }, set: { onAuto($0) }))
            }
            .help("Rola sozinho ½ tela a cada 250 ms (precisa de Acessibilidade)")
            Button(action: onCancel) { HStack(spacing: 4) { Text("Cancelar"); Text("esc").foregroundStyle(DS.Label.tertiary) } }
                .buttonStyle(DSButtonStyle(.secondary))
            Button(action: onDone) { HStack(spacing: 4) { Text("Concluir"); Text("↩") } }
                .buttonStyle(DSButtonStyle(.primary))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(DS.Background.elevated, in: RoundedRectangle(cornerRadius: DS.Radius.r10))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r10).strokeBorder(DS.separator))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
        .padding(12)
    }
}

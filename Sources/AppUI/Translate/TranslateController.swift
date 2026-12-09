import AppKit
import Capture
import DesignSystem
import NaturalLanguage
import SwiftUI
@preconcurrency import Translation

/// Estado da tradução de área (tela 14).
@MainActor
@Observable
final class TranslateState {
    enum Phase: Equatable { case reading, translating, done, failed }
    var original: CGImage?
    var translated: CGImage?
    var scale: CGFloat = 2
    var showOriginal = false
    var phase: Phase = .reading
    var blocks: [TextBlock] = []
    var texts: [String] = []
    var source: Locale.Language?
    var target = Locale.Language(identifier: "pt")
    var targets: [Locale.Language] = []
    /// Trocar a configuração faz o `.translationTask` rodar de novo (e o macOS pedir o download, se faltar).
    var config: TranslationSession.Configuration?

    var shown: CGImage? { showOriginal ? original : (translated ?? original) }
}

/// Tradução de área: Vision lê os blocos, a Translation da Apple traduz no Mac e o resultado
/// aparece por cima da área, com barra para trocar o idioma, ver o original, fixar e copiar.
@MainActor
final class TranslateController {
    private let capture: CaptureService
    private let prefs: Preferences
    private let state = TranslateState()
    private var panels: [NSPanel] = []
    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    private var rect: CGRect = .zero
    private(set) var isOpen = false
    var onPin: (CGImage, CGFloat, CGRect) -> Void = { _, _, _ in }
    var onFinish: () -> Void = {}

    init(capture: CaptureService, prefs: Preferences) {
        self.capture = capture
        self.prefs = prefs
    }

    /// `rect` em pontos, espaço CoreGraphics global (y para baixo).
    func start(image: CGImage?, rect: CGRect, display: DisplayInfo) {
        close()
        Task { @MainActor in
            var img = image
            if img == nil { img = try? await capture.capturer.capture(rect: rect, on: display, showsCursor: false) }
            guard let img else { Toast.show("Não foi possível capturar a área", symbol: "exclamationmark.triangle.fill", style: .warning); onFinish(); return }
            await run(img, rect: rect.integral, scale: display.scale)
        }
    }

    private func run(_ img: CGImage, rect: CGRect, scale: CGFloat) async {
        let blocks = await TranslationLayout.blocks(in: img)
        guard !blocks.isEmpty else {
            Toast.show("Nenhum texto encontrado nesta área", symbol: "info.circle.fill", style: .info)
            onFinish(); return
        }
        let joined = blocks.map(\.text).joined(separator: "\n")
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(joined)
        let source = recognizer.dominantLanguage.map { Locale.Language(identifier: $0.rawValue) }
        let target = prefs.translateTarget.isEmpty ? Self.systemLanguage : Locale.Language(identifier: prefs.translateTarget)
        if let source, source.languageCode == target.languageCode {
            Toast.show("O texto já está em \(Self.name(target))", symbol: "translate", style: .info)
            onFinish(); return
        }
        self.rect = rect
        state.original = img; state.translated = nil; state.scale = scale; state.showOriginal = false
        state.blocks = blocks; state.texts = []; state.source = source; state.target = target
        state.phase = .translating
        isOpen = true
        buildPanels()
        state.config = TranslationSession.Configuration(source: source, target: target)
        state.targets = await Self.supportedTargets()
    }

    static var systemLanguage: Locale.Language {
        Locale.Language(identifier: Locale.preferredLanguages.first ?? "pt-BR")
    }

    nonisolated static func name(_ l: Locale.Language) -> String {
        let id = l.languageCode?.identifier ?? l.minimalIdentifier
        let s = Locale.current.localizedString(forLanguageCode: id) ?? id
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    nonisolated static func supportedTargets() async -> [Locale.Language] {
        var seen = Set<String>()
        return await LanguageAvailability().supportedLanguages
            .filter { seen.insert($0.languageCode?.identifier ?? $0.minimalIdentifier).inserted }
            .sorted { name($0).localizedCompare(name($1)) == .orderedAscending }
    }

    /// Roda dentro do `.translationTask` (a sessão não sai dele); devolve um texto por bloco.
    nonisolated static func translations(_ texts: [String], session: TranslationSession) async -> [String]? {
        let requests = texts.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: String($0)) }
        guard let responses = try? await session.translations(from: requests) else { return nil }
        var out = texts
        for r in responses { if let i = r.clientIdentifier.flatMap(Int.init), i < out.count { out[i] = r.targetText } }
        return out
    }

    @concurrent nonisolated static func render(_ img: CGImage, _ blocks: [TextBlock], _ texts: [String]) async -> CGImage? {
        TranslationLayout.render(img, blocks: blocks, translations: texts)
    }

    func apply(_ out: [String]?) async {
        guard let out, let original = state.original else {
            state.phase = .failed
            Toast.show("Não deu para traduzir para \(Self.name(state.target))", symbol: "exclamationmark.triangle.fill", style: .warning)
            return
        }
        let rendered = await Self.render(original, state.blocks, out)
        state.texts = out
        withAnimation(.easeOut(duration: 0.2)) { state.translated = rendered; state.phase = .done }
    }

    func setTarget(_ l: Locale.Language) {
        prefs.translateTarget = l.minimalIdentifier
        state.target = l
        state.translated = nil
        state.phase = .translating
        state.config = TranslationSession.Configuration(source: state.source, target: l)
    }

    func copy() {
        guard !state.texts.isEmpty else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(state.texts.joined(separator: "\n\n"), forType: .string)
        Toast.show("Tradução copiada", symbol: "doc.on.doc")
    }

    func pin() {
        guard let img = state.translated ?? state.original else { return }
        let scale = state.scale, rect = self.rect
        close()
        onPin(img, scale, rect)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        keyMonitor = nil; flagsMonitor = nil
        for p in panels { p.orderOut(nil) }
        panels = []
        state.config = nil
        onFinish()
    }

    // MARK: Painéis: escurecido (clique fecha), a área traduzida e a barra embaixo

    private func buildPanels() {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let region = CGRect(x: rect.minX, y: mainH - rect.maxY, width: rect.width, height: rect.height)   // Cocoa
        for screen in NSScreen.screens {
            let p = makePanel(screen.frame, mouse: true)
            let dim = ClickDimView(hole: region.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
            dim.onClick = { [weak self] in self?.close() }
            p.contentView = dim
            panels.append(p)
        }
        let area = makePanel(region, mouse: true)
        area.contentView = NSHostingView(rootView: TranslateArea(state: state, onResult: { [weak self] out in await self?.apply(out) }))
        panels.append(area)

        let bar = NSHostingView(rootView: TranslateBar(state: state, onTarget: { [weak self] in self?.setTarget($0) },
                                                       onPin: { [weak self] in self?.pin() }, onCopy: { [weak self] in self?.copy() }))
        let bs = bar.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(region) } ?? NSScreen.screens[0]
        var by = region.minY - bs.height - 2
        if by < screen.visibleFrame.minY { by = min(region.maxY + 2, screen.visibleFrame.maxY - bs.height) }
        let bx = min(max(screen.visibleFrame.minX, region.midX - bs.width / 2), screen.visibleFrame.maxX - bs.width)
        let barPanel = makePanel(CGRect(x: bx, y: by, width: bs.width, height: bs.height), mouse: true)
        barPanel.contentView = bar
        panels.append(barPanel)
        for p in panels { p.orderFrontRegardless() }
        NSApp.activate()
        barPanel.makeKey()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.isOpen else { return e }
            if e.keyCode == 53 { self.close(); return nil }
            if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "c" { self.copy(); return nil }
            return e
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            self?.state.showOriginal = e.modifierFlags.contains(.option)
            return e
        }
    }

    private func makePanel(_ frame: CGRect, mouse: Bool) -> NSPanel {
        let p = TranslatePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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

private final class TranslatePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// O escurecido da captura com rolagem, mas um clique fora da área fecha.
final class ClickDimView: NSView {
    let hole: CGRect
    var onClick: () -> Void = {}
    init(hole: CGRect) { self.hole = hole; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(rect: bounds)
        p.append(NSBezierPath(rect: hole))
        p.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.35).setFill()
        p.fill()
    }
    override func mouseDown(with event: NSEvent) {
        if !hole.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}

/// A área com a imagem traduzida (ou o original com ⌥) e a borda accent; hospeda o `.translationTask`.
struct TranslateArea: View {
    let state: TranslateState
    var onResult: @MainActor ([String]?) async -> Void
    var body: some View {
        ZStack {
            if let img = state.shown {
                Image(decorative: img, scale: state.scale).resizable()
                    .transition(.opacity)
            }
        }
        .overlay(Rectangle().strokeBorder(DS.accent, lineWidth: 2))
        .animation(.easeOut(duration: 0.12), value: state.showOriginal)
        .translationTask(state.config) { [texts = state.blocks.map(\.text), onResult] session in
            let out = await TranslateController.translations(texts, session: session)
            await onResult(out)
        }
    }
}

struct TranslateBar: View {
    let state: TranslateState
    var onTarget: (Locale.Language) -> Void
    var onPin: () -> Void
    var onCopy: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(state.targets, id: \.minimalIdentifier) { l in
                    Button { onTarget(l) } label: {
                        if l.languageCode == state.target.languageCode { Label(TranslateController.name(l), systemImage: "checkmark") }
                        else { Text(TranslateController.name(l)) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(state.source.map { "\(TranslateController.name($0)) (detectado)" } ?? "Detectado")
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold))
                    Text(TranslateController.name(state.target)).fontWeight(.medium)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(DS.Label.secondary)
                }
                .font(DS.Font.callout).foregroundStyle(DS.Label.primary)
                .padding(.horizontal, 10).frame(height: 26)
                .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r6))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Idioma de destino")
            Rectangle().fill(DS.separator).frame(width: 1, height: 18)
            if state.phase == .translating {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Traduzindo…").font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                }
                .padding(.horizontal, 8)
            }
            Button { state.showOriginal.toggle() } label: {
                HStack(spacing: 4) { Text(state.showOriginal ? "Ver tradução" : "Ver original"); Text("⌥").foregroundStyle(DS.Label.tertiary) }
            }
            .buttonStyle(DSButtonStyle(.secondary))
            .disabled(state.translated == nil)
            Button("Fixar", action: onPin).buttonStyle(DSButtonStyle(.secondary))
                .help("Fixa a área traduzida como pin")
            Button(action: onCopy) { HStack(spacing: 4) { Text("Copiar tradução"); Text("⌘C") } }
                .buttonStyle(DSButtonStyle(.primary))
                .disabled(state.texts.isEmpty)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(DS.Background.elevated, in: RoundedRectangle(cornerRadius: DS.Radius.r10))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r10).strokeBorder(DS.separator))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .padding(12)
    }
}

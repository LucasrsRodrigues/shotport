import Annotation
import AppKit
import DesignSystem
import KeyboardShortcuts
import SwiftUI

/// Dono de tudo no app: ajustes, permissões, captura, barra de menu e janelas.
/// O alvo do app só cria isto e chama `start()`.
@MainActor
public final class AppController {
    /// Até que onda o app funciona: ações e modos de ondas futuras aparecem desabilitados.
    public nonisolated static let currentWave = 9

    public let prefs = Preferences()
    public let permissions = Permissions()
    public let capture: CaptureService
    public let curtain = DesktopCurtain()
    private var statusItem: StatusItemController?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var historyWindow: NSWindow?
    public let history = HistoryStore()
    private(set) var quickAccess: QuickAccessController!
    private var overlay: OverlayController!
    private var curtainForCapture = false
    let pins = PinController()
    private(set) lazy var scroll = ScrollCaptureController(capture: capture, prefs: prefs)
    private(set) lazy var translator = TranslateController(capture: capture, prefs: prefs)
    private(set) lazy var recording = RecordingController(capture: capture, prefs: prefs)
    private let mediaPreview = MediaPreviewController()
    private var editors: [EditorWindowController] = []
    private var studios: [StudioWindowController] = []
    private var combines: [CombineWindowController] = []
    /// Liga a captura (arquivo salvo) ao item do histórico, para o editor atualizar os dois.
    private var historyIDs: [URL: UUID] = [:]

    public init() {
        capture = CaptureService(prefs: prefs)
        quickAccess = QuickAccessController(prefs: prefs)
        overlay = OverlayController(capture: capture, prefs: prefs)
    }

    /// Para as App Intents (vivem no alvo do app e chegam por aqui).
    public private(set) static weak var shared: AppController?
    private var waiters: [(AutomationResult) -> Void] = []
    private var waitTimeout: Task<Void, Never>?

    public func start() {
        Self.shared = self
        statusItem = StatusItemController(app: self)
        for a in CaptureAction.allCases {
            KeyboardShortcuts.onKeyUp(for: a.shortcutName) { [weak self] in self?.perform(a) }
        }
        capture.onError = { [weak self] msg in self?.showError(msg); self?.resolveAutomation(.failed(msg)) }
        capture.onRecognized = { [weak self] text in self?.resolveAutomation(text.map { .text($0) } ?? .failed("Nenhum texto encontrado")) }
        overlay.onCancel = { [weak self] in self?.resolveAutomation(.cancelled) }
        capture.onSaved = { [weak self] saved in
            guard let self else { return }
            self.resolveAutomation(.file(saved.url))
            let item = self.history.add(file: saved.url, thumbnail: saved.thumbnail, kind: saved.kind, app: saved.app, mode: saved.mode,
                                        pixelSize: saved.pixelSize, date: saved.date, duration: saved.duration)
            if let item { self.historyIDs[saved.url] = item.id }
            if self.prefs.showQuickAccess { self.quickAccess.show(saved) }
            self.hideCurtainAfterCapture()
        }
        overlay.onClose = { [weak self] in
            // A cortina sai depois da captura (ou já, se cancelou).
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                guard self?.scroll.isRunning != true, self?.recording.state.isActive != true else { return }   // elas tiram a cortina ao terminar
                self?.hideCurtainAfterCapture()
            }
        }
        quickAccess.onEdit = { [weak self] saved in
            guard saved.isImage else { self?.mediaPreview.show(saved.url); return }   // o Studio chega na v1
            self?.openEditor(url: saved.url, historyID: self?.historyIDs[saved.url], scale: saved.scale)
        }
        quickAccess.onText = { [weak self] saved in
            guard let src = CGImageSourceCreateWithURL(saved.url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
            self?.capture.recognize(img)
        }
        quickAccess.onPin = { [weak self] saved in
            guard let src = CGImageSourceCreateWithURL(saved.url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
            self?.pins.pin(image: img, scale: saved.scale, at: saved.sourceRect)
        }
        mediaPreview.saveFolder = { [weak self] in self?.prefs.saveFolder ?? FileManager.default.homeDirectoryForCurrentUser }
        mediaPreview.onPresent = { [weak self] w in self?.present(w) }
        mediaPreview.onStudio = { [weak self] url in self?.openStudio(url) }
        quickAccess.onStudio = { [weak self] saved in self?.openStudio(saved.url) }
        mediaPreview.onClose = { [weak self] in Task { @MainActor in self?.updateActivationPolicy() } }
        overlay.onRecord = { [weak self] target, gif, app in self?.recording.begin(target, gif: gif, app: app) }
        recording.onFinish = { [weak self] in self?.hideCurtainAfterCapture() }
        recording.onChange = { [weak self] in self?.onRecordingChange() }
        overlay.onScrolling = { [weak self] rect, display, app in self?.scroll.start(rect: rect, display: display, app: app) }
        overlay.onTranslate = { [weak self] image, rect, display, _ in self?.translator.start(image: image, rect: rect, display: display) }
        translator.onPin = { [weak self] img, scale, rect in self?.pins.pin(image: img, scale: scale, at: rect) }
        pins.onAnnotate = { [weak self] img, scale in self?.openEditor(image: img, scale: scale, title: "Pin", url: nil, historyID: nil) }
        KeyboardShortcuts.onKeyUp(for: .togglePins) { [weak self] in self?.pins.toggleAll() }
        history.prune(retentionDays: prefs.historyRetentionDays)
        history.indexMissing()
        scroll.onFinish = { [weak self] in self?.hideCurtainAfterCapture() }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; self.history.prune(retentionDays: self.prefs.historyRetentionDays) }
        }
        updateActivationPolicy()
        if !prefs.onboardingDone || !CGPreflightScreenCaptureAccess() { showOnboarding() }
    }

    public func perform(_ action: CaptureAction) {
        switch action {
        case .fullscreen: withCurtain { self.capture.captureFullscreen() }
        case .area: withCurtain { self.overlay.open(mode: .area, hud: false) }
        case .window: withCurtain { self.overlay.open(mode: .window, hud: false) }
        case .timer: withCurtain { self.overlay.open(mode: .timer, hud: true) }
        case .allInOne: overlay.recordGIF = false; withCurtain { self.overlay.open(mode: nil, hud: true) }
        case .history: showHistory()
        case .scrolling: withCurtain { self.overlay.open(mode: .scrolling, hud: false) }
        case .text: overlay.open(mode: .text, hud: false)
        case .translate: overlay.open(mode: .translate, hud: false)
        case .recordScreen, .recordGIF:
            // ⌘⇧2 de novo para a gravação.
            if recording.state.isActive { recording.stop(); return }
            overlay.recordGIF = action == .recordGIF
            withCurtain { self.overlay.open(mode: .record, hud: false) }
        default: NSSound.beep()   // Chega numa onda futura (o menu já mostra desabilitado).
        }
    }

    /// "Esconder ícones da mesa ao capturar": a cortina entra antes (200 ms de fade) e sai depois.
    private func withCurtain(_ run: @escaping @MainActor () -> Void) {
        guard prefs.hideDesktopIconsWhileCapturing, !curtain.isShown else { run(); return }
        curtain.show()
        curtainForCapture = true
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); run() }
    }

    private func hideCurtainAfterCapture() {
        guard curtainForCapture else { return }
        curtainForCapture = false
        curtain.hide()
    }

    // MARK: Automação (links shotport:// e App Intents, Onda 10)

    /// Link `shotport://…` vindo do macOS (Raycast, Alfred, scripts, outro Port).
    public func handle(_ url: URL) {
        guard let link = ShotportLink.parse(url) else {
            Toast.show("Link do Shotport desconhecido", symbol: "link", style: .warning); return
        }
        guard prefs.urlCommands else {
            Toast.show("Comandos por link estão desligados (Ajustes › Avançado)", symbol: "link", style: .info); return
        }
        switch link.command {
        case .stopRecording: if recording.state.isActive { recording.stop() }; return
        case .settings: showSettings(); return
        case .run(let action):
            let back = prefs.urlCallbacks && (link.success != nil || link.error != nil || link.cancel != nil)
            if back, link.returnsResult {
                waitForResult(timeout: action == .recordScreen || action == .recordGIF ? 3 * 3600 : 600) { r in
                    let target: URL? = switch r {
                    case .file(let u): link.success.map { ShotportLink.callback($0, [URLQueryItem(name: "file", value: u.path)]) }
                    case .text(let t): link.success.map { ShotportLink.callback($0, [URLQueryItem(name: "text", value: t)]) }
                    case .cancelled: link.cancel ?? link.error.map { ShotportLink.callback($0, [URLQueryItem(name: "errorMessage", value: "Cancelado")]) }
                    case .failed(let m): link.error.map { ShotportLink.callback($0, [URLQueryItem(name: "errorMessage", value: m)]) }
                    }
                    if let target { NSWorkspace.shared.open(target) }
                }
            }
            perform(action)
        }
    }

    /// Para as App Intents: executa a ação e espera a captura (ou o cancelamento).
    public func performAndWait(_ action: CaptureAction) async -> AutomationResult {
        await withCheckedContinuation { cont in
            waitForResult(timeout: 600) { cont.resume(returning: $0) }
            perform(action)
        }
    }

    /// Só uma espera por vez: um pedido novo cancela o anterior.
    private func waitForResult(timeout: Double, _ handler: @escaping (AutomationResult) -> Void) {
        resolveAutomation(.cancelled)
        waiters = [handler]
        waitTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { self?.resolveAutomation(.cancelled) }
        }
    }

    private func resolveAutomation(_ r: AutomationResult) {
        guard !waiters.isEmpty else { return }
        let w = waiters
        waiters = []
        waitTimeout?.cancel()
        w.forEach { $0(r) }
    }

    public func stopRecording() { if recording.state.isActive { recording.stop() } }

    public func showHistory() {
        if historyWindow == nil {
            let w = Self.window(size: CGSize(width: 1200, height: 780), title: "Histórico do Shotport")
            w.styleMask.insert(.resizable)
            w.styleMask.insert(.miniaturizable)
            w.minSize = CGSize(width: 900, height: 560)
            w.contentView = NSHostingView(rootView: HistoryView(store: history, prefs: prefs, onOpenItem: { [weak self] i in self?.openFromHistory(i) },
                                                          onCombine: { [weak self] in self?.openCombine($0) }))
            w.setFrameAutosaveName("History")
            historyWindow = w
            observeClose(w)
        }
        present(historyWindow!)
    }

    private func onRecordingChange() { statusItem?.updateRecording(recording.state) }

    // MARK: Editor (Onda 3)

    /// Abre uma captura no editor. Se ela já foi anotada, reabre o original com as anotações editáveis.
    public func openEditor(url: URL, historyID: UUID?, scale: CGFloat = 2) {
        if let id = historyID, let proj = history.project(id), let markup = try? JSONDecoder().decode(Markup.self, from: proj.markup) {
            openEditor(image: proj.image, markup: markup, title: url.deletingPathExtension().lastPathComponent, url: url, historyID: id)
            return
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            showError("Não deu para abrir \(url.lastPathComponent).")
            return
        }
        openEditor(image: img, scale: scale, title: url.deletingPathExtension().lastPathComponent, url: url, historyID: historyID)
    }

    func openEditor(image: CGImage, scale: CGFloat, title: String, url: URL?, historyID: UUID?) {
        openEditor(image: image, markup: Markup(scale: Double(scale)), title: title, url: url, historyID: historyID)
    }

    private func openEditor(image: CGImage, markup: Markup, title: String, url: URL?, historyID: UUID?) {
        if let open = editors.first(where: { $0.model.fileURL == url && url != nil }) { present(open.window); return }
        let model = EditorModel(image: image, markup: markup, title: title, fileURL: url, historyID: historyID)
        let ed = EditorWindowController(model: model, prefs: prefs)
        ed.onSave = { [weak self] m, rendered, url in
            guard let self else { return }
            let thumb = CaptureService.thumbnail(rendered)
            if let id = m.historyID, let data = try? JSONEncoder().encode(m.markup) {
                self.history.saveAnnotated(id, rendered: url, thumbnail: thumb, pixelSize: CGSize(width: rendered.width, height: rendered.height),
                                           original: m.image, markup: data)
            } else if let item = self.history.add(file: url, thumbnail: thumb, app: nil, mode: "Editor",
                                                  pixelSize: CGSize(width: rendered.width, height: rendered.height)),
                      let data = try? JSONEncoder().encode(m.markup) {
                m.historyID = item.id
                self.historyIDs[url] = item.id
                self.history.saveAnnotated(item.id, rendered: url, thumbnail: thumb, pixelSize: CGSize(width: rendered.width, height: rendered.height),
                                           original: m.image, markup: data)
            }
            if self.prefs.copyToClipboard { CaptureService.copy(image: rendered, url: url) }
        }
        ed.onPin = { [weak self] img, scale in self?.pins.pin(image: img, scale: scale, at: nil) }
        ed.onClose = { [weak self] e in
            self?.editors.removeAll { $0 === e }
            Task { @MainActor in self?.updateActivationPolicy() }
        }
        editors.append(ed)
        present(ed.window)
    }

    private func openFromHistory(_ i: HistoryItem) {
        guard i.kind == .image else { mediaPreview.show(history.fileURL(i)); return }
        let saved = i.savedPath.map { URL(fileURLWithPath: $0) }
        let url = saved.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? history.fileURL(i)
        openEditor(url: url, historyID: i.id)
    }

    // MARK: Janelas

    public func showSettings(_ section: SettingsSection = .capture) {
        if settingsWindow == nil {
            let w = Self.window(size: CGSize(width: 780, height: 540), title: "Ajustes do Shotport")
            w.contentView = NSHostingView(rootView: SettingsView(prefs: prefs, app: self, section: section))
            settingsWindow = w
            observeClose(w)
        }
        present(settingsWindow!)
    }

    public func showOnboarding() {
        if onboardingWindow == nil {
            let w = Self.window(size: CGSize(width: 560, height: 600), title: "Bem-vindo ao Shotport")
            let host = NSHostingView(rootView: OnboardingView(permissions: permissions, onFinish: { [weak self] in self?.finishOnboarding() }))
            w.contentView = host
            w.setContentSize(host.fittingSize)
            onboardingWindow = w
            observeClose(w)
        }
        permissions.refresh()
        present(onboardingWindow!)
    }

    private func finishOnboarding() {
        prefs.onboardingDone = true
        onboardingWindow?.close()
        statusItem?.pulse()
    }

    public func resetPermissions() {
        let alert = NSAlert()
        alert.messageText = "Redefinir as permissões do Shotport?"
        alert.informativeText = "O macOS esquece Gravação de Tela, Microfone, Câmera e Acessibilidade deste app. O Shotport fecha e pede de novo ao abrir."
        alert.addButton(withTitle: "Redefinir"); alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn, let id = Bundle.main.bundleIdentifier else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "All", id]
        try? p.run(); p.waitUntilExit()
        prefs.onboardingDone = false
        NSApp.terminate(nil)
    }

    public static func openKeyboardShortcutsSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    /// Sem ícone no Dock (LSUIElement); aparece enquanto Ajustes ou Boas-vindas estão abertos.
    /// Studio (Onda 8): editor de gravação. Só MP4/MOV (GIF não tem o que editar).
    func openStudio(_ url: URL) {
        guard ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) else { NSSound.beep(); return }
        if let open = studios.first(where: { $0.model.project.videoPath == url.path }) { present(open.window); return }
        Task { @MainActor in
            do {
                let model = try await StudioModel.open(video: url)
                let st = StudioWindowController(model: model, capture: capture, prefs: prefs)
                st.onClose = { [weak self] s in
                    self?.studios.removeAll { $0 === s }
                    Task { @MainActor in self?.updateActivationPolicy() }
                }
                studios.append(st)
                present(st.window)
            } catch {
                Toast.show("Não deu para abrir no Studio", symbol: "exclamationmark.triangle.fill", style: .warning)
            }
        }
    }

    public func updateActivationPolicy() {
        let windowOpen = [settingsWindow, onboardingWindow, historyWindow].contains { $0?.isVisible == true } || editors.contains { $0.window.isVisible } || mediaPreview.openCount > 0
            || studios.contains { $0.window.isVisible } || combines.contains { $0.window.isVisible }
        NSApp.setActivationPolicy(prefs.showDockIcon || windowOpen ? .regular : .accessory)
    }

    /// Combinar capturas (tela 15). Salvar entrega como captura nova e abre no editor.
    func openCombine(_ list: [HistoryItem]) {
        let items: [CombineModel.Item] = list.compactMap { i in
            guard let src = CGImageSourceCreateWithURL(history.fileURL(i) as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            return CombineModel.Item(name: i.app ?? i.name, image: img)
        }
        guard items.count >= 2 else { NSSound.beep(); return }
        let c = CombineWindowController(model: CombineModel(items: items, scale: 2))
        c.onSave = { [weak self] img, scale in
            guard let self else { return }
            self.capture.deliver(img, app: nil, mode: "Combinado", scale: scale)
            if let url = self.capture.recents.first?.url { self.openEditor(url: url, historyID: self.historyIDs[url], scale: scale) }
        }
        c.onClose = { [weak self, weak c] in
            self?.combines.removeAll { $0 === c }
            DispatchQueue.main.async { self?.updateActivationPolicy() }
        }
        combines.append(c)
        present(c.window)
    }

    private func present(_ w: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        if !w.isVisible { w.center() }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func observeClose(_ w: NSWindow) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateActivationPolicy() } }
            }
        }
    }

    private func showError(_ msg: String) {
        let alert = NSAlert()
        alert.messageText = "Não deu para capturar"
        alert.informativeText = msg
        alert.addButton(withTitle: "OK")
        if !CGPreflightScreenCaptureAccess() { alert.addButton(withTitle: "Abrir Ajustes do Sistema") }
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn { permissions.openSettings(.screen) }
    }

    static func window(size: CGSize, title: String) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        return w
    }
}

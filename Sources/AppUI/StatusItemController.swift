import AppKit
import DesignSystem
import KeyboardShortcuts
import SwiftUI

/// Ícone e menu da barra de menu (tela 01). NSStatusItem + NSMenu (abre em < 50 ms).
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let recentsItem = NSMenuItem()
    private let recentsHost = NSHostingView(rootView: RecentsStrip(items: [], open: { _ in }))
    private let curtainItem = NSMenuItem(title: "Esconder ícones da mesa", action: nil, keyEquivalent: "")
    private let conflictItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pinsItem = NSMenuItem(title: "Pins", action: nil, keyEquivalent: "")
    private let reopenItem = NSMenuItem(title: "Reabrir última miniatura", action: nil, keyEquivalent: "")
    private let conflictSeparator = NSMenuItem.separator()
    private unowned let app: AppController

    init(app: AppController) {
        self.app = app
        super.init()
        item.button?.image = MenuBarIcon.image()
        item.button?.toolTip = "Shotport"
        item.button?.setAccessibilityLabel("Shotport")
        menu.delegate = self
        menu.autoenablesItems = false
        build()
        item.menu = menu
    }

    private func build() {
        recentsHost.frame = NSRect(x: 0, y: 0, width: 280, height: 78)
        recentsItem.view = recentsHost
        menu.addItem(recentsItem)
        // Aviso quando o macOS também responde aos atalhos do Shotport (some quando resolvido).
        conflictItem.target = self
        conflictItem.action = #selector(openShortcutConflict)
        conflictItem.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
        menu.addItem(conflictItem)
        menu.addItem(conflictSeparator)

        func add(_ a: CaptureAction) {
            let mi = NSMenuItem(title: a.title, action: #selector(run(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = a.rawValue
            mi.image = NSImage(systemSymbolName: a.symbol, accessibilityDescription: nil)
            mi.setShortcut(for: a.shortcutName)
            mi.isEnabled = a.wave <= AppController.currentWave
            if !mi.isEnabled { mi.toolTip = "Chega na Onda \(a.wave)" }
            menu.addItem(mi)
        }
        [.area, .window, .fullscreen, .scrolling, .timer, .text, .translate].forEach(add)
        menu.addItem(.separator())
        [.recordScreen, .recordGIF].forEach(add)
        menu.addItem(.separator())
        [.allInOne, .history].forEach(add)
        reopenItem.target = self
        reopenItem.action = #selector(reopenLast)
        reopenItem.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil)
        menu.addItem(reopenItem)
        curtainItem.target = self
        curtainItem.action = #selector(toggleCurtain)
        curtainItem.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
        menu.addItem(curtainItem)
        pinsItem.image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
        pinsItem.submenu = NSMenu()
        menu.addItem(pinsItem)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Ajustes…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settings)
        let welcome = NSMenuItem(title: "Reabrir boas-vindas", action: #selector(openOnboarding), keyEquivalent: "")
        welcome.target = self
        welcome.image = NSImage(systemSymbolName: "hand.wave", accessibilityDescription: nil)
        menu.addItem(welcome)
        let quit = NSMenuItem(title: "Sair do Shotport", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        menu.addItem(quit)
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        let recents = app.capture.recents
        recentsItem.isHidden = recents.isEmpty
        recentsHost.rootView = RecentsStrip(items: recents.map { ($0.url, $0.thumbnail) }, open: { [weak self] url in
            self?.menu.cancelTracking(); NSWorkspace.shared.open(url)
        })
        curtainItem.state = app.curtain.isShown ? .on : .off
        reopenItem.isHidden = app.quickAccess.lastClosed == nil
        // Pins (tela 07): lista, bloquear/desbloquear, fechar, mostrar/ocultar todos.
        pinsItem.isHidden = app.pins.pins.isEmpty
        if let sub = pinsItem.submenu {
            sub.removeAllItems()
            app.pins.menuItems(target: self, toggle: #selector(togglePins), lock: #selector(togglePinLock(_:)), close: #selector(closePin(_:))).forEach(sub.addItem)
            sub.addItem(.separator())
            let all = NSMenuItem(title: "Mostrar/ocultar todos", action: #selector(togglePins), keyEquivalent: "")
            all.target = self
            all.setShortcut(for: .togglePins)
            sub.addItem(all)
        }
        let conflicts = SystemShortcuts.currentConflicts()
        conflictItem.isHidden = conflicts.isEmpty
        conflictSeparator.isHidden = conflicts.isEmpty
        conflictItem.title = "\(ListFormatter.localizedString(byJoining: conflicts)) também abre\(conflicts.count == 1 ? "" : "m") a captura do macOS…"
        conflictItem.toolTip = "Os dois apps respondem. Abre Ajustes › Atalhos para resolver."
    }

    @objc private func openShortcutConflict() { app.showSettings(.shortcuts) }

    func menuWillOpen(_ menu: NSMenu) {
        // ⌥ clique abre o HUD All-in-One (Onda 2).
        if NSEvent.modifierFlags.contains(.option) { menu.cancelTrackingWithoutAnimation(); app.perform(.allInOne) }
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let a = CaptureAction(rawValue: raw) else { return }
        // Fecha o menu antes de capturar para ele não sair na imagem.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { self.app.perform(a) } }
    }

    @objc private func toggleCurtain() { app.curtain.toggle() }
    @objc private func openSettings() { app.showSettings() }
    @objc private func openOnboarding() { app.showOnboarding() }

    // MARK: Gravando (tela 08 item 3): ponto + tempo; clique para

    private var recordingShown = false

    func updateRecording(_ st: RecState) {
        guard let button = item.button else { return }
        let active = st.phase == .recording || st.phase == .paused
        if active {
            if !recordingShown {
                recordingShown = true
                item.menu = nil
                item.length = NSStatusItem.variableLength
                button.image = nil
                button.target = self
                button.action = #selector(stopRecording)
                button.toolTip = "Clique para parar a gravação"
            }
            let paused = st.phase == .paused
            // Pulsa a 1 Hz (o tempo atualiza a cada 250 ms; meio segundo aceso, meio apagado).
            let lit = paused || Int(Date().timeIntervalSince1970 * 2) % 2 == 0
            let dot = NSAttributedString(string: "● ", attributes: [
                .foregroundColor: (paused ? NSColor.systemYellow : NSColor.systemRed).withAlphaComponent(lit ? 1 : 0.35),
                .font: NSFont.systemFont(ofSize: 11),
            ])
            let t = NSMutableAttributedString(attributedString: dot)
            t.append(NSAttributedString(string: st.clock, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]))
            button.attributedTitle = t
        } else if recordingShown {
            recordingShown = false
            button.attributedTitle = NSAttributedString(string: "")
            button.action = nil
            item.length = NSStatusItem.squareLength
            button.image = MenuBarIcon.image()
            button.toolTip = "Shotport"
            item.menu = menu
        }
    }

    @objc private func stopRecording() { app.recording.stop() }
    @objc private func reopenLast() { app.quickAccess.reopenLast() }
    @objc private func togglePins() { app.pins.toggleAll() }
    @objc private func togglePinLock(_ s: NSMenuItem) { if let id = s.representedObject as? UUID, let p = app.pins.pin(id: id) { p.locked.toggle() } }
    @objc private func closePin(_ s: NSMenuItem) { if let id = s.representedObject as? UUID, let p = app.pins.pin(id: id) { app.pins.close(p) } }

    /// Pulsa o ícone 2× no âmbar (fim do onboarding).
    func pulse() {
        guard let b = item.button else { return }
        let accent = DS.accent.nsColor
        for i in 0..<4 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.25) {
                MainActor.assumeIsolated { b.contentTintColor = i % 2 == 0 ? accent : nil }
            }
        }
    }
}

/// Faixa "Recentes" do menu: 3 últimas capturas (80 × 50); clique abre, arrastar solta o arquivo.
struct RecentsStrip: View {
    let items: [(URL, CGImage)]
    let open: (URL) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recentes").font(DS.Font.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { i in
                    let (url, img) = items[i]
                    Image(decorative: img, scale: 2).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 80, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                        .onTapGesture { open(url) }
                        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                        .help(url.lastPathComponent)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(width: 280, alignment: .leading)
    }
}

import AppKit
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// Miniaturas flutuantes depois de cada captura (tela 04). Painéis não ativantes: não roubam o
/// foco do app em uso. Até 3 visíveis no canto; o resto vira "+N · Fechar todas".
@MainActor
final class QuickAccessController {
    final class Item: Identifiable {
        let id = UUID()
        let saved: CaptureService.Saved
        let panel: NSPanel
        let state = CardState()
        var closeTask: Task<Void, Never>?
        init(saved: CaptureService.Saved, panel: NSPanel) { self.saved = saved; self.panel = panel }
    }

    @Observable final class CardState { var pinned = false; var hovering = false }

    static let card = CGSize(width: 240, height: 150)
    static let pad: CGFloat = 14          // margem do painel para a sombra
    static let gap: CGFloat = 12

    private let prefs: Preferences
    private var items: [Item] = []       // mais nova primeiro
    private var morePanel: NSPanel?
    /// Duplo clique, lápis ou ⌘E: abre no editor.
    var onEdit: (CaptureService.Saved) -> Void = { NSWorkspace.shared.open($0.url) }
    /// Pin (⌘P): vira um pin flutuante no lugar da captura.
    var onPin: (CaptureService.Saved) -> Void = { _ in }
    /// Copiar o texto da captura (OCR).
    var onText: (CaptureService.Saved) -> Void = { _ in }
    /// Vídeo: abre no Studio (Onda 8).
    var onStudio: (CaptureService.Saved) -> Void = { _ in }

    /// Última miniatura dispensada (x, deslizar ou tempo): "Desfazer" no toast e "Reabrir última captura" no menu.
    private(set) var lastClosed: CaptureService.Saved?
    var onLastClosedChange: () -> Void = {}

    init(prefs: Preferences) { self.prefs = prefs }

    /// Traz de volta a última miniatura fechada.
    func reopenLast() {
        guard let saved = lastClosed, FileManager.default.fileExists(atPath: saved.url.path) else { return }
        lastClosed = nil
        onLastClosedChange()
        Toast.dismiss()
        show(saved)
    }

    func show(_ saved: CaptureService.Saved) {
        let size = CGSize(width: Self.card.width + Self.pad * 2, height: Self.card.height + Self.pad * 2)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let item = Item(saved: saved, panel: panel)
        let host = SwipeHostingView(rootView: QuickAccessCard(
            image: NSImage(cgImage: saved.thumbnail, size: .zero), url: saved.url, state: item.state,
            badge: saved.isImage ? nil : "\(saved.kind == .gif ? "GIF" : "MP4") · \(HistoryItem.clock(saved.duration ?? 0))",
            onCopy: { [weak self] in self?.copy(item) },
            onSave: { [weak self] in self?.saveAs(item) },
            onClose: { [weak self] all in all ? self?.closeAll() : self?.dismiss(item) },
            onPin: { [weak self] in self?.onPin(saved); self?.close(item) },
            onOpen: { [weak self] in self?.onEdit(saved); self?.close(item) },
            onText: { [weak self] in self?.onText(saved) },
            onStudio: saved.kind == .video ? { [weak self] in self?.onStudio(saved); self?.close(item) } : nil,
            onHover: { [weak self] h in item.state.hovering = h; self?.scheduleClose(item) }
        ))
        // Deslizar com dois dedos em direção à borda dispensa a miniatura.
        let toRight = prefs.quickAccessCorner != .bottomLeft
        host.onSwipe = { [weak self, weak panel] dx in
            guard let self, let panel, self.items.contains(where: { $0 === item }) else { return }
            let base = self.frame(at: self.items.firstIndex { $0 === item } ?? 0, size: panel.frame.size)
            let push = toRight ? max(0, dx) : min(0, dx)
            panel.setFrameOrigin(CGPoint(x: base.minX + push, y: base.minY))
            panel.alphaValue = max(0.2, 1 - abs(push) / 220)
        }
        host.onSwipeEnd = { [weak self, weak panel] dx in
            guard let self, let panel else { return }
            if (toRight ? dx : -dx) > 70 {
                let out = panel.frame.offsetBy(dx: toRight ? 300 : -300, dy: 0)
                item.closeTask?.cancel()
                self.items.removeAll { $0 === item }
                self.remember(item.saved)
                NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.2; panel.animator().setFrame(out, display: true); panel.animator().alphaValue = 0 },
                                                     completionHandler: { Task { @MainActor in panel.orderOut(nil) } })
                self.layout(animated: true)
            } else {
                panel.alphaValue = 1
                self.layout(animated: true)
            }
        }
        panel.contentView = host
        // Entra deslizando da borda (spring 0,35 s).
        let start = frame(at: 0, size: size)
        let off = prefs.quickAccessCorner == .bottomLeft ? -(size.width + 24) : size.width + 24
        panel.setFrame(start.offsetBy(dx: off, dy: 0), display: false)
        panel.orderFrontRegardless()
        items.insert(item, at: 0)
        layout(animated: true)
        scheduleClose(item)
    }

    // MARK: Ações

    private func copy(_ item: Item) {
        CaptureService.copy(image: nil, url: item.saved.url)
        Toast.show("Copiado para a área de transferência")
        close(item)
    }

    private func saveAs(_ item: Item) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.saved.url.lastPathComponent
        panel.directoryURL = prefs.saveFolder
        panel.allowedContentTypes = [UTType(filenameExtension: item.saved.url.pathExtension) ?? .png]
        NSApp.activate()
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: item.saved.url, to: dest)
            Toast.show("Salvo em \(FileManager.default.displayName(atPath: dest.deletingLastPathComponent().path))")
            close(item)
        } catch {
            Toast.show("Não deu para salvar", symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Fechado pela pessoa (x): pode desfazer.
    private func dismiss(_ item: Item) {
        remember(item.saved)
        close(item)
    }

    private func remember(_ saved: CaptureService.Saved) {
        lastClosed = saved
        onLastClosedChange()
        Toast.show("Miniatura fechada", symbol: "xmark.circle.fill", style: .info,
                   action: ("Desfazer", { [weak self] in self?.reopenLast() }), hideAfter: 5)
    }

    func close(_ item: Item) {
        item.closeTask?.cancel()
        items.removeAll { $0 === item }
        let panel = item.panel
        NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.2; panel.animator().alphaValue = 0 },
                                             completionHandler: { Task { @MainActor in panel.orderOut(nil) } })
        layout(animated: true)
    }

    /// ⌥ clique no x, ou "Fechar todas".
    func closeAll() { for i in items { close(i) } }

    /// Fecha sozinho depois de N s (Ajustes › Quick Access), exceto com o mouse em cima ou fixada.
    private func scheduleClose(_ item: Item) {
        item.closeTask?.cancel()
        let secs = prefs.quickAccessAutoClose
        guard secs > 0, !item.state.pinned, !item.state.hovering else { return }
        item.closeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(secs))
            guard !Task.isCancelled else { return }
            self?.lastClosed = item.saved
            self?.onLastClosedChange()
            self?.close(item)
        }
    }

    // MARK: Layout

    private func screen() -> NSScreen {
        let m = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(m) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func frame(at index: Int, size: CGSize) -> CGRect {
        let vf = screen().visibleFrame
        let x = prefs.quickAccessCorner == .bottomLeft ? vf.minX + 20 - Self.pad : vf.maxX - 20 - Self.card.width - Self.pad
        let y = vf.minY + 20 - Self.pad + CGFloat(index) * (Self.card.height + Self.gap)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func layout(animated: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.35 : 0
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)   // aproxima o spring
            for (i, item) in items.enumerated() {
                if i < 3 {
                    if !item.panel.isVisible { item.panel.alphaValue = 1; item.panel.orderFrontRegardless() }
                    item.panel.animator().setFrame(frame(at: i, size: item.panel.frame.size), display: true)
                } else {
                    item.panel.orderOut(nil)
                }
            }
        }
        updateMore()
    }

    /// Pílula "+N · Fechar todas" acima da pilha.
    private func updateMore() {
        let extra = items.count - 3
        guard extra > 0 else { morePanel?.orderOut(nil); return }
        let host = NSHostingView(rootView: MorePill(count: extra) { [weak self] in self?.closeAll() })
        let size = host.fittingSize
        let top = frame(at: 2, size: CGSize(width: Self.card.width + Self.pad * 2, height: Self.card.height + Self.pad * 2))
        let f = CGRect(x: top.minX + Self.pad - 4, y: top.maxY - Self.pad + 4, width: size.width, height: size.height)
        let p = morePanel ?? {
            let p = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        p.contentView = host
        p.setFrame(f, display: true)
        p.orderFrontRegardless()
        morePanel = p
    }
}

struct MorePill: View {
    let count: Int
    let onCloseAll: () -> Void
    var body: some View {
        Button(action: onCloseAll) {
            Text("+\(count)  ·  Fechar todas").font(.system(size: 11, weight: .medium)).foregroundStyle(DS.Label.primary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(DS.Background.elevated, in: Capsule()).overlay(Capsule().strokeBorder(DS.separator))
        }
        .buttonStyle(.plain).padding(4)
    }
}

/// Uma miniatura (tela 04 itens 1–3).
struct QuickAccessCard: View {
    let image: NSImage
    let url: URL
    @Bindable var state: QuickAccessController.CardState
    var badge: String?
    var onCopy: () -> Void = {}
    var onSave: () -> Void = {}
    var onClose: (_ all: Bool) -> Void = { _ in }
    var onPin: () -> Void = {}
    var onOpen: () -> Void = {}
    var onText: () -> Void = {}
    var onStudio: (() -> Void)?
    var onHover: (Bool) -> Void = { _ in }

    var body: some View {
        ZStack {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: QuickAccessController.card.width, height: QuickAccessController.card.height).clipped()
            if state.hovering {
                Color.black.opacity(0.45)
                if badge != nil {
                    VStack(spacing: 10) {
                        Button(action: onOpen) {
                            Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(hex: 0x1D1D1F))
                                .frame(width: 44, height: 44).background(.white, in: Circle())
                        }
                        .buttonStyle(.plain).help("Ver a gravação (duplo clique)")
                        HStack(spacing: 8) {
                            pill("Copiar", action: onCopy)
                            pill("Salvar", action: onSave)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        pill("Copiar", action: onCopy)
                        pill("Salvar", action: onSave)
                    }
                }
                VStack {
                    HStack {
                        corner("xmark", help: "Fechar (⌥ clique fecha todas)") { onClose(NSEvent.modifierFlags.contains(.option)) }
                        Spacer()
                        if badge == nil { corner("pin", help: "Fixar na tela", action: onPin) }
                    }
                    Spacer()
                    if let onStudio {
                        HStack {
                            corner("wand.and.stars", help: "Editar no Studio (zoom, fundo, cortes)", action: onStudio)
                            Spacer()
                        }
                    }
                    if badge == nil {
                        HStack {
                            corner("pencil", help: "Anotar (duplo clique)", action: onOpen)
                            Spacer()
                            corner("text.viewfinder", help: "Copiar texto (OCR)", action: onText)
                        }
                    }
                }
                .padding(8)
            } else if let badge {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill").font(.system(size: 8, weight: .bold))
                    Text(verbatim: badge).font(.system(size: 10, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3)
                .background(.black.opacity(0.6), in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(8)
            } else if state.pinned {
                Image(systemName: "pin.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(5).background(.black.opacity(0.5), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(8)
            }
        }
        .frame(width: QuickAccessController.card.width, height: QuickAccessController.card.height)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.r10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.r10, style: .continuous).strokeBorder(.white.opacity(0.18)))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .animation(DS.Motion.fast, value: state.hovering)
        .onHover { h in onHover(h) }
        .onTapGesture(count: 2, perform: onOpen)
        // A própria miniatura é o arquivo: arrastar para Slack, Mail, Finder, Xcode…
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .padding(QuickAccessController.pad)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: 0x1D1D1F))
                .frame(width: 84, height: 26).background(.white, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func corner(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(Color(hex: 0x1D1D1F))
                .frame(width: 24, height: 24).background(.white.opacity(0.92), in: Circle())
        }
        .buttonStyle(.plain).help(help)
    }
}

/// Recebe o gesto de rolagem com dois dedos (o painel não ativa, mas o scroll chega mesmo assim).
final class SwipeHostingView<Content: View>: NSHostingView<Content> {
    var onSwipe: (CGFloat) -> Void = { _ in }
    var onSwipeEnd: (CGFloat) -> Void = { _ in }
    private var dx: CGFloat = 0

    override func scrollWheel(with e: NSEvent) {
        guard e.hasPreciseScrollingDeltas, abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) || dx != 0 else {
            super.scrollWheel(with: e); return
        }
        if e.phase == .began { dx = 0 }
        if e.phase == .changed || e.phase == .began {
            dx += e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX   // sentido dos dedos
            onSwipe(dx)
        } else if e.phase == .ended || e.phase == .cancelled {
            onSwipeEnd(dx); dx = 0
        }
    }
}

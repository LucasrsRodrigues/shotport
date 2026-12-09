import AppKit

/// "Esconder ícones da mesa" (tela 01, item 4): uma janela por tela com o papel de parede atual,
/// logo acima dos ícones da mesa e abaixo de todas as janelas.
@MainActor
public final class DesktopCurtain {
    private var windows: [NSWindow] = []
    public private(set) var isShown = false

    public init() {}

    public func toggle() { isShown ? hide() : show() }

    public func show() {
        hide()
        windows = NSScreen.screens.map { screen in
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            let v = NSImageView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.imageScaling = .scaleAxesIndependently
            if let url = NSWorkspace.shared.desktopImageURL(for: screen), let img = NSImage(contentsOf: url) { v.image = img }
            else { w.backgroundColor = .black }
            w.contentView = v
            w.setFrame(screen.frame, display: false)
            w.alphaValue = 0
            w.orderFront(nil)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.2; $0.timingFunction = .init(name: .easeOut); w.animator().alphaValue = 1 }
            return w
        }
        isShown = true
    }

    public func hide() {
        let old = windows
        windows = []
        isShown = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2; ctx.timingFunction = .init(name: .easeOut)
            for w in old { w.animator().alphaValue = 0 }
        }, completionHandler: { MainActor.assumeIsolated { for w in old { w.orderOut(nil) } } })
    }
}

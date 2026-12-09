import AppKit
import AppUI

// O alvo do app é só isto. Barra de menu, ajustes, captura e boas-vindas vivem no pacote (Sources/).
@main
@MainActor
final class ShotportApp: NSObject, NSApplicationDelegate {
    private let controller = AppController()

    static func main() {
        let app = NSApplication.shared
        let delegate = ShotportApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
    }

    /// Links shotport:// (Raycast, Alfred, scripts, outros Ports).
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls { controller.handle(u) }
    }

    /// Abrir o app de novo (Finder, Spotlight) mostra os Ajustes, já que não há janela principal.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { controller.showSettings() }
        return true
    }
}

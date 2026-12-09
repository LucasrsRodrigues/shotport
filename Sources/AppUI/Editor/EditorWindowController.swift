import Annotation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Uma janela de editor. Fechar com mudanças pergunta (só se houver algo novo).
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let model: EditorModel
    let window: NSWindow
    private let prefs: Preferences
    var onSave: (EditorModel, CGImage, URL) -> Void = { _, _, _ in }
    var onPin: (CGImage, CGFloat) -> Void = { _, _ in }
    var onClose: (EditorWindowController) -> Void = { _ in }

    init(model: EditorModel, prefs: Preferences) {
        self.model = model
        self.prefs = prefs
        window = AppController.window(size: CGSize(width: 1240, height: 780), title: model.title)
        super.init()
        window.styleMask.formUnion([.resizable, .miniaturizable])
        window.minSize = CGSize(width: 900, height: 560)
        window.delegate = self
        window.contentView = NSHostingView(rootView: EditorView(model: model, actions: EditorActions(
            save: { [weak self] in self?.save() },
            copy: { [weak self] in self?.copy() },
            share: { [weak self] in self?.share() },
            pin: { [weak self] in self?.pin() })))
        window.setFrameAutosaveName("Editor")
    }

    @discardableResult
    func save() -> Bool {
        guard let img = model.render() else { return false }
        let fm = FileManager.default
        var url = model.fileURL ?? prefs.saveFolder.appendingPathComponent("\(model.title).png")
        if !fm.fileExists(atPath: url.deletingLastPathComponent().path) { url = prefs.saveFolder.appendingPathComponent(url.lastPathComponent) }
        // Fundo transparente precisa de PNG.
        if case .transparent? = model.markup.background?.fill, url.pathExtension.lowercased() != "png" { url = url.deletingPathExtension().appendingPathExtension("png") }
        guard CaptureService.write(img, to: url) else { Toast.show("Não deu para salvar", symbol: "exclamationmark.triangle.fill"); return false }
        model.fileURL = url
        model.markSaved()
        onSave(model, img, url)
        Toast.show("Salvo em \(fm.displayName(atPath: url.deletingLastPathComponent().path))")
        return true
    }

    func copy() {
        guard let img = model.render() else { return }
        CaptureService.copy(image: img, url: nil)
        Toast.show("Copiado para a área de transferência")
    }

    func share() {
        guard let img = model.render() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(model.title).png")
        guard CaptureService.write(img, to: url), let view = window.contentView else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: CGRect(x: view.bounds.maxX - 170, y: view.bounds.maxY - 44, width: 28, height: 26), of: view, preferredEdge: .minY)
    }

    func pin() {
        guard let img = model.render() else { return }
        onPin(img, CGFloat(model.markup.scale))
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Salvar as anotações em “\(model.title)”?"
        alert.informativeText = "Se não salvar, as mudanças desta janela se perdem."
        alert.addButton(withTitle: "Salvar")
        alert.addButton(withTitle: "Não salvar")
        alert.addButton(withTitle: "Cancelar")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) { onClose(self) }
}

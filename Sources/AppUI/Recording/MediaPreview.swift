import AppKit
import AVKit
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// Prévia de vídeo/GIF (duplo clique ou ▶ no Quick Access, duplo clique no Histórico).
/// Espaço toca/pausa, ←/→ andam, Esc fecha.
@MainActor
final class MediaPreviewController: NSObject, NSWindowDelegate {
    private var windows: [URL: NSWindow] = [:]
    var saveFolder: () -> URL = { FileManager.default.homeDirectoryForCurrentUser }
    var onPresent: (NSWindow) -> Void = { _ in }
    var onClose: () -> Void = {}
    var onStudio: (URL) -> Void = { _ in }
    var openCount: Int { windows.count }

    func show(_ url: URL) {
        if let w = windows[url] { onPresent(w); return }
        let isGIF = url.pathExtension.lowercased() == "gif"
        var size = CGSize(width: 960, height: 600)
        if isGIF, let img = NSImage(contentsOf: url), img.size.width > 0 { size = img.size }
        else if let track = AVURLAsset(url: url).tracks(withMediaType: .video).first {
            let s = track.naturalSize.applying(track.preferredTransform)
            size = CGSize(width: abs(s.width), height: abs(s.height))
        }
        // Cabe em 70% da tela, em pontos (vídeo Retina tem o dobro de pixels).
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let k = min(1, screen.width * 0.7 / size.width, (screen.height * 0.7 - 52) / size.height)
        let content = CGSize(width: max(480, size.width * k), height: size.height * k + 52)

        let w = KeyWindow(contentRect: CGRect(origin: .zero, size: content), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        w.title = url.lastPathComponent
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        w.onEscape = { [weak w] in w?.performClose(nil) }

        let media: NSView
        if isGIF {
            let iv = NSImageView()
            iv.image = NSImage(contentsOf: url)
            iv.animates = true
            iv.imageScaling = .scaleProportionallyUpOrDown
            media = iv
        } else {
            let pv = AVPlayerView()
            pv.player = AVPlayer(url: url)
            pv.controlsStyle = .inline
            pv.showsFullScreenToggleButton = true
            pv.player?.play()
            media = pv
        }
        let bar = NSHostingView(rootView: PreviewBar(url: url, isGIF: isGIF, saveFolder: saveFolder(), onStudio: { [weak self, weak w] in
            w?.performClose(nil); self?.onStudio(url)
        }))
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        for v in [media, bar] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            media.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            media.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            media.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            media.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 52),
        ])
        w.contentView = root
        w.titlebarAppearsTransparent = true
        windows[url] = w
        onPresent(w)
        w.makeFirstResponder(media)
    }

    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow, let url = windows.first(where: { $0.value === w })?.key else { return }
        ((w.contentView?.subviews.first) as? AVPlayerView)?.player?.pause()
        windows[url] = nil
        onClose()
    }
}

private final class KeyWindow: NSWindow {
    var onEscape: () -> Void = {}
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

struct PreviewBar: View {
    let url: URL
    let isGIF: Bool
    let saveFolder: URL
    var onStudio: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: info).font(DS.Font.monoSmall).foregroundStyle(DS.Label.secondary)
            Spacer()
            if !isGIF {
                Button("Editar no Studio", action: onStudio).buttonStyle(DSButtonStyle(.secondary))
            }
            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(DSButtonStyle(.plain))
            if !isGIF {
                Button("Abrir no QuickTime") {
                    NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/QuickTime Player.app"), configuration: .init())
                }.buttonStyle(DSButtonStyle(.secondary))
            }
            Button("Salvar como…", action: saveAs).buttonStyle(DSButtonStyle(.secondary))
            Button("Copiar") {
                CaptureService.copy(image: nil, url: url)
                Toast.show("Copiado para a área de transferência")
            }.buttonStyle(DSButtonStyle(.primary)).keyboardShortcut("c", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Background.window)
    }

    private var info: String {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        return "\(isGIF ? "GIF" : url.pathExtension.uppercased()) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    private func saveAs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.directoryURL = saveFolder
        panel.allowedContentTypes = [UTType(filenameExtension: url.pathExtension) ?? .movie]
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: url, to: dest)
        Toast.show("Salvo em \(FileManager.default.displayName(atPath: dest.deletingLastPathComponent().path))")
    }
}

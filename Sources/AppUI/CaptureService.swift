import AppKit
import Capture
import UniformTypeIdentifiers

/// Captura e entrega: salvar na pasta, copiar, som, histórico e Quick Access (via `onSaved`).
@MainActor
public final class CaptureService {
    public struct Saved: Sendable, Identifiable {
        public let id = UUID()
        public let url: URL
        public let thumbnail: CGImage
        public let pixelSize: CGSize
        public let app: String?
        public let mode: String
        public let date: Date
        /// Onde estava na tela (pontos, espaço CoreGraphics), para o pin abrir no mesmo lugar.
        public var sourceRect: CGRect?
        public var scale: CGFloat = 2
        /// Gravações (Onda 5): vídeo ou GIF, com a duração.
        public var kind: HistoryItem.Kind = .image
        public var duration: Double?
        public var isImage: Bool { kind == .image }
    }

    private let prefs: Preferences
    let capturer = AreaCapturer(excludingBundleIDs: [Bundle.main.bundleIdentifier ?? "app.shotport.mac"])
    public private(set) var recents: [Saved] = []
    public var onSaved: ((Saved) -> Void)?
    /// OCR terminou: o texto copiado, ou nil se não havia texto (para links e Atalhos).
    var onRecognized: ((String?) -> Void)?
    public var onError: ((String) -> Void)?

    public init(prefs: Preferences) { self.prefs = prefs }

    /// Tela cheia do monitor onde está o cursor (sem overlay).
    public func captureFullscreen() {
        let p = OverlayController.mouseCG()
        let displays = DisplayInfo.all()
        guard let display = displays.first(where: { $0.frame.contains(p) }) ?? displays.first else { return }
        captureRect(display.frame, on: display, app: NSWorkspace.shared.frontmostApplication?.localizedName,
                    mode: "Tela cheia", showsCursor: prefs.captureShowsCursor)
    }

    func captureRect(_ rect: CGRect, on display: DisplayInfo, app: String?, mode: String, showsCursor: Bool) {
        Task {
            do {
                let image = try await capturer.capture(rect: rect, on: display, showsCursor: showsCursor)
                deliver(image, app: app, mode: mode, sourceRect: rect, scale: display.scale)
            } catch { report(error) }
        }
    }

    func captureWindow(_ w: WindowInfo, shadow: Bool) {
        Task {
            do {
                let image = try await capturer.captureWindow(id: w.id, shadow: shadow)
                deliver(image, app: w.app, mode: "Janela", sourceRect: shadow ? nil : w.frame, scale: CGFloat(image.width) / max(1, w.frame.width))
            } catch { report(error) }
        }
    }

    /// Foto de cada monitor (fundo congelado e lupa). Vazio se não houver permissão.
    func snapshotDisplays(_ displays: [DisplayInfo]) async -> [CGDirectDisplayID: CGImage] {
        var out: [CGDirectDisplayID: CGImage] = [:]
        try? await capturer.refresh()
        for d in displays {
            if let img = try? await capturer.capture(rect: d.frame, on: d) { out[d.id] = img }
        }
        return out
    }

    /// Recorte (pixel-alinhado) de uma foto inteira do monitor.
    static func crop(_ image: CGImage, rect: CGRect, display: DisplayInfo) -> CGImage? {
        let src = ScreenGeometry.sourceRect(for: rect, on: display)
        let s = display.scale
        let px = CGRect(x: src.minX * s, y: src.minY * s, width: src.width * s, height: src.height * s).integral
        return image.cropping(to: px)
    }

    func reportPermissionProblem() { onError?("O Shotport precisa da permissão de Gravação de Tela.") }

    private func report(_ error: Error) {
        onError?(CGPreflightScreenCaptureAccess() ? error.localizedDescription : "O Shotport precisa da permissão de Gravação de Tela.")
    }

    // MARK: OCR (modo Texto, ⌘⇧2)

    /// Reconhece o texto (e QR) e copia. Sem texto: avisa e não mexe na área de transferência.
    func recognize(_ image: CGImage) {
        Task { @MainActor in
            let r = await TextReader.read(image)
            guard !r.isEmpty else {
                Toast.show("Nenhum texto encontrado nesta área", symbol: "info.circle.fill", style: .info)
                onRecognized?(nil)
                return
            }
            let out = r.codes.isEmpty ? r.text : (r.lines.isEmpty ? r.codes.joined(separator: "\n") : r.codes.joined(separator: "\n") + "\n\n" + r.text)
            onRecognized?(out)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(out, forType: .string)
            if prefs.shutterSound { NSSound(named: "Pop")?.play() }
            if let code = r.codes.first {
                Toast.show(r.codes.count == 1 ? "QR copiado: \(code.prefix(40))" : "\(r.codes.count) códigos copiados", symbol: "qrcode")
            } else {
                let n = r.lines.count
                Toast.show("Texto copiado · \(n) \(n == 1 ? "linha" : "linhas")", symbol: "text.viewfinder")
            }
        }
    }

    func recognizeRect(_ rect: CGRect, on display: DisplayInfo) {
        Task { @MainActor in
            do {
                recognize(try await capturer.capture(rect: rect, on: display, showsCursor: false))
            } catch { report(error) }
        }
    }

    func deliver(_ image: CGImage, app: String?, mode: String, sourceRect: CGRect? = nil, scale: CGFloat = 2) {
        let fmt = prefs.imageFormat
        let ext = fmt == .png ? "png" : fmt == .jpeg ? "jpg" : "heic"
        let date = Date()
        let name = FileNameTemplate(prefs.fileNameTemplate).render(date: date, app: app, mode: mode)
        let url = FileNameTemplate.uniqueURL(in: prefs.saveFolder, name: name, ext: ext)
        guard Self.write(image, to: url) else { onError?("Não foi possível salvar em \(prefs.saveFolderName)."); return }

        if prefs.copyToClipboard { Self.copy(image: image, url: url) }
        if prefs.shutterSound { _ = NSSound(named: "Grab")?.play() ?? NSSound(named: "Pop")?.play() }
        let saved = Saved(url: url, thumbnail: Self.thumbnail(image), pixelSize: CGSize(width: image.width, height: image.height),
                          app: app, mode: mode, date: date, sourceRect: sourceRect, scale: scale)
        recents.insert(saved, at: 0)
        recents = Array(recents.prefix(3))
        onSaved?(saved)
    }

    /// Gravação pronta (MP4 ou GIF já na pasta): histórico, Recentes, Quick Access.
    func deliverMovie(url: URL, thumbnail: CGImage, pixelSize: CGSize, duration: Double, kind: HistoryItem.Kind, app: String?) {
        if prefs.copyToClipboard { Self.copy(image: nil, url: url) }
        var saved = Saved(url: url, thumbnail: Self.thumbnail(thumbnail), pixelSize: pixelSize, app: app,
                          mode: kind == .gif ? "GIF" : "Gravação", date: Date())
        saved.kind = kind
        saved.duration = duration
        recents.insert(saved, at: 0)
        recents = Array(recents.prefix(3))
        onSaved?(saved)
    }

    static func copy(image: CGImage?, url: URL?) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let img = image.map { NSImage(cgImage: $0, size: .zero) } ?? url.flatMap { NSImage(contentsOf: $0) }
        pb.writeObjects([img as Any, url.map { $0 as NSURL } as Any].compactMap { $0 as? NSPasteboardWriting })
    }

    /// Grava no formato da extensão (png, jpg, heic).
    static func write(_ image: CGImage, to url: URL) -> Bool {
        let type: UTType = switch url.pathExtension.lowercased() { case "jpg", "jpeg": .jpeg; case "heic": .heic; default: .png }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// Miniatura até 480 × 300 px (Quick Access em Retina, Recentes e Histórico).
    static func thumbnail(_ img: CGImage, maxSize: CGSize = CGSize(width: 480, height: 300)) -> CGImage {
        let k = min(1, min(maxSize.width / Double(img.width), maxSize.height / Double(img.height)))
        let w = max(1, Int(Double(img.width) * k)), h = max(1, Int(Double(img.height) * k))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }
}

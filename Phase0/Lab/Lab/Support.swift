import AppKit
import AVFoundation
import Capture

enum PNG {
    static func write(_ img: CGImage, to url: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
    }
}

enum Thumbnail {
    /// Miniatura 240×150 (proporção mantida) como o Quick Access faz.
    static func make(_ img: CGImage) -> CGImage {
        let k = min(480.0 / Double(img.width), 300.0 / Double(img.height))
        let w = max(1, Int(Double(img.width) * k)), h = max(1, Int(Double(img.height) * k))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }
}

@MainActor
final class ThumbnailPanel {
    let panel: NSPanel
    init(image: CGImage) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 150), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        let v = NSImageView(image: NSImage(cgImage: image, size: NSSize(width: 240, height: 150)))
        v.imageScaling = .scaleProportionallyUpOrDown; v.wantsLayer = true; v.layer?.cornerRadius = 10; v.layer?.masksToBounds = true
        panel.contentView = v
        if let s = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: s.minX + 16, y: s.minY + 16)) }
    }
    func show() { panel.orderFrontRegardless(); panel.display(); CATransaction.flush() }
    func close() { panel.orderOut(nil) }
}

enum PixelDiff {
    /// Fração de pixels com bytes diferentes, sem conversão de cor (mesmo layout exigido).
    static func raw(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height, a.bitsPerPixel == b.bitsPerPixel,
              let da = a.dataProvider?.data, let db = b.dataProvider?.data, let pa = CFDataGetBytePtr(da), let pb = CFDataGetBytePtr(db) else { return -1 }
        let bpp = a.bitsPerPixel / 8
        var diff = 0
        for y in 0..<a.height {
            let ra = pa + y * a.bytesPerRow, rb = pb + y * b.bytesPerRow
            for x in 0..<a.width where memcmp(ra + x * bpp, rb + x * bpp, bpp) != 0 { diff += 1 }
        }
        return Double(diff) / Double(a.width * a.height)
    }

    /// Fração de pixels diferentes (tolerância 1 por canal).
    static func fraction(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height else { return 1 }
        func bytes(_ i: CGImage) -> [UInt8] {
            var buf = [UInt8](repeating: 0, count: i.width * i.height * 4)
            let ctx = CGContext(data: &buf, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return buf
        }
        let x = bytes(a), y = bytes(b)
        var diff = 0
        for p in stride(from: 0, to: x.count, by: 4) where abs(Int(x[p]) - Int(y[p])) > 1 || abs(Int(x[p + 1]) - Int(y[p + 1])) > 1 || abs(Int(x[p + 2]) - Int(y[p + 2])) > 1 { diff += 1 }
        return Double(diff) / Double(a.width * a.height)
    }
}

enum FrontWindow {
    /// Janela normal mais à frente que não é do Lab: (nome do app, quadro em pontos CoreGraphics).
    static func find() -> (String, CGRect)? {
        let me = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat], let rect = CGRect(dictionaryRepresentation: b as CFDictionary),
                  rect.width > 300, rect.height > 300 else { continue }
            return ((w[kCGWindowOwnerName as String] as? String) ?? "?", rect)
        }
        return nil
    }
}

enum ScrollEvent {
    /// Rolagem por pixels no ponto (espaço CoreGraphics). Precisa de Acessibilidade.
    static func post(pixels: Int32, at p: CGPoint) {
        CGWarpMouseCursorPosition(p)
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: pixels, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }
}

enum CPU {
    /// Segundos de CPU (usuário + sistema) do processo até agora.
    static func now() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }
}

@MainActor
final class OverlayController {
    private var panels: [NSPanel] = []

    /// Mostra o overlay de seleção em todas as telas; devolve ms até estar desenhado.
    func show() -> Double {
        let start = ContinuousClock.now
        if panels.isEmpty {
            panels = NSScreen.screens.map { screen in
                let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                p.level = .screenSaver
                p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                p.isOpaque = false; p.hasShadow = false
                p.backgroundColor = NSColor.black.withAlphaComponent(0.25)
                p.hidesOnDeactivate = false
                p.becomesKeyOnlyIfNeeded = true
                let label = NSTextField(labelWithString: "Shotport Lab · overlay de seleção")
                label.font = .systemFont(ofSize: 28, weight: .semibold); label.textColor = .white
                label.frame = NSRect(x: 40, y: screen.frame.height / 2, width: 800, height: 40)
                p.contentView?.addSubview(label)
                return p
            }
        }
        for p in panels { p.orderFrontRegardless(); p.display() }
        CATransaction.flush()
        return ms(ContinuousClock.now - start)
    }

    func hide() { for p in panels { p.orderOut(nil) } }
}

/// Painel que pisca branco e toca um bipe a cada 2 s durante a gravação, para medir a
/// diferença entre vídeo e áudio depois (o bipe sai pelos alto-falantes: entra no áudio do
/// sistema e o microfone também ouve).
@MainActor
final class SyncBeacon {
    let panel: NSPanel
    private var timer: Timer?
    private let sound = NSSound(named: "Tink")
    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar; panel.backgroundColor = .black
        if let s = NSScreen.main?.frame { panel.setFrameOrigin(NSPoint(x: s.maxX - 240, y: s.maxY - 280)) }
    }
    func start() {
        panel.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.panel.backgroundColor = .white; self.panel.display(); self.sound?.stop(); self.sound?.play()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.panel.backgroundColor = .black; self.panel.display() }
            }
        }
    }
    func stop() { timer?.invalidate(); panel.orderOut(nil) }
    /// Retângulo do painel no vídeo (pixels, origem em cima).
    func rectInVideo(display: DisplayInfo, videoSize: CGSize) -> CGRect {
        let f = ScreenGeometry.flip(panel.frame, mainScreenHeight: NSScreen.screens.first?.frame.height ?? 0)
        let kx = videoSize.width / display.frame.width, ky = videoSize.height / display.frame.height
        return CGRect(x: (f.minX - display.frame.minX) * kx, y: (f.minY - display.frame.minY) * ky, width: f.width * kx, height: f.height * ky).insetBy(dx: 20, dy: 20)
    }
}

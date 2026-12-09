import AppKit
import Annotation
import Capture
import DesignSystem
import SwiftUI

/// Mesa de mentira (gradiente + janela de navegador) para os snapshots das telas 02, 04 e 10,
/// no mesmo espírito das telas do Figma.
@MainActor
enum FakeDesktop {
    static func image(width: Int = 2880, height: Int = 1800, window: Bool = true) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let W = CGFloat(width), H = CGFloat(height), k = W / 1440
        func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
        }
        let g = CGGradient(colorsSpace: cs, colors: [c(0x3B3F9E), c(0x8E5BA8), c(0xF3A56B)] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])
        guard window else { return ctx.makeImage()! }
        // Janela (coordenadas do Figma em pontos, y para baixo → converte).
        func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * k, y: H - (y + h) * k, width: w * k, height: h * k) }
        let win = R(200, 150, 880, 560)
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 40 * k, color: c(0x000000, 0.3))
        ctx.addPath(CGPath(roundedRect: win, cornerWidth: 12 * k, cornerHeight: 12 * k, transform: nil))
        ctx.setFillColor(c(0xFFFFFF)); ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setFillColor(c(0xF2F2F4)); ctx.fill(R(200, 150, 880, 44).intersection(win))
        for (i, col) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            ctx.setFillColor(c(UInt32(col))); ctx.fillEllipse(in: R(218 + CGFloat(i) * 20, 166, 12, 12))
        }
        ctx.setFillColor(c(0xE4E4E8)); ctx.addPath(CGPath(roundedRect: R(290, 160, 600, 24), cornerWidth: 6 * k, cornerHeight: 6 * k, transform: nil)); ctx.fillPath()
        ctx.setFillColor(c(0x1D1D1F)); ctx.fill(R(256, 228, 360, 26))
        for (i, w) in [620.0, 580, 600, 380].enumerated() {
            ctx.setFillColor(c(0xE5E5EA)); ctx.fill(R(256, 284 + CGFloat(i) * 22, CGFloat(w), 9))
        }
        ctx.setFillColor(c(0xF5F5F7)); ctx.addPath(CGPath(roundedRect: R(256, 390, 560, 130), cornerWidth: 10 * k, cornerHeight: 10 * k, transform: nil)); ctx.fillPath()
        let og = CGGradient(colorsSpace: cs, colors: [c(0xFDE047), c(0xF97316)] as CFArray, locations: [0, 1])!
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: R(836, 390, 200, 130), cornerWidth: 10 * k, cornerHeight: 10 * k, transform: nil)); ctx.clip()
        ctx.drawLinearGradient(og, start: R(836, 390, 200, 130).origin, end: CGPoint(x: R(836, 390, 200, 130).maxX, y: R(836, 390, 200, 130).maxY), options: [])
        ctx.restoreGState()
        for i in 0..<3 { ctx.setFillColor(c(0xE5E5EA)); ctx.fill(R(256, 550 + CGFloat(i) * 22, CGFloat([640, 700, 520][i]), 9)) }
        return ctx.makeImage()!
    }

    /// Recorte só da janela (miniaturas).
    static func windowShot() -> CGImage {
        image().cropping(to: CGRect(x: 180 * 2, y: 130 * 2, width: 920 * 2, height: 600 * 2))!
    }

    /// Editor da tela 05 (anotações do Figma) ou 06 (com fundo).
    static func editorModel(background: Bool) -> EditorModel {
        let m = EditorModel(image: windowShot(), markup: Markup(scale: 2), title: "Shotport 2026-12-08 às 14.32.10", fileURL: URL(fileURLWithPath: "/tmp/x.png"), historyID: nil)
        func make(_ k: Annotation.Kind, _ a: CGPoint, _ b: CGPoint = .zero, _ f: (inout Annotation) -> Void = { _ in }) -> Annotation {
            var x = m.newAnnotation(k); x.start = a; x.end = b; f(&x); return x
        }
        var mk = m.markup
        mk.annotations = [
            make(.rect, CGPoint(x: 206, y: 50), CGPoint(x: 1436, y: 122)),
            make(.pixelate, CGPoint(x: 176, y: 606), CGPoint(x: 900, y: 652)),
            make(.arrow, CGPoint(x: 1040, y: 470), CGPoint(x: 720, y: 640)) { $0.arrowStyle = .curved },
            make(.text, CGPoint(x: 960, y: 372)) { $0.text = "Use client_credentials aqui"; $0.fontSize = 34 },
            make(.counter, CGPoint(x: 206, y: 50)) { $0.number = 1 },
            make(.counter, CGPoint(x: 176, y: 606)) { $0.number = 2 },
        ]
        if background {
            var bg = Background.presets[1]; bg.aspect = .wide
            mk.background = bg
            mk.annotations = []
        }
        m.markup = mk
        m.tool = background ? .background : .arrow
        if !background { m.selectedID = mk.annotations[2].id }
        return m
    }

    /// Tela 15: três recortes da janela falsa.
    static func combineModel() -> CombineModel {
        let shot = windowShot()
        let parts = [CGRect(x: 0, y: 0, width: 1840, height: 1200), CGRect(x: 0, y: 0, width: 1840, height: 700), CGRect(x: 300, y: 200, width: 1200, height: 1000)]
        let items = zip(["Painel de login", "Token gerado", "Resposta 200"], parts).map { CombineModel.Item(name: $0, image: shot.cropping(to: $1)!) }
        let m = CombineModel(items: items, scale: 2)
        m.selected = m.items[1].id
        m.preview = Combine.render(items.map(\.image), spec: m.spec, maxSide: 1600)
        return m
    }

    static func historyStore() -> HistoryStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shotport-snap-history")
        try? FileManager.default.removeItem(at: dir)
        let store = HistoryStore(dir: dir)
        let thumb = CaptureService.thumbnail(windowShot())
        let src = dir.appendingPathComponent("src", isDirectory: true)
        try? FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        let now = Date()
        let rows: [(String, String, HistoryItem.Kind, Double?, CGSize, String, Double)] = [
            ("Shotport 2026-12-07 às 18.04.51", "png", .image, nil, CGSize(width: 2880, height: 1800), "Xcode", 26),
            ("Gravação 2026-12-07 às 17.40", "mp4", .video, 42, CGSize(width: 1920, height: 1080), "Wireport", 26.5),
            ("Shotport 2026-12-07 às 11.20.03", "png", .image, nil, CGSize(width: 1440, height: 900), "Safari", 27),
            ("Shotport 2026-12-07 às 09.12.44", "png", .image, nil, CGSize(width: 1440, height: 900), "Safari", 27.5),
            ("Bug do menu", "gif", .gif, 8, CGSize(width: 800, height: 500), "Xcode", 0.3),
            ("Shotport 2026-12-08 às 14.32.10", "png", .image, nil, CGSize(width: 1440, height: 900), "Safari", 0.25),
            ("Gravação 2026-12-08 às 15.02", "mp4", .video, 42, CGSize(width: 1920, height: 1080), "Wireport", 0.2),
            ("Shotport 2026-12-08 às 15.10.22", "png", .image, nil, CGSize(width: 1440, height: 900), "Safari", 0.1),
        ]
        for r in rows {
            let f = src.appendingPathComponent("\(r.0).\(r.1)")
            try? Data(count: Int(r.4.width * r.4.height / 9)).write(to: f)
            let item = store.add(file: f, thumbnail: thumb, kind: r.2, app: r.5, mode: "Área", pixelSize: r.4,
                                 date: now.addingTimeInterval(-r.6 * 3600), duration: r.3)
            if r.0.contains("09.12") { store.togglePin(item!.id) }
        }
        return store
    }
}

/// Tela 04 montada para o snapshot: pilha com hover na primeira e o toast.
struct QuickAccessScene: View {
    var body: some View {
        let thumb = NSImage(cgImage: CaptureService.thumbnail(FakeDesktop.windowShot()), size: .zero)
        let url = URL(fileURLWithPath: "/tmp/x.png")
        let hover = QuickAccessController.CardState(); hover.hovering = true
        let pinned = QuickAccessController.CardState(); pinned.pinned = true
        return ZStack(alignment: .bottomLeading) {
            Image(nsImage: NSImage(cgImage: FakeDesktop.image(), size: CGSize(width: 1440, height: 900))).resizable()
            VStack(alignment: .leading, spacing: 0) {
                MorePill(count: 2) {}.padding(.leading, 6)
                QuickAccessCard(image: thumb, url: url, state: hover).padding(.bottom, -QuickAccessController.pad * 2 + QuickAccessController.gap)
                QuickAccessCard(image: thumb, url: url, state: pinned).padding(.bottom, -QuickAccessController.pad * 2 + QuickAccessController.gap)
                QuickAccessCard(image: thumb, url: url, state: .init())
            }
            .padding(.leading, 20 - QuickAccessController.pad).padding(.bottom, 20 - QuickAccessController.pad)
            ToastView(text: "Copiado para a área de transferência", symbol: "checkmark.circle.fill")
                .frame(maxWidth: .infinity).padding(.bottom, 24)
        }
        .frame(width: 1440, height: 900)
    }
}

/// Tela 07 para o snapshot: pin com o HUD e um pin bloqueado.
struct PinScene: View {
    var body: some View {
        let c = PinController()
        let shot = FakeDesktop.windowShot()
        let p = PinController.Pin(image: shot.cropping(to: CGRect(x: 0, y: 0, width: 1100, height: 760))!, scale: 2)
        p.opacity = 0.8
        return ZStack(alignment: .topLeading) {
            Image(nsImage: NSImage(cgImage: FakeDesktop.image(), size: CGSize(width: 1440, height: 900))).resizable()
            Image(nsImage: NSImage(cgImage: p.image, size: p.naturalSize))
                .overlay(Rectangle().strokeBorder(Color(cgColor: DS.accent.nsColor.cgColor), lineWidth: 2))
                .opacity(p.opacity)
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
                .offset(x: 820, y: 150)
            PinHUD(pin: p, controller: c).fixedSize().frame(width: 550 + 20, alignment: .trailing).offset(x: 820 - 10, y: 92)
            Image(nsImage: NSImage(cgImage: CaptureService.thumbnail(shot), size: CGSize(width: 280, height: 182)))
                .opacity(0.6)
                .overlay(alignment: .topLeading) {
                    Label("Click-through", systemImage: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule()).padding(6)
                }
                .shadow(color: .black.opacity(0.3), radius: 12, y: 5)
                .offset(x: 1040, y: 560)
        }
        .frame(width: 1440, height: 900)
    }
}

/// Tela 03 para o snapshot: região tracejada, dica, prévia com 3 telas e a barra.
struct ScrollScene: View {
    var body: some View {
        let state = ScrollState()
        let shot = FakeDesktop.windowShot()
        // Prévia: a página "longa" = a mesma janela empilhada 3×.
        let w = shot.width, h = shot.height
        let ctx = CGContext(data: nil, width: w, height: h * 3, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        for i in 0..<3 { ctx.draw(shot, in: CGRect(x: 0, y: i * h, width: w, height: h)) }
        state.preview = ctx.makeImage()
        state.pixelWidth = 1440; state.pixelHeight = 3120; state.screens = 3; state.viewportFraction = 1 / 3.0
        let region = CGRect(x: 380, y: 230, width: 520, height: 460)
        return ZStack(alignment: .topLeading) {
            Image(nsImage: NSImage(cgImage: FakeDesktop.image(), size: CGSize(width: 1440, height: 900))).resizable()
            Representable { DimView(hole: CGRect(x: region.minX, y: 900 - region.maxY, width: region.width, height: region.height)) }
            ScrollHint(state: state).frame(width: 320, height: 44).offset(x: region.midX - 160, y: region.maxY - 60)
            ScrollPreview(state: state).frame(width: 170, height: region.height).offset(x: region.maxX + 12, y: region.minY)
            ScrollBar(state: state, onAuto: { _ in }, onAxis: { _ in }, onCancel: {}, onDone: {}).fixedSize()
                .frame(width: region.width).offset(x: region.minX, y: region.maxY + 2)
        }
        .frame(width: 1440, height: 900)
    }
}

/// Estados da tela 13 que esta onda usa: OCR sem texto, rolagem com falha, texto copiado.
struct StatesScene: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ToastView(text: "Nenhum texto encontrado nesta área", symbol: "info.circle.fill", style: .info)
            ToastView(text: "Algumas partes não alinharam", symbol: "exclamationmark.triangle.fill", style: .warning, actionTitle: "Tentar de novo")
            ToastView(text: "Texto copiado · 12 linhas", symbol: "text.viewfinder")
            HStack(spacing: 0) {
                QuickAccessCard(image: NSImage(cgImage: FakeDesktop.windowShot(), size: .zero), url: URL(fileURLWithPath: "/tmp/x.mp4"),
                                state: { let st = QuickAccessController.CardState(); st.hovering = true; return st }(), badge: "MP4 · 0:12")
                QuickAccessCard(image: NSImage(cgImage: FakeDesktop.windowShot(), size: .zero), url: URL(fileURLWithPath: "/tmp/x.mp4"),
                                state: QuickAccessController.CardState(), badge: "MP4 · 0:12")
            }
        }
        .padding(20)
        .frame(width: 760, height: 460, alignment: .topLeading)
        .background(DS.Background.canvas)
    }
}

private struct Representable<V: NSView>: NSViewRepresentable {
    let make: () -> V
    init(_ make: @escaping () -> V) { self.make = make }
    func makeNSView(context: Context) -> V { make() }
    func updateNSView(_ v: V, context: Context) {}
}

/// Tela 08 para o snapshot: área gravando (contorno vermelho), barra de controles e fontes, contagem.
struct RecordingScene: View {
    var body: some View {
        let st = RecState()
        st.phase = .recording; st.elapsed = 134; st.mic = true; st.system = true; st.dnd = true; st.level = 0.5
        st.camera = true; st.clicks = true; st.keys = true
        let keys = KeystrokeHUD.Model(); keys.caps = ["⌘", "⇧", "K"]; keys.visible = true
        let region = CGRect(x: 160, y: 150, width: 860, height: 620)
        let c = RecordingController(capture: CaptureService(prefs: Preferences(defaults: UserDefaults(suiteName: "app.shotport.snapshots.prefs")!)),
                                    prefs: Preferences(defaults: UserDefaults(suiteName: "app.shotport.snapshots.prefs")!))
        return ZStack(alignment: .topLeading) {
            Image(nsImage: NSImage(cgImage: FakeDesktop.image(), size: CGSize(width: 1440, height: 900))).resizable()
            RecFrame(hole: CGRect(x: region.minX, y: 900 - region.maxY, width: region.width, height: region.height))
            // Anel de clique (meio da animação), câmera no canto e teclas embaixo (tela 08 itens 5–7).
            Circle().fill(DS.accent.opacity(0.22)).overlay(Circle().strokeBorder(DS.accent, lineWidth: 3))
                .frame(width: 44, height: 44).offset(x: region.minX + 300, y: region.minY + 330)
            Circle().fill(LinearGradient(colors: [Color(hex: 0x6B7280), Color(hex: 0x1F2937)], startPoint: .top, endPoint: .bottom))
                .overlay(Image(systemName: "person.fill").font(.system(size: 70)).foregroundStyle(.white.opacity(0.75)).offset(y: 14).clipShape(Circle()))
                .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 3))
                .frame(width: 168, height: 168).offset(x: region.maxX - 20 - 168, y: region.maxY - 20 - 168)
            KeystrokeView(model: keys).frame(width: 420, height: 64).offset(x: region.midX - 210, y: region.maxY - 24 - 64)
            RecordControls(state: st, controller: c).fixedSize()
                .frame(width: region.width).offset(x: region.minX, y: region.maxY + 2)
            Countdown.CountdownView(model: .init(3), caption: "Antes de gravar · Esc cancela").frame(width: 220, height: 170)
                .offset(x: region.maxX + 40, y: region.minY)
            HStack(spacing: 4) {
                Text("●").font(.system(size: 11)).foregroundStyle(.red)
                Text("02:14").font(.system(size: 12, weight: .medium).monospacedDigit())
            }
            .padding(.horizontal, 8).frame(height: 24).background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            .offset(x: 1150, y: 0)
        }
        .frame(width: 1440, height: 900)
    }
}

private struct RecFrame: NSViewRepresentable {
    let hole: CGRect
    func makeNSView(context: Context) -> RecordFrameView { RecordFrameView(hole: hole) }
    func updateNSView(_ v: RecordFrameView, context: Context) {}
}

import Recording
import Studio

extension FakeDesktop {
    /// Studio com uma gravação de mentira de 42 s: 4 zooms (1 manual), um corte e a onda do áudio.
    @MainActor
    static func studio() -> (StudioModel, CGImage?) {
        let shot = windowShot()
        let size = CGSize(width: 1920, height: 1080)
        var tel = RecordingTelemetry(size: size)
        for (t, x, y) in [(3.6, 900.0, 600.0), (12.6, 1100.0, 500.0), (33.6, 700.0, 400.0)] {
            tel.clicks.append(.init(t: t, x: x, y: y, button: .left))
            tel.cursor.append(.init(t: t - 0.5, x: x, y: y))
        }
        var p = StudioProject(videoPath: "/tmp/shotport-fake.mp4", duration: 42, size: size, fps: 60)
        p.regenerateAutoZoom(tel)
        p.addZoom(at: 24)
        p.split(at: 20); p.split(at: 24)
        p.toggleCut(p.pieces[1])
        let m = StudioModel(project: p, telemetry: tel, projectURL: FileManager.default.temporaryDirectory.appendingPathComponent("snap.shotport"))
        m.time = 14.2
        m.selectedZoom = m.project.zooms.first { $0.start < 14.2 && 14.2 < $0.end }?.id
        m.waveform = (0..<600).map { i in Float(0.25 + 0.6 * abs(sin(Double(i) * 0.21) * cos(Double(i) * 0.047))) }
        let src = CIImage(cgImage: shot).transformed(by: CGAffineTransform(scaleX: 1920 / CGFloat(shot.width), y: 1080 / CGFloat(shot.height)))
        let scene = StudioScene(project: m.project, telemetry: tel)
        let img = scene.render(source: src, at: 14.2)
        let still = CIContext().createCGImage(img, from: CGRect(origin: .zero, size: m.project.canvasSize))
        return (m, still)
    }
}

/// Tela 14: a área traduzida sobre a mesa falsa, com a barra embaixo. Sem a Translation (o snapshot
/// não baixa idiomas): os blocos do Vision são redesenhados com textos fixos, para conferir o layout.
struct TranslateScene: View {
    var body: some View {
        let region = CGRect(x: 300, y: 250, width: 660, height: 330)
        let desk = FakeDesktop.image()
        let crop = desk.cropping(to: CGRect(x: region.minX * 2, y: region.minY * 2, width: region.width * 2, height: region.height * 2))!
        let state = TranslateState()
        let blocks = TranslationLayout.blocksSync(in: crop)
        let texts = blocks.map { "[pt] " + $0.text }
        state.original = crop; state.scale = 2; state.blocks = blocks; state.texts = texts
        state.translated = TranslationLayout.render(crop, blocks: blocks, translations: texts)
        state.source = Locale.Language(identifier: "en"); state.target = Locale.Language(identifier: "pt"); state.phase = .done
        return ZStack(alignment: .topLeading) {
            Image(nsImage: NSImage(cgImage: desk, size: CGSize(width: 1440, height: 900))).resizable()
            Representable { ClickDimView(hole: CGRect(x: region.minX, y: 900 - region.maxY, width: region.width, height: region.height)) }
            TranslateArea(state: state, onResult: { _ in }).frame(width: region.width, height: region.height).offset(x: region.minX, y: region.minY)
            TranslateBar(state: state, onTarget: { _ in }, onPin: {}, onCopy: {}).fixedSize()
                .frame(width: region.width).offset(x: region.minX, y: region.maxY + 2)
        }
        .frame(width: 1440, height: 900)
    }
}

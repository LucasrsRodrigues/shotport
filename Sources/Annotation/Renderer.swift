import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// Desenha imagem + anotações + fundo. O mesmo código serve a tela do editor (com zoom) e a
/// exportação (pixels da imagem), então o que se vê é o que sai.
public final class Renderer: @unchecked Sendable {
    public struct Layout: Equatable, Sendable {
        /// Tamanho final em pixels.
        public var output: CGSize
        /// Onde o conteúdo (imagem recortada) fica dentro da saída.
        public var content: CGRect
        /// Parte da imagem original usada (recorte).
        public var crop: CGRect
    }

    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var effectCache: [String: CGImage] = [:]
    private let lock = NSLock()

    public init() {}

    // MARK: Layout

    public static func layout(imageSize: CGSize, markup: Markup, opaqueBounds: CGRect? = nil) -> Layout {
        let full = CGRect(origin: .zero, size: imageSize)
        let crop = (markup.crop?.intersection(full)).flatMap { $0.isEmpty ? nil : $0.integral } ?? full
        guard let bg = markup.background else {
            return Layout(output: crop.size, content: CGRect(origin: .zero, size: crop.size), crop: crop)
        }
        let pad = bg.padding * markup.scale
        // Equilíbrio automático: centraliza a parte opaca (sem a sombra/margem transparente).
        var visual = CGRect(origin: .zero, size: crop.size)
        if bg.balance, let o = opaqueBounds?.offsetBy(dx: -crop.minX, dy: -crop.minY).intersection(visual), !o.isEmpty { visual = o }
        var out = CGSize(width: visual.width + pad * 2, height: visual.height + pad * 2)
        if let r = bg.aspect.ratio {
            if out.width / out.height < r { out.width = out.height * r } else { out.height = out.width / r }
        }
        out = CGSize(width: out.width.rounded(), height: out.height.rounded())
        let freeX = out.width - visual.width - pad * 2, freeY = out.height - visual.height - pad * 2
        let vx = pad + freeX * CGFloat(bg.alignX) / 2, vy = pad + freeY * CGFloat(bg.alignY) / 2
        let content = CGRect(x: (vx - visual.minX).rounded(), y: (vy - visual.minY).rounded(), width: crop.width, height: crop.height)
        return Layout(output: out, content: content, crop: crop)
    }

    /// Retângulo opaco (alfa > 10%) da imagem, para o equilíbrio automático. Nil se toda opaca.
    public static func opaqueBounds(_ image: CGImage) -> CGRect? {
        guard image.alphaInfo != .none, image.alphaInfo != .noneSkipFirst, image.alphaInfo != .noneSkipLast else { return nil }
        let w = max(1, image.width / 4), h = max(1, image.height / 4)
        var data = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where data[y * w + x] > 25 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        guard maxX >= 0 else { return nil }
        let k = CGFloat(image.width) / CGFloat(w)
        // O buffer alphaOnly vem com a linha 0 em cima (como a imagem).
        let r = CGRect(x: CGFloat(minX) * k, y: CGFloat(minY) * k, width: CGFloat(maxX - minX + 1) * k, height: CGFloat(maxY - minY + 1) * k)
        return r.width >= CGFloat(image.width) - k * 2 && r.height >= CGFloat(image.height) - k * 2 ? nil : r
    }

    // MARK: Exportar

    public func render(image: CGImage, markup: Markup) -> CGImage? {
        let lay = Self.layout(imageSize: CGSize(width: image.width, height: image.height), markup: markup, opaqueBounds: Self.opaqueBounds(image))
        let w = Int(lay.output.width), h = Int(lay.output.height)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        draw(image: image, markup: markup, layout: lay, in: ctx)
        return ctx.makeImage()
    }

    // MARK: Desenho (contexto já com y para baixo, em pixels de saída)

    public func draw(image: CGImage, markup: Markup, layout lay: Layout, in ctx: CGContext, hiding: Set<UUID> = [], showCrop: Bool = false) {
        // Nada sai da página (gradiente desenha no clip inteiro).
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: CGRect(origin: .zero, size: lay.output))
        if let bg = markup.background { drawBackground(bg, layout: lay, scale: markup.scale, in: ctx) }
        ctx.saveGState()
        if let bg = markup.background, bg.corner > 0 {
            ctx.addPath(CGPath(roundedRect: lay.content, cornerWidth: bg.corner * markup.scale, cornerHeight: bg.corner * markup.scale, transform: nil))
            ctx.clip()
        } else {
            ctx.clip(to: lay.content)
        }
        // Daqui em diante: coordenadas da imagem original.
        ctx.translateBy(x: lay.content.minX - lay.crop.minX, y: lay.content.minY - lay.crop.minY)
        Self.drawImage(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), ctx: ctx)
        let visible = markup.annotations.filter { !hiding.contains($0.id) }
        for a in visible where a.kind == .pixelate || a.kind == .blur { drawEffect(a, image: image, ctx: ctx) }
        let spots = visible.filter { $0.kind == .spotlight }
        if !spots.isEmpty {
            let p = CGMutablePath()
            p.addRect(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            for s in spots { p.addRoundedRect(in: s.rect, cornerWidth: 8, cornerHeight: 8) }
            ctx.addPath(p)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
            ctx.fillPath(using: .evenOdd)
        }
        for a in visible where !a.isEffect { Self.drawShape(a, in: ctx) }
        ctx.restoreGState()
    }

    private func drawBackground(_ bg: Background, layout lay: Layout, scale: Double, in ctx: CGContext) {
        let all = CGRect(origin: .zero, size: lay.output)
        switch bg.fill {
        case .solid(let c): ctx.setFillColor(c.cg); ctx.fill(all)
        case .gradient(let cs):
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cs.map(\.cg) as CFArray, locations: nil)!
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: all.maxX, y: all.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        case .transparent: break
        }
        guard bg.shadow > 0 else { return }
        // Sombra parecida com a do macOS: raio 40, y 18 (o contexto está invertido, daí o sinal).
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18 * scale), blur: 40 * scale, color: CGColor(gray: 0, alpha: bg.shadow))
        ctx.addPath(CGPath(roundedRect: lay.content, cornerWidth: bg.corner * scale, cornerHeight: bg.corner * scale, transform: nil))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// Desenha uma CGImage num contexto com y para baixo (sem ficar de cabeça para baixo).
    static func drawImage(_ img: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    // MARK: Pixelar e desfocar (CIPixellate 12 / CIGaussianBlur 20 / cor média)

    private func drawEffect(_ a: Annotation, image: CGImage, ctx: CGContext) {
        let r = a.rect.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
        guard r.width >= 2, r.height >= 2 else { return }
        let key = "\(a.kind.rawValue)|\(a.safe)|\(r.debugDescription)|\(ObjectIdentifier(image as AnyObject).hashValue)"
        lock.lock(); let cached = effectCache[key]; lock.unlock()
        let out: CGImage?
        if let cached { out = cached } else {
            out = effect(a, rect: r, image: image)
            lock.lock()
            if effectCache.count > 64 { effectCache.removeAll() }
            effectCache[key] = out
            lock.unlock()
        }
        if let out { Self.drawImage(out, in: r, ctx: ctx) }
    }

    private func effect(_ a: Annotation, rect r: CGRect, image: CGImage) -> CGImage? {
        guard let cut = image.cropping(to: r) else { return nil }
        let input = CIImage(cgImage: cut)
        let extent = input.extent
        var result: CIImage?
        if a.kind == .pixelate {
            let scale = max(8, min(r.width, r.height) / 6 > 12 ? 12 : min(r.width, r.height) / 3)
            result = input.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: scale, kCIInputCenterKey: CIVector(x: 0, y: 0)]).cropped(to: extent)
        } else if a.safe {
            let avg = input.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: extent)])
            result = avg.clampedToExtent().cropped(to: extent)
        } else {
            result = input.clampedToExtent().applyingGaussianBlur(sigma: 20).cropped(to: extent)
        }
        return result.flatMap { ci.createCGImage($0, from: extent) }
    }

    // MARK: Formas

    public static func drawShape(_ a: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if a.shadow && a.kind != .highlighter {
            ctx.setShadow(offset: CGSize(width: 0, height: -max(1.5, a.width * 0.4)), blur: max(3, a.width * 1.2), color: CGColor(gray: 0, alpha: 0.35))
        }
        let c = a.color.cg
        ctx.setStrokeColor(c)
        ctx.setFillColor(c)
        ctx.setLineWidth(a.width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch a.kind {
        case .rect:
            let r = a.rect
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: min(a.width, r.width / 2), cornerHeight: min(a.width, r.height / 2), transform: nil))
            ctx.strokePath()
        case .ellipse:
            ctx.strokeEllipse(in: a.rect)
        case .line:
            ctx.strokeLineSegments(between: [a.start, a.end])
        case .arrow:
            drawArrow(a, ctx: ctx)
        case .pen:
            ctx.addPath(smoothPath(a.points)); ctx.strokePath()
        case .highlighter:
            ctx.setBlendMode(.multiply)
            ctx.setStrokeColor(a.color.with(alpha: 0.45).cg)
            ctx.setLineWidth(a.width * 4)
            ctx.setLineCap(.square)
            ctx.addPath(smoothPath(a.points)); ctx.strokePath()
        case .counter:
            let r = a.counterRadius
            ctx.fillEllipse(in: CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2))
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(max(1.5, r * 0.12))
            ctx.strokeEllipse(in: CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2).insetBy(dx: r * 0.06, dy: r * 0.06))
            drawText("\(a.number)", font: CTFontCreateUIFontForLanguage(.emphasizedSystem, r * 1.15, nil)!, color: a.color.contrasting.cg,
                     center: a.start, ctx: ctx)
        case .text:
            drawTextBox(a, ctx: ctx)
        case .pixelate, .blur, .spotlight:
            break
        }
    }

    static func smoothPath(_ pts: [CGPoint]) -> CGPath {
        let p = CGMutablePath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count < 3 { pts.dropFirst().forEach { p.addLine(to: $0) }; if pts.count == 1 { p.addLine(to: first) }; return p }
        for i in 1..<pts.count - 1 {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            p.addQuadCurve(to: mid, control: pts[i])
        }
        p.addLine(to: pts[pts.count - 1])
        return p
    }

    static func drawArrow(_ a: Annotation, ctx: CGContext) {
        let head = max(14, a.width * 3.6)
        let ctrl = a.curveControl
        // Direção da ponta: da tangente no fim (curva) ou da reta.
        let from = ctrl ?? a.start
        let ang = atan2(a.end.y - from.y, a.end.x - from.x)
        let back = CGPoint(x: a.end.x - cos(ang) * head * 0.8, y: a.end.y - sin(ang) * head * 0.8)
        let startAng = atan2(a.start.y - (ctrl ?? a.end).y, a.start.x - (ctrl ?? a.end).x)
        let shaftStart = a.arrowStyle == .double ? CGPoint(x: a.start.x - cos(startAng) * head * 0.8, y: a.start.y - sin(startAng) * head * 0.8) : a.start
        let shaftEnd = a.arrowStyle == .open ? a.end : back
        let path = CGMutablePath()
        path.move(to: shaftStart)
        if let ctrl { path.addQuadCurve(to: shaftEnd, control: ctrl) } else { path.addLine(to: shaftEnd) }
        ctx.addPath(path)
        ctx.strokePath()
        func headAt(_ tip: CGPoint, _ angle: CGFloat) {
            let spread: CGFloat = .pi / 7
            let p1 = CGPoint(x: tip.x - cos(angle - spread) * head, y: tip.y - sin(angle - spread) * head)
            let p2 = CGPoint(x: tip.x - cos(angle + spread) * head, y: tip.y - sin(angle + spread) * head)
            if a.arrowStyle == .open {
                ctx.strokeLineSegments(between: [p1, tip, tip, p2])
            } else {
                ctx.move(to: tip); ctx.addLine(to: p1); ctx.addLine(to: p2); ctx.closePath()
                ctx.setLineWidth(max(1, a.width * 0.5))
                ctx.drawPath(using: .fillStroke)
                ctx.setLineWidth(a.width)
            }
        }
        headAt(a.end, ang)
        if a.arrowStyle == .double { headAt(a.start, startAng) }
    }

    // MARK: Texto

    static func font(for a: Annotation) -> CTFont {
        a.textStyle == .mono
            ? CTFontCreateWithName("Menlo-Bold" as CFString, a.fontSize, nil)
            : CTFontCreateUIFontForLanguage(.emphasizedSystem, a.fontSize, nil)!
    }

    /// Caixa do texto (com o fundo da pílula) a partir de `start` (canto superior esquerdo).
    public static func textBox(_ a: Annotation) -> CGRect {
        let s = measure(a.text.isEmpty ? " " : a.text, font: font(for: a))
        let pad = padding(a)
        return CGRect(x: a.start.x, y: a.start.y, width: s.width + pad.width * 2, height: s.height + pad.height * 2)
    }

    public static func textPadding(_ a: Annotation) -> CGSize { padding(a) }

    static func padding(_ a: Annotation) -> CGSize {
        switch a.textStyle {
        case .solid, .light, .bubble, .mono: CGSize(width: a.fontSize * 0.45, height: a.fontSize * 0.25)
        default: CGSize(width: 2, height: 1)
        }
    }

    static func measure(_ s: String, font: CTFont) -> CGSize {
        let fs = CTFramesetterCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): font]))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRange(), nil, CGSize(width: 10_000, height: 10_000), nil)
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    static func drawTextBox(_ a: Annotation, ctx: CGContext) {
        let box = textBox(a)
        let pad = padding(a)
        var textColor = a.color
        var strokeWidth: Double = 0
        var strokeColor = RGBA(0xFFFFFF)
        let radius = min(box.height / 2, a.fontSize * 0.35)
        switch a.textStyle {
        case .solid, .bubble:
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            if a.textStyle == .bubble {
                let tail = a.fontSize * 0.5
                ctx.move(to: CGPoint(x: box.minX + tail, y: box.maxY - 1))
                ctx.addLine(to: CGPoint(x: box.minX + tail * 0.6, y: box.maxY + tail))
                ctx.addLine(to: CGPoint(x: box.minX + tail * 2, y: box.maxY - 1))
                ctx.closePath()
            }
            ctx.fillPath()
            textColor = a.color.contrasting
        case .light:
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.addPath(CGPath(roundedRect: box.insetBy(dx: 1, dy: 1), cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setLineWidth(2); ctx.strokePath()
        case .mono:
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius * 0.6, cornerHeight: radius * 0.6, transform: nil))
            ctx.setFillColor(RGBA(0x1D1D1F).cg); ctx.fillPath()
        case .outline:
            strokeWidth = -max(3, a.fontSize * 0.12) / a.fontSize * 100
            strokeColor = a.color.contrasting == RGBA(0xFFFFFF) ? RGBA(0xFFFFFF) : RGBA(0x1D1D1F)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
        case .shadow:
            ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: a.fontSize * 0.25, color: CGColor(gray: 0, alpha: 0.6))
        case .plain:
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
        }
        if a.textStyle != .shadow { ctx.setShadow(offset: .zero, blur: 0, color: nil) }
        var attrs: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font(for: a),
            .init(kCTForegroundColorAttributeName as String): textColor.cg,
        ]
        if strokeWidth != 0 {
            attrs[.init(kCTStrokeWidthAttributeName as String)] = strokeWidth
            attrs[.init(kCTStrokeColorAttributeName as String)] = strokeColor.cg
        }
        let str = NSAttributedString(string: a.text, attributes: attrs)
        let fs = CTFramesetterCreateWithAttributedString(str)
        let textRect = CGRect(x: box.minX + pad.width, y: box.minY + pad.height, width: box.width - pad.width * 2 + 1, height: box.height - pad.height * 2 + 1)
        // CoreText desenha com y para cima: inverte só dentro da caixa.
        ctx.saveGState()
        ctx.translateBy(x: textRect.minX, y: textRect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        let frame = CTFramesetterCreateFrame(fs, CFRange(), CGPath(rect: CGRect(origin: .zero, size: textRect.size), transform: nil), nil)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    static func drawText(_ s: String, font: CTFont, color: CGColor, center: CGPoint, ctx: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            .init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): color,
        ]))
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.saveGState()
        ctx.translateBy(x: center.x - b.midX, y: center.y + b.midY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

import Annotation
import AppKit
import DesignSystem
import SwiftUI

/// Canvas do editor: desenha com o mesmo `Renderer` da exportação e trata mouse/teclado.
final class CanvasView: NSView, NSTextViewDelegate {
    let model: EditorModel
    private var zoom: CGFloat = 1
    private var origin: CGPoint = .zero

    private enum Gesture {
        case none
        case creating(UUID)
        case moving(UUID, last: CGPoint)
        case handle(UUID, AnnotationHandle)
        case cropNew(start: CGPoint)
        case cropMove(start: CGPoint, rect: CGRect)
        case cropHandle(Int, rect: CGRect)
        case measuring(start: CGPoint)
        case guide(vertical: Bool, index: Int)
    }
    private let rulerWidth: CGFloat = 20
    private static let measureRed = NSColor(srgbRed: 1, green: 0.176, blue: 0.333, alpha: 1)
    private static let guideBlue = NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1)
    private var gesture: Gesture = .none
    private var textView: NSTextView?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        model.redraw = { [weak self] in self?.needsDisplay = true; self?.relayoutText() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    // MARK: Geometria

    private var layout: Renderer.Layout {
        var m = model.markup
        if model.tool == .crop { m.crop = nil }      // recortando: mostra a imagem toda
        return Renderer.layout(imageSize: model.imageSize, markup: m, opaqueBounds: model.opaque)
    }

    private func fit(_ lay: Renderer.Layout) {
        let avail = CGSize(width: max(50, bounds.width - 96), height: max(50, bounds.height - 96))
        // 100% = 1 ponto da captura por ponto da tela.
        let natural = 1 / CGFloat(model.markup.scale)
        zoom = min(natural, avail.width / lay.output.width, avail.height / lay.output.height)
        origin = CGPoint(x: ((bounds.width - lay.output.width * zoom) / 2).rounded(), y: ((bounds.height - lay.output.height * zoom) / 2).rounded())
        let pct = Int((zoom * CGFloat(model.markup.scale) * 100).rounded())
        if pct != model.zoomPercent { DispatchQueue.main.async { self.model.zoomPercent = pct } }
    }

    /// Ponto da vista → pixel da imagem original.
    private func toImage(_ p: CGPoint) -> CGPoint {
        let lay = layout
        return CGPoint(x: (p.x - origin.x) / zoom - lay.content.minX + lay.crop.minX, y: (p.y - origin.y) / zoom - lay.content.minY + lay.crop.minY)
    }

    private func toView(_ p: CGPoint) -> CGPoint {
        let lay = layout
        return CGPoint(x: (p.x - lay.crop.minX + lay.content.minX) * zoom + origin.x, y: (p.y - lay.crop.minY + lay.content.minY) * zoom + origin.y)
    }

    private func toView(_ r: CGRect) -> CGRect {
        let a = toView(r.origin)
        return CGRect(x: a.x, y: a.y, width: r.width * zoom, height: r.height * zoom)
    }

    private var tolerance: CGFloat { 6 / zoom }

    // MARK: Desenho

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let lay = layout
        fit(lay)
        let out = CGRect(x: origin.x, y: origin.y, width: lay.output.width * zoom, height: lay.output.height * zoom)
        // Moldura da página (sombra leve) e xadrez se houver transparência.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 12, color: CGColor(gray: 0, alpha: 0.18))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        if model.markup.background == nil && model.opaque == nil { ctx.fill(out) }
        ctx.restoreGState()
        if model.markup.background.map({ if case .transparent = $0.fill { true } else { false } }) == true || model.opaque != nil {
            drawChecker(out, ctx: ctx)
        }
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.interpolationQuality = .high
        var m = model.markup
        if model.tool == .crop { m.crop = nil }
        model.renderer.draw(image: model.image, markup: m, layout: lay, in: ctx)
        ctx.restoreGState()

        if model.tool == .crop, let c = model.cropDraft { drawCrop(toView(c), in: ctx, full: toView(CGRect(origin: .zero, size: model.imageSize))) }
        if let a = model.selected, model.editingTextID != a.id { drawSelection(a, ctx: ctx) }
        drawGuides(ctx)
        if let m = model.measure { drawMeasure(m, ctx: ctx) }
        if model.tool == .measure, let c = model.cursor { drawLoupe(c, ctx: ctx) }
        if model.showRulers { drawRulers(ctx) }
    }

    // MARK: Medidas (tela 16): réguas, guias, caixa medida, distâncias com ⌥ e lupa

    private func pill(_ text: String, center: CGPoint, color: NSColor, ctx: CGContext) {
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.white])
        let size = s.size()
        let box = CGRect(x: center.x - size.width / 2 - 5, y: center.y - size.height / 2 - 2, width: size.width + 10, height: size.height + 4).integral
        color.setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        s.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2))
    }

    private func drawGuides(_ ctx: CGContext) {
        guard !model.guidesX.isEmpty || !model.guidesY.isEmpty else { return }
        ctx.saveGState()
        ctx.setStrokeColor(Self.guideBlue.cgColor); ctx.setLineWidth(1)
        for x in model.guidesX { let v = toView(CGPoint(x: x, y: 0)).x.rounded() + 0.5; ctx.move(to: CGPoint(x: v, y: 0)); ctx.addLine(to: CGPoint(x: v, y: bounds.height)) }
        for y in model.guidesY { let v = toView(CGPoint(x: 0, y: y)).y.rounded() + 0.5; ctx.move(to: CGPoint(x: 0, y: v)); ctx.addLine(to: CGPoint(x: bounds.width, y: v)) }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawMeasure(_ m: CGRect, ctx: CGContext) {
        let r = toView(m)
        ctx.saveGState()
        ctx.setFillColor(Self.measureRed.withAlphaComponent(0.08).cgColor); ctx.fill(r)
        ctx.setStrokeColor(Self.measureRed.cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [4, 3])
        if m.width == 0 || m.height == 0 { ctx.move(to: r.origin); ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); ctx.strokePath() }
        else { ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5)) }
        ctx.restoreGState()
        let label = m.width == 0 || m.height == 0 ? model.measureText(max(m.width, m.height))
            : "\(Measure.format(m.width, unit: model.measureUnit, scale: model.markup.scale)) × \(model.measureText(m.height))"
        pill(label, center: CGPoint(x: r.midX, y: r.maxY + 14), color: Self.measureRed, ctx: ctx)
        guard model.optionHeld, let d = model.distances else { return }
        // ⌥: linhas até a borda da imagem (ou guia) com o valor no meio.
        let segs: [(CGPoint, CGPoint, CGFloat)] = [
            (CGPoint(x: m.minX - d.left, y: m.midY), CGPoint(x: m.minX, y: m.midY), d.left),
            (CGPoint(x: m.maxX, y: m.midY), CGPoint(x: m.maxX + d.right, y: m.midY), d.right),
            (CGPoint(x: m.midX, y: m.minY - d.top), CGPoint(x: m.midX, y: m.minY), d.top),
            (CGPoint(x: m.midX, y: m.maxY), CGPoint(x: m.midX, y: m.maxY + d.bottom), d.bottom),
        ]
        ctx.saveGState()
        ctx.setStrokeColor(Self.measureRed.cgColor); ctx.setLineWidth(1)
        for (a, b, v) in segs where v > 0 {
            let va = toView(a), vb = toView(b)
            ctx.move(to: va); ctx.addLine(to: vb); ctx.strokePath()
            pill(Measure.format(v, unit: model.measureUnit, scale: model.markup.scale), center: CGPoint(x: (va.x + vb.x) / 2, y: (va.y + vb.y) / 2), color: Self.measureRed, ctx: ctx)
        }
        ctx.restoreGState()
    }

    /// Lupa 8× com grade de pixels, coordenada e hex; C copia a cor.
    private func drawLoupe(_ p: CGPoint, ctx: CGContext) {
        guard let rgb = model.color(at: p) else { return }
        let n = 15, cell: CGFloat = 8, d = CGFloat(n) * cell
        let v = toView(p)
        var o = CGPoint(x: v.x + 24, y: v.y + 24)
        if o.x + d > bounds.maxX - 8 { o.x = v.x - 24 - d }
        if o.y + d + 26 > bounds.maxY - 8 { o.y = v.y - 24 - d - 26 }
        let circle = CGRect(origin: o, size: CGSize(width: d, height: d))
        let px = Int(p.x.rounded(.down)), py = Int(p.y.rounded(.down))
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 14, color: CGColor(gray: 0, alpha: 0.3))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillEllipse(in: circle)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addEllipse(in: circle); ctx.clip()
        if let crop = model.image.cropping(to: CGRect(x: px - n / 2, y: py - n / 2, width: n, height: n)) {
            // A área pode sair da imagem perto das bordas: posiciona o recorte pelo canto que existe.
            let x0 = max(0, px - n / 2), y0 = max(0, py - n / 2)
            let dst = CGRect(x: o.x + CGFloat(x0 - (px - n / 2)) * cell, y: o.y + CGFloat(y0 - (py - n / 2)) * cell,
                             width: CGFloat(crop.width) * cell, height: CGFloat(crop.height) * cell)
            ctx.interpolationQuality = .none
            ctx.saveGState(); ctx.translateBy(x: dst.minX, y: dst.maxY); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(crop, in: CGRect(origin: .zero, size: dst.size)); ctx.restoreGState()
        }
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.08)); ctx.setLineWidth(0.5)
        for i in 1..<n {
            let k = CGFloat(i) * cell
            ctx.move(to: CGPoint(x: o.x + k, y: o.y)); ctx.addLine(to: CGPoint(x: o.x + k, y: o.y + d))
            ctx.move(to: CGPoint(x: o.x, y: o.y + k)); ctx.addLine(to: CGPoint(x: o.x + d, y: o.y + k))
        }
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(1.5)
        ctx.stroke(CGRect(x: o.x + CGFloat(n / 2) * cell, y: o.y + CGFloat(n / 2) * cell, width: cell, height: cell))
        ctx.restoreGState()
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(3); ctx.strokeEllipse(in: circle.insetBy(dx: 1.5, dy: 1.5))
        let hex = Measure.hex(r: rgb.0, g: rgb.1, b: rgb.2)
        pill("\(px), \(py)  ·  \(hex)  ·  C copia", center: CGPoint(x: circle.midX, y: circle.maxY + 14), color: NSColor(white: 0.11, alpha: 0.92), ctx: ctx)
    }

    private func drawRulers(_ ctx: CGContext) {
        let w = rulerWidth
        DS.Background.sidebar.nsColor.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: w).fill()
        CGRect(x: 0, y: 0, width: w, height: bounds.height).fill()
        DS.separator.nsColor.setFill()
        CGRect(x: 0, y: w - 1, width: bounds.width, height: 1).fill()
        CGRect(x: w - 1, y: 0, width: 1, height: bounds.height).fill()
        let step = Measure.rulerStep(zoom: zoom)
        let minor = step * zoom / 5 >= 6 ? step / 5 : step
        let tick = NSColor.tertiaryLabelColor, text = NSColor.secondaryLabelColor
        let font = NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular)
        func ticks(horizontal: Bool) {
            let a = toImage(CGPoint(x: w, y: w)), b = toImage(CGPoint(x: bounds.width, y: bounds.height))
            let lo = horizontal ? a.x : a.y, hi = horizontal ? b.x : b.y
            var v = (lo / minor).rounded(.down) * minor
            while v <= hi {
                let major = v.truncatingRemainder(dividingBy: step) == 0
                let pos = horizontal ? toView(CGPoint(x: v, y: 0)).x : toView(CGPoint(x: 0, y: v)).y
                if pos >= w {
                    let len: CGFloat = major ? 10 : 4
                    tick.setFill()
                    (horizontal ? CGRect(x: pos.rounded(), y: w - len, width: 1, height: len) : CGRect(x: w - len, y: pos.rounded(), width: len, height: 1)).fill()
                    if major {
                        let s = NSAttributedString(string: Measure.format(v, unit: model.measureUnit, scale: model.markup.scale), attributes: [.font: font, .foregroundColor: text])
                        if horizontal { s.draw(at: CGPoint(x: pos + 3, y: 1)) }
                        else {
                            ctx.saveGState(); ctx.translateBy(x: 1, y: pos - 3); ctx.rotate(by: -.pi / 2)
                            s.draw(at: .zero); ctx.restoreGState()
                        }
                    }
                }
                v += minor
            }
        }
        ticks(horizontal: true)
        ticks(horizontal: false)
    }

    private func drawChecker(_ r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(r)
        ctx.setFillColor(CGColor(gray: 0.9, alpha: 1))
        let s: CGFloat = 8
        var y = r.minY, row = 0
        while y < r.maxY {
            var x = r.minX + (row % 2 == 0 ? 0 : s)
            while x < r.maxX { ctx.fill(CGRect(x: x, y: y, width: s, height: s)); x += s * 2 }
            y += s; row += 1
        }
        ctx.restoreGState()
    }

    private func drawSelection(_ a: Annotation, ctx: CGContext) {
        let accent = DS.accent.nsColor.cgColor
        let box = toView(a.bounds).insetBy(dx: -4, dy: -4)
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        if a.handles.isEmpty || a.kind == .pen || a.kind == .highlighter { ctx.stroke(box) }
        ctx.setLineDash(phase: 0, lengths: [])
        for (_, p) in a.handles {
            let v = toView(p)
            let r = CGRect(x: v.x - 5, y: v.y - 5, width: 10, height: 10)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillEllipse(in: r)
            ctx.setStrokeColor(accent); ctx.setLineWidth(2); ctx.strokeEllipse(in: r)
        }
        ctx.restoreGState()
    }

    private func drawCrop(_ c: CGRect, in ctx: CGContext, full: CGRect) {
        let p = CGMutablePath()
        p.addRect(full); p.addRect(c)
        ctx.addPath(p)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(1); ctx.stroke(c.insetBy(dx: -0.5, dy: -0.5))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.4))
        for i in 1...2 {
            let x = c.minX + c.width * CGFloat(i) / 3, y = c.minY + c.height * CGFloat(i) / 3
            ctx.strokeLineSegments(between: [CGPoint(x: x, y: c.minY), CGPoint(x: x, y: c.maxY), CGPoint(x: c.minX, y: y), CGPoint(x: c.maxX, y: y)])
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        for q in [CGPoint(x: c.minX, y: c.minY), CGPoint(x: c.maxX, y: c.minY), CGPoint(x: c.maxX, y: c.maxY), CGPoint(x: c.minX, y: c.maxY)] {
            ctx.fill(CGRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8))
        }
        let sz = "\(Int(model.cropDraft?.width ?? 0)) × \(Int(model.cropDraft?.height ?? 0)) px  ·  ↩ aplica, Esc cancela"
        let s = NSAttributedString(string: sz, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
        let box = CGRect(x: c.minX, y: max(4, c.minY - 26), width: s.size().width + 14, height: 22)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        s.draw(at: CGPoint(x: box.minX + 7, y: box.minY + 4))
    }

    // MARK: Cursor

    override func cursorUpdate(with event: NSEvent) { updateCursor(convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) {
        let v = convert(event.locationInWindow, from: nil)
        if model.tool == .measure { model.cursor = toImage(v); needsDisplay = true }
        updateCursor(v)
    }
    override func mouseExited(with event: NSEvent) {
        if model.cursor != nil { model.cursor = nil; needsDisplay = true }
    }
    override func flagsChanged(with event: NSEvent) {
        model.optionHeld = event.modifierFlags.contains(.option)
        super.flagsChanged(with: event)
    }

    /// Guia sob o ponto da vista (4 pt de tolerância): (vertical?, índice).
    private func guideHit(_ v: CGPoint) -> (Bool, Int)? {
        if let i = model.guidesX.firstIndex(where: { abs(toView(CGPoint(x: $0, y: 0)).x - v.x) <= 4 }) { return (true, i) }
        if let i = model.guidesY.firstIndex(where: { abs(toView(CGPoint(x: 0, y: $0)).y - v.y) <= 4 }) { return (false, i) }
        return nil
    }

    private func updateCursor(_ v: CGPoint) {
        if model.showRulers, v.x < rulerWidth || v.y < rulerWidth { NSCursor.arrow.set(); return }
        if model.showRulers, let (vertical, _) = guideHit(v) { (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set(); return }
        if model.tool == .measure { NSCursor.crosshair.set(); return }
        let p = toImage(v)
        if let a = model.selected, a.handles.contains(where: { hypot($0.1.x - p.x, $0.1.y - p.y) <= tolerance + 2 }) { NSCursor.pointingHand.set(); return }
        if let hit = model.markup.hit(p, tol: tolerance), model.tool == .select || hit.id == model.selectedID { NSCursor.openHand.set(); return }
        if model.tool == .select { NSCursor.arrow.set(); return }
        if model.tool == .text { NSCursor.iBeam.set() } else if model.tool == .background { NSCursor.arrow.set() } else { NSCursor.crosshair.set() }
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        if textView != nil { endEditing() }
        let v = convert(e.locationInWindow, from: nil)
        let p = toImage(v)

        // Réguas: arrastar delas cria uma guia; arrastar uma guia a move.
        if model.showRulers {
            if v.y < rulerWidth, v.x >= rulerWidth { model.guidesY.append(p.y.rounded()); gesture = .guide(vertical: false, index: model.guidesY.count - 1); return }
            if v.x < rulerWidth, v.y >= rulerWidth { model.guidesX.append(p.x.rounded()); gesture = .guide(vertical: true, index: model.guidesX.count - 1); return }
            if let (vertical, i) = guideHit(v) { gesture = .guide(vertical: vertical, index: i); return }
        }
        if model.tool == .measure {
            let q = CGPoint(x: min(max(p.x, 0), model.imageSize.width), y: min(max(p.y, 0), model.imageSize.height))
            gesture = .measuring(start: q)
            model.measure = Measure.rect(from: q, to: q, straight: false)
            return
        }

        if model.tool == .crop {
            guard let c = model.cropDraft else { gesture = .cropNew(start: p); return }
            let corners = [CGPoint(x: c.minX, y: c.minY), CGPoint(x: c.maxX, y: c.minY), CGPoint(x: c.maxX, y: c.maxY), CGPoint(x: c.minX, y: c.maxY)]
            if let i = corners.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= tolerance * 2 }) { gesture = .cropHandle(i, rect: c) }
            else if c.contains(p) { if e.clickCount == 2 { model.applyCrop(); return }; gesture = .cropMove(start: p, rect: c) }
            else { gesture = .cropNew(start: p) }
            return
        }

        // Alça do objeto selecionado.
        if let a = model.selected, let h = a.handles.first(where: { hypot($0.1.x - p.x, $0.1.y - p.y) <= tolerance + 2 }) {
            model.checkpoint()
            gesture = .handle(a.id, h.0)
            return
        }
        // Seleção pega qualquer objeto; as outras ferramentas só movem o que já está selecionado
        // (assim dá para desenhar uma seta por cima de outra). Duplo clique num texto edita.
        if let hit = model.markup.hit(p, tol: tolerance), model.tool == .select || hit.id == model.selectedID || (e.clickCount == 2 && hit.kind == .text) {
            model.selectedID = hit.id
            if e.clickCount == 2, hit.kind == .text { beginEditing(hit.id); return }
            model.checkpoint()
            gesture = .moving(hit.id, last: p)
            NSCursor.closedHand.set()
            return
        }
        guard let kind = model.tool.kind else { model.selectedID = nil; return }

        var a = model.newAnnotation(kind)
        a.start = p; a.end = p
        if kind == .pen || kind == .highlighter { a.points = [p] }
        model.checkpoint()
        model.markup.annotations.append(a)
        model.selectedID = a.id
        switch kind {
        case .counter: gesture = .none
        case .text: gesture = .none; beginEditing(a.id)
        default: gesture = .creating(a.id)
        }
    }

    override func mouseDragged(with e: NSEvent) {
        let p = toImage(convert(e.locationInWindow, from: nil))
        let shift = e.modifierFlags.contains(.shift)
        switch gesture {
        case .none: break
        case .measuring(let s):
            let q = CGPoint(x: min(max(p.x, 0), model.imageSize.width), y: min(max(p.y, 0), model.imageSize.height))
            model.measure = Measure.rect(from: s, to: q, straight: shift)
            model.cursor = q
        case .guide(let vertical, let i):
            if vertical, model.guidesX.indices.contains(i) { model.guidesX[i] = p.x.rounded() }
            if !vertical, model.guidesY.indices.contains(i) { model.guidesY[i] = p.y.rounded() }
        case .creating(let id):
            update(id) { a in
                switch a.kind {
                case .pen, .highlighter:
                    if let last = a.points.last, hypot(last.x - p.x, last.y - p.y) < 1.5 / self.zoom { return }
                    if shift, let first = a.points.first { a.points = [first, Annotation.snap45(from: first, to: p)] } else { a.points.append(p) }
                case .arrow, .line: a.end = shift ? Annotation.snap45(from: a.start, to: p) : p
                default: a.end = shift ? Annotation.square(from: a.start, to: p) : p
                }
            }
        case .moving(let id, let last):
            update(id) { $0.translate(p.x - last.x, p.y - last.y) }
            gesture = .moving(id, last: p)
        case .handle(let id, let h):
            update(id) { $0.drag(h, to: p, constrain: shift) }
        case .cropNew(let s):
            model.cropDraft = clampCrop(CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y)))
        case .cropMove(let s, let r):
            var n = r.offsetBy(dx: p.x - s.x, dy: p.y - s.y)
            n.origin.x = min(max(0, n.minX), model.imageSize.width - n.width)
            n.origin.y = min(max(0, n.minY), model.imageSize.height - n.height)
            model.cropDraft = n
        case .cropHandle(let i, let r):
            let opp = [CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)][i]
            model.cropDraft = clampCrop(CGRect(x: min(opp.x, p.x), y: min(opp.y, p.y), width: abs(p.x - opp.x), height: abs(p.y - opp.y)))
        }
    }

    override func mouseUp(with e: NSEvent) {
        if case .creating(let id) = gesture, let a = model.markup.annotations.first(where: { $0.id == id }) {
            let tiny: Bool
            switch a.kind {
            case .pen, .highlighter: tiny = a.points.count < 2
            default: tiny = hypot(a.end.x - a.start.x, a.end.y - a.start.y) < 4 / zoom
            }
            if tiny { model.dropCheckpoint(); model.selectedID = nil }
        }
        if case .guide(let vertical, let i) = gesture {
            // Solta de volta na régua: apaga a guia.
            let v = convert(e.locationInWindow, from: nil)
            if vertical, v.x < rulerWidth, model.guidesX.indices.contains(i) { model.guidesX.remove(at: i) }
            if !vertical, v.y < rulerWidth, model.guidesY.indices.contains(i) { model.guidesY.remove(at: i) }
        }
        if case .measuring = gesture, let m = model.measure, m.width < 1, m.height < 1 { model.measure = nil }
        gesture = .none
        updateCursor(convert(e.locationInWindow, from: nil))
    }

    private func clampCrop(_ r: CGRect) -> CGRect { r.intersection(CGRect(origin: .zero, size: model.imageSize)) }

    private func update(_ id: UUID, _ f: (inout Annotation) -> Void) {
        guard let i = model.markup.annotations.firstIndex(where: { $0.id == id }) else { return }
        f(&model.markup.annotations[i])
    }

    // MARK: Teclado

    override func keyDown(with e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        switch e.keyCode {
        case 51, 117: model.deleteSelected(); return                          // ⌫ / Delete
        case 53:                                                              // Esc
            if model.tool == .measure, model.measure != nil { model.measure = nil; return }
            if model.tool == .crop { model.tool = .select } else { model.selectedID = nil }
            return
        case 36, 76: if model.tool == .crop { model.applyCrop() }; return       // Return
        case 123, 124, 125, 126:
            let k: CGFloat = flags.contains(.shift) ? 10 : 1
            let d: (CGFloat, CGFloat) = [123: (-k, 0), 124: (k, 0), 125: (0, k), 126: (0, -k)][e.keyCode]!
            model.nudgeSelected(d.0, d.1); return
        default: break
        }
        if flags == [.command], e.charactersIgnoringModifiers == "d" { model.duplicateSelected(); return }
        // Medir: C copia a cor sob o cursor (em vez de ir para Recortar).
        if flags.isEmpty, model.tool == .measure, e.charactersIgnoringModifiers?.lowercased() == "c" {
            if let c = model.cursor, let rgb = model.color(at: c) {
                let hex = Measure.hex(r: rgb.0, g: rgb.1, b: rgb.2)
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(hex, forType: .string)
                Toast.show("Cor copiada: \(hex)", symbol: "eyedropper")
            } else { NSSound.beep() }
            return
        }
        if flags.isEmpty, let c = e.charactersIgnoringModifiers?.lowercased().first, let t = Tool.allCases.first(where: { $0.key == c }) {
            model.tool = t; return
        }
        super.keyDown(with: e)
    }

    // MARK: Texto no lugar (duplo clique edita; Enter confirma, ⇧Enter quebra linha)

    func beginEditing(_ id: UUID) {
        guard let a = model.markup.annotations.first(where: { $0.id == id }) else { return }
        model.selectedID = id
        model.editingTextID = id
        let tv = NSTextView(frame: .zero)
        tv.isRichText = false
        tv.drawsBackground = false
        tv.textColor = .clear                     // o Renderer desenha o texto de verdade, ao vivo
        tv.insertionPointColor = a.textStyle == .solid || a.textStyle == .bubble || a.textStyle == .mono
            ? NSColor(cgColor: a.color.contrasting.cg) ?? .white : NSColor(cgColor: a.color.cg) ?? .red
        tv.font = NSFont.boldSystemFont(ofSize: a.fontSize * zoom)
        tv.string = a.text
        tv.delegate = self
        tv.isHorizontallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = CGSize(width: 10_000, height: 10_000)
        tv.textContainer?.lineFragmentPadding = 0
        tv.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.4)]
        addSubview(tv)
        textView = tv
        relayoutText()
        window?.makeFirstResponder(tv)
    }

    private func relayoutText() {
        guard let tv = textView, let id = model.editingTextID, let a = model.markup.annotations.first(where: { $0.id == id }) else { return }
        let box = toView(Renderer.textBox(a))
        let p = Renderer.textPadding(a)
        tv.font = NSFont.boldSystemFont(ofSize: a.fontSize * zoom)
        tv.frame = CGRect(x: box.minX + p.width * zoom, y: box.minY + p.height * zoom, width: max(20, box.width - p.width * zoom * 2 + 40), height: box.height - p.height * zoom * 2)
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = textView, let id = model.editingTextID else { return }
        update(id) { $0.text = tv.string }
    }

    func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { textView.insertText("\n", replacementRange: textView.selectedRange()); return true }
            endEditing(); return true
        }
        if sel == #selector(NSResponder.cancelOperation(_:)) { endEditing(); return true }
        return false
    }

    func endEditing() {
        guard let tv = textView, let id = model.editingTextID else { return }
        let text = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        tv.removeFromSuperview()
        textView = nil
        model.editingTextID = nil
        if text.isEmpty {
            model.markup.annotations.removeAll { $0.id == id }
            model.selectedID = nil
        } else {
            update(id) { $0.text = text }
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) { super.resize(withOldSuperviewSize: oldSize); relayoutText() }
}

extension Tool {
    /// Ferramentas que criam objetos ao arrastar/clicar.
    var isCreator: Bool { kind != nil }
}

struct CanvasRepresentable: NSViewRepresentable {
    let model: EditorModel
    func makeNSView(context: Context) -> CanvasView { CanvasView(model: model) }
    func updateNSView(_ v: CanvasView, context: Context) { v.needsDisplay = true }
}

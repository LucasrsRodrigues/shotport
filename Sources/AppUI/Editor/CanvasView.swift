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
    }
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
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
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
    override func mouseMoved(with event: NSEvent) { updateCursor(convert(event.locationInWindow, from: nil)) }

    private func updateCursor(_ v: CGPoint) {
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
        let p = toImage(convert(e.locationInWindow, from: nil))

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

import CoreGraphics
import Foundation

/// Alças de edição de uma anotação (tela 05 item 2).
public enum AnnotationHandle: Hashable, Sendable {
    case start, end, control, corner(Int)   // cantos 0 TL, 1 TR, 2 BR, 3 BL
}

public extension Annotation {
    /// Caixa que envolve a anotação (para seleção e cursor).
    var bounds: CGRect {
        switch kind {
        case .text: return Renderer.textBox(self)
        case .counter: let r = counterRadius; return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        case .pen, .highlighter:
            guard let f = points.first else { return .zero }
            var r = CGRect(origin: f, size: .zero)
            for p in points { r = r.union(CGRect(origin: p, size: .zero)) }
            let w = kind == .highlighter ? width * 2 : width / 2
            return r.insetBy(dx: -w, dy: -w)
        case .arrow, .line:
            var r = CGRect(origin: start, size: .zero).union(CGRect(origin: end, size: .zero))
            if let c = curveControl { r = r.union(CGRect(origin: c, size: .zero)) }
            return r.insetBy(dx: -width * 2, dy: -width * 2)
        default: return rect
        }
    }

    /// Acerta a anotação no ponto? `tol` em pixels da imagem.
    func hit(_ p: CGPoint, tol: CGFloat) -> Bool {
        let t = tol + width / 2
        switch kind {
        case .text, .counter, .pixelate, .blur, .spotlight:
            return bounds.insetBy(dx: -tol, dy: -tol).contains(p)
        case .rect:
            let r = rect
            return r.insetBy(dx: -t, dy: -t).contains(p) && !r.insetBy(dx: t, dy: t).contains(p)
        case .ellipse:
            let r = rect
            guard r.width > 0, r.height > 0 else { return false }
            let dx = (p.x - r.midX) / (r.width / 2), dy = (p.y - r.midY) / (r.height / 2)
            let d = sqrt(dx * dx + dy * dy)
            return abs(d - 1) * min(r.width, r.height) / 2 <= t
        case .line:
            return Self.distance(p, a: start, b: end) <= t
        case .arrow:
            return Self.distanceToPolyline(p, curvePoints()) <= t
        case .pen:
            return Self.distanceToPolyline(p, points) <= t
        case .highlighter:
            return Self.distanceToPolyline(p, points) <= t + width * 1.5
        }
    }

    func curvePoints(samples: Int = 24) -> [CGPoint] {
        guard let c = curveControl else { return [start, end] }
        return (0...samples).map { i in
            let u = CGFloat(i) / CGFloat(samples)
            let x = (1 - u) * (1 - u) * start.x + 2 * (1 - u) * u * c.x + u * u * end.x
            let y = (1 - u) * (1 - u) * start.y + 2 * (1 - u) * u * c.y + u * u * end.y
            return CGPoint(x: x, y: y)
        }
    }

    /// Alças visíveis quando selecionada.
    var handles: [(AnnotationHandle, CGPoint)] {
        switch kind {
        case .arrow:
            let mid = curveControl.map { c in CGPoint(x: 0.25 * start.x + 0.5 * c.x + 0.25 * end.x, y: 0.25 * start.y + 0.5 * c.y + 0.25 * end.y) }
                ?? CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            return [(.start, start), (.end, end), (.control, mid)]
        case .line: return [(.start, start), (.end, end)]
        case .rect, .ellipse, .pixelate, .blur, .spotlight:
            let r = rect
            return [(.corner(0), CGPoint(x: r.minX, y: r.minY)), (.corner(1), CGPoint(x: r.maxX, y: r.minY)),
                    (.corner(2), CGPoint(x: r.maxX, y: r.maxY)), (.corner(3), CGPoint(x: r.minX, y: r.maxY))]
        default: return []
        }
    }

    /// Arrasta uma alça até `p`. ⇧ trava 45° (seta/linha) ou quadrado (formas).
    mutating func drag(_ h: AnnotationHandle, to p: CGPoint, constrain: Bool) {
        switch h {
        case .start: start = constrain ? Self.snap45(from: end, to: p) : p
        case .end: end = constrain ? Self.snap45(from: start, to: p) : p
        case .control:
            // A alça fica no meio da curva: o controle real é 2·meio − (início+fim)/2.
            control = CGPoint(x: 2 * p.x - (start.x + end.x) / 2, y: 2 * p.y - (start.y + end.y) / 2)
        case .corner(let i):
            let r = rect
            let opposite = [CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)][i]
            start = opposite
            end = constrain ? Self.square(from: opposite, to: p) : p
        }
    }

    static func snap45(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = sqrt(dx * dx + dy * dy)
        let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
    }

    static func square(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let s = max(abs(b.x - a.x), abs(b.y - a.y))
        return CGPoint(x: a.x + (b.x >= a.x ? s : -s), y: a.y + (b.y >= a.y ? s : -s))
    }

    static func distance(_ p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        guard l2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    static func distanceToPolyline(_ p: CGPoint, _ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return pts.first.map { hypot(p.x - $0.x, p.y - $0.y) } ?? .infinity }
        return zip(pts, pts.dropFirst()).map { distance(p, a: $0, b: $1) }.min() ?? .infinity
    }

}

public extension Markup {
    /// Anotação mais de cima no ponto.
    func hit(_ p: CGPoint, tol: CGFloat) -> Annotation? {
        annotations.reversed().first { $0.hit(p, tol: tol) }
    }
}

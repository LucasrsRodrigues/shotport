import CoreGraphics

/// Proporções da seleção (tecla R alterna, tela 02 item 3).
public enum AspectRatio: Equatable, Sendable, CaseIterable {
    case free, square, fourThree, sixteenNine, hd720, hd1080

    public var label: String {
        switch self {
        case .free: "Livre"
        case .square: "1:1"
        case .fourThree: "4:3"
        case .sixteenNine: "16:9"
        case .hd720: "1280 × 720"
        case .hd1080: "1920 × 1080"
        }
    }

    /// Largura / altura, ou nil se livre.
    public var ratio: CGFloat? {
        switch self {
        case .free: nil
        case .square: 1
        case .fourThree: 4.0 / 3
        case .sixteenNine, .hd720, .hd1080: 16.0 / 9
        }
    }

    /// Tamanho fixo em pixels (as predefinições 1280×720 e 1920×1080).
    public var fixedPixels: CGSize? {
        switch self {
        case .hd720: CGSize(width: 1280, height: 720)
        case .hd1080: CGSize(width: 1920, height: 1080)
        default: nil
        }
    }

    public var next: AspectRatio {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// Alças de redimensionar (8, tela 02 item 2).
public enum Handle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    /// Posição da alça no retângulo (espaço com y para baixo).
    public func point(in r: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: r.minX, y: r.minY)
        case .top: CGPoint(x: r.midX, y: r.minY)
        case .topRight: CGPoint(x: r.maxX, y: r.minY)
        case .right: CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
        case .left: CGPoint(x: r.minX, y: r.midY)
        }
    }

    var movesLeft: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
    var movesRight: Bool { [.topRight, .right, .bottomRight].contains(self) }
    var movesTop: Bool { [.topLeft, .top, .topRight].contains(self) }
    var movesBottom: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }
}

/// Matemática da seleção, sem AppKit, para testar. Espaço CoreGraphics (y para baixo), em pontos.
public enum SelectionGeometry {
    /// Retângulo de um arrasto. `lockRatio` usa a proporção dada (ou quadrado, se nil);
    /// `fromCenter` cresce a partir do ponto inicial.
    public static func drag(from a: CGPoint, to b: CGPoint, ratio: CGFloat?, lockRatio: Bool, fromCenter: Bool) -> CGRect {
        var dx = b.x - a.x, dy = b.y - a.y
        if let r = ratio ?? (lockRatio ? 1 : nil) {
            // A dimensão dominante manda; a outra segue a proporção, mantendo o sentido do arrasto.
            let w = max(abs(dx), abs(dy) * r)
            dx = w * (dx < 0 ? -1 : 1)
            dy = w / r * (dy < 0 ? -1 : 1)
        }
        if fromCenter {
            return CGRect(x: a.x - abs(dx), y: a.y - abs(dy), width: abs(dx) * 2, height: abs(dy) * 2)
        }
        return CGRect(x: min(a.x, a.x + dx), y: min(a.y, a.y + dy), width: abs(dx), height: abs(dy))
    }

    /// Redimensiona pelo `handle` até `p`. Alças de canto respeitam a proporção travada.
    public static func resize(_ r: CGRect, handle: Handle, to p: CGPoint, ratio: CGFloat?, fromCenter: Bool) -> CGRect {
        var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
        if handle.movesLeft { minX = p.x }
        if handle.movesRight { maxX = p.x }
        if handle.movesTop { minY = p.y }
        if handle.movesBottom { maxY = p.y }
        if fromCenter {
            if handle.movesLeft { maxX = r.midX + (r.midX - p.x) }
            if handle.movesRight { minX = r.midX - (p.x - r.midX) }
            if handle.movesTop { maxY = r.midY + (r.midY - p.y) }
            if handle.movesBottom { minY = r.midY - (p.y - r.midY) }
        }
        var out = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
        if let ratio {
            // Lado fixo: o oposto à alça. Alças laterais ajustam a outra dimensão pelo centro.
            switch handle {
            case .left, .right:
                let h = out.width / ratio
                out = CGRect(x: out.minX, y: r.midY - h / 2, width: out.width, height: h)
            case .top, .bottom:
                let w = out.height * ratio
                out = CGRect(x: r.midX - w / 2, y: out.minY, width: w, height: out.height)
            default:
                let w = max(out.width, out.height * ratio), h = w / ratio
                let x = handle.movesLeft ? (fromCenter ? r.midX - w / 2 : maxX - w) : (fromCenter ? r.midX - w / 2 : minX)
                let y = handle.movesTop ? (fromCenter ? r.midY - h / 2 : maxY - h) : (fromCenter ? r.midY - h / 2 : minY)
                out = CGRect(x: x, y: y, width: w, height: h)
            }
        }
        return out
    }

    /// Aplica a proporção a uma seleção existente, mantendo o centro (troca com R).
    /// Tamanhos fixos usam pixels: 1280 × 720 px em Retina = 640 × 360 pt.
    public static func apply(_ ratio: AspectRatio, to r: CGRect, scale: CGFloat) -> CGRect {
        if let px = ratio.fixedPixels {
            let w = px.width / scale, h = px.height / scale
            return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
        }
        guard let k = ratio.ratio else { return r }
        let w = r.width >= r.height * k ? r.height * k : r.width
        let h = w / k
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    /// Mantém o retângulo dentro de `bounds` movendo-o (sem mudar o tamanho, se couber).
    public static func clampMove(_ r: CGRect, into bounds: CGRect) -> CGRect {
        let w = min(r.width, bounds.width), h = min(r.height, bounds.height)
        let x = min(max(r.minX, bounds.minX), bounds.maxX - w)
        let y = min(max(r.minY, bounds.minY), bounds.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Alça sob o ponto, com área de toque de 20 pt.
    public static func handle(at p: CGPoint, in r: CGRect, hitSize: CGFloat = 20) -> Handle? {
        guard r.width > 0, r.height > 0 else { return nil }
        return Handle.allCases.first { h in
            let c = h.point(in: r)
            return abs(p.x - c.x) <= hitSize / 2 && abs(p.y - c.y) <= hitSize / 2
        }
    }

    /// Onde o HUD fica: abaixo da seleção (12 pt), acima se não couber, dentro em último caso.
    public static func hudOrigin(size: CGSize, selection: CGRect?, screen: CGRect, gap: CGFloat = 12) -> CGPoint {
        guard let s = selection, s.width > 0 else {
            return CGPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 96)
        }
        let x = min(max(s.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        if s.maxY + gap + size.height <= screen.maxY - 8 { return CGPoint(x: x, y: s.maxY + gap) }
        if s.minY - gap - size.height >= screen.minY + 8 { return CGPoint(x: x, y: s.minY - gap - size.height) }
        return CGPoint(x: x, y: s.maxY - size.height - gap)
    }
}

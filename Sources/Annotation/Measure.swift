import CoreGraphics
import Foundation

/// Régua, guias e medidas do editor (tela 16). Só consulta: nada disso entra na imagem.
public enum Measure {
    public enum Unit: String, CaseIterable, Sendable { case px, pt }

    /// Retângulo da medida a partir do arraste; com ⇧ vira uma linha reta no eixo dominante.
    public static func rect(from a: CGPoint, to b: CGPoint, straight: Bool) -> CGRect {
        var b = b
        if straight { if abs(b.x - a.x) >= abs(b.y - a.y) { b.y = a.y } else { b.x = a.x } }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)).integral
    }

    public struct Distances: Equatable, Sendable {
        public var left, top, right, bottom: CGFloat
    }

    /// Distância de cada lado até a borda da imagem ou a guia mais próxima naquele lado.
    public static func distances(_ r: CGRect, in size: CGSize, guidesX: [CGFloat] = [], guidesY: [CGFloat] = []) -> Distances {
        let leftEdge = ([0] + guidesX.filter { $0 <= r.minX }).max() ?? 0
        let rightEdge = ([size.width] + guidesX.filter { $0 >= r.maxX }).min() ?? size.width
        let topEdge = ([0] + guidesY.filter { $0 <= r.minY }).max() ?? 0
        let bottomEdge = ([size.height] + guidesY.filter { $0 >= r.maxY }).min() ?? size.height
        return Distances(left: r.minX - leftEdge, top: r.minY - topEdge, right: rightEdge - r.maxX, bottom: bottomEdge - r.maxY)
    }

    /// Valor em pixels mostrado na unidade escolhida (pt = px ÷ escala da captura).
    public static func format(_ px: CGFloat, unit: Unit, scale: Double) -> String {
        if unit == .px { return "\(Int(px.rounded()))" }
        let v = Double(px) / max(scale, 1)
        return v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
    }

    /// Passo "redondo" da régua (em pixels da imagem) para os números ficarem ≥ `minGap` pontos de tela.
    public static func rulerStep(zoom: CGFloat, minGap: CGFloat = 60) -> CGFloat {
        let steps: [CGFloat] = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000, 10000]
        return steps.first { $0 * zoom >= minGap } ?? 10000
    }

    /// Cor em hexadecimal ("#FDBA74").
    public static func hex(r: Int, g: Int, b: Int) -> String { String(format: "#%02X%02X%02X", r, g, b) }
}

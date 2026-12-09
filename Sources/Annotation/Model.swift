import CoreGraphics
import Foundation

/// Cor serializável (sRGB).
public struct RGBA: Codable, Hashable, Sendable {
    public var r, g, b, a: Double
    public init(_ hex: UInt32, alpha: Double = 1) {
        r = Double((hex >> 16) & 255) / 255; g = Double((hex >> 8) & 255) / 255; b = Double(hex & 255) / 255; a = alpha
    }
    public init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    public var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    public func with(alpha: Double) -> RGBA { RGBA(r: r, g: g, b: b, a: alpha) }
    /// Texto legível por cima desta cor (amarelo e branco pedem texto escuro).
    public var contrasting: RGBA { (0.299 * r + 0.587 * g + 0.114 * b) > 0.65 ? RGBA(0x1D1D1F) : RGBA(0xFFFFFF) }

    /// As 7 cores do inspetor (tela 05 item 3).
    public static let palette: [RGBA] = [RGBA(0xFF3B30), RGBA(0xFF9500), RGBA(0xFFCC00), RGBA(0x34C759), RGBA(0x0A84FF), RGBA(0xAF52DE), RGBA(0x1D1D1F)]
    public static let red = palette[0]
}

/// Ferramentas da barra (tela 05 item 1) com a tecla de uma letra.
public enum Tool: String, Codable, CaseIterable, Sendable {
    case select, arrow, rect, ellipse, line, text, pen, highlighter, counter, pixelate, blur, spotlight, crop, background, measure

    public var key: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .rect: "r"
        case .ellipse: "e"
        case .line: "l"
        case .text: "t"
        case .pen: "p"
        case .highlighter: "h"
        case .counter: "n"
        case .pixelate: "x"
        case .blur: "u"
        case .spotlight: "s"
        case .crop: "c"
        case .background: "b"
        case .measure: "m"
        }
    }

    public var title: String {
        switch self {
        case .select: "Seleção"
        case .arrow: "Seta"
        case .rect: "Retângulo"
        case .ellipse: "Elipse"
        case .line: "Linha"
        case .text: "Texto"
        case .pen: "Lápis"
        case .highlighter: "Marca-texto"
        case .counter: "Contador"
        case .pixelate: "Pixelar"
        case .blur: "Desfocar"
        case .spotlight: "Spotlight"
        case .crop: "Recortar"
        case .background: "Fundo"
        case .measure: "Medir"
        }
    }

    public var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .rect: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .text: "textformat"
        case .pen: "pencil"
        case .highlighter: "highlighter"
        case .counter: "1.circle"
        case .pixelate: "squareshape.split.3x3"
        case .blur: "drop"
        case .spotlight: "sun.max"
        case .crop: "crop"
        case .background: "square.3.layers.3d"
        case .measure: "ruler"
        }
    }

    /// Ferramenta que cria uma anotação deste tipo.
    public var kind: Annotation.Kind? { Annotation.Kind(rawValue: rawValue) }
}

public enum ArrowStyle: Int, Codable, CaseIterable, Sendable { case classic, open, curved, double }

/// 7 estilos de texto (tela 05 item 5).
public enum TextStyle: Int, Codable, CaseIterable, Sendable {
    case solid, light, outline, shadow, plain, bubble, mono
    public var title: String {
        switch self {
        case .solid: "Sólido"
        case .light: "Claro"
        case .outline: "Contorno"
        case .shadow: "Sombra"
        case .plain: "Simples"
        case .bubble: "Balão"
        case .mono: "Código"
        }
    }
}

/// Uma anotação. Coordenadas em pixels da imagem original, y para baixo.
public struct Annotation: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case arrow, rect, ellipse, line, text, pen, highlighter, counter, pixelate, blur, spotlight }

    public var id = UUID()
    public var kind: Kind
    public var color: RGBA = .red
    public var width: Double = 6
    public var shadow = true
    public var start: CGPoint = .zero
    public var end: CGPoint = .zero
    /// Ponto do meio da seta, quando a pessoa a curva.
    public var control: CGPoint?
    public var points: [CGPoint] = []
    public var text = ""
    public var fontSize: Double = 28
    public var number = 1
    public var arrowStyle: ArrowStyle = .classic
    public var textStyle: TextStyle = .solid
    /// Desfocar no "modo seguro": cor média, sem texto recuperável.
    public var safe = false

    public init(kind: Kind) { self.kind = kind }

    public var rect: CGRect { CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)) }

    public var isEffect: Bool { kind == .pixelate || kind == .blur || kind == .spotlight }

    public mutating func translate(_ dx: CGFloat, _ dy: CGFloat) {
        start.x += dx; start.y += dy; end.x += dx; end.y += dy
        control = control.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }

    /// Ponto de controle efetivo da seta (o "meio" que a pessoa arrasta).
    public var curveControl: CGPoint? {
        if let control { return control }
        guard kind == .arrow, arrowStyle == .curved else { return nil }
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let dx = end.x - start.x, dy = end.y - start.y
        return CGPoint(x: mid.x - dy * 0.25, y: mid.y + dx * 0.25)
    }

    public var counterRadius: CGFloat { 8 + width * 2 }
}

/// Fundo/beautify (tela 06).
public struct Background: Codable, Hashable, Sendable {
    public enum Fill: Codable, Hashable, Sendable { case gradient([RGBA]), solid(RGBA), transparent }
    public enum Aspect: String, Codable, CaseIterable, Sendable {
        case auto = "Auto", wide = "16:9", square = "1:1", standard = "4:3", vertical = "9:16"
        public var ratio: CGFloat? {
            switch self { case .auto: nil; case .wide: 16.0 / 9; case .square: 1; case .standard: 4.0 / 3; case .vertical: 9.0 / 16 }
        }
    }

    public var fill: Fill
    public var aspect: Aspect = .auto
    /// Em pontos (×escala da captura na saída).
    public var padding: Double = 64
    public var corner: Double = 12
    /// 0…1, opacidade da sombra (raio 40, y 18, como a do macOS).
    public var shadow: Double = 0.4
    /// 0…2 em x e y (3 × 3).
    public var alignX = 1, alignY = 1
    public var balance = true

    public init(fill: Fill) { self.fill = fill }

    public static let presets: [Background] = [
        Background(fill: .gradient([RGBA(0xFDE047), RGBA(0xB45309)])),
        Background(fill: .gradient([RGBA(0x3B3F9E), RGBA(0xF3A56B)])),
        Background(fill: .gradient([RGBA(0x9333EA), RGBA(0xEC4899)])),
        Background(fill: .gradient([RGBA(0x10B981), RGBA(0x022C22)])),
        Background(fill: .gradient([RGBA(0x0EA5E9), RGBA(0x0C4A6E)])),
        Background(fill: .gradient([RGBA(0xF5F5F7), RGBA(0xD1D1D6)])),
        Background(fill: .gradient([RGBA(0x3A3A3C), RGBA(0x1C1C1E)])),
        Background(fill: .transparent),
    ]
}

/// Tudo que o editor muda sobre a imagem original. É o que vai para o undo e para o projeto.
public struct Markup: Codable, Equatable, Sendable {
    public var annotations: [Annotation] = []
    public var crop: CGRect?
    public var background: Background?
    /// Pixels por ponto da captura (margens do fundo são em pontos).
    public var scale: Double = 2

    public init(scale: Double = 2) { self.scale = scale }

    public var isEmpty: Bool { annotations.isEmpty && crop == nil && background == nil }

    /// Próximo número do contador.
    public var nextCounter: Int { (annotations.filter { $0.kind == .counter }.map(\.number).max() ?? 0) + 1 }
}

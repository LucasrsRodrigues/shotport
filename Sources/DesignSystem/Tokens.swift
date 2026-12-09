import AppKit
import SwiftUI

// Tokens do Figma (Shotport, página 07 — coleções Color e Dimension, estilos de texto).
// Regra da família Port: texto e separadores seguem os valores do macOS; fundos, o âmbar da
// marca, gravação e anotação vêm do Figma. No Figma a fonte é Inter só por limitação do MCP;
// no app é a fonte do sistema (SF Pro / SF Mono).

/// Cor com variante clara e escura, resolvida pelo `colorScheme` do ambiente.
public struct DSColor: ShapeStyle, Sendable {
    public let light: Color
    public let dark: Color

    public init(_ light: UInt32, _ lightAlpha: Double = 1, dark: UInt32, _ darkAlpha: Double = 1) {
        self.light = Color(hex: light, alpha: lightAlpha)
        self.dark = Color(hex: dark, alpha: darkAlpha)
    }

    init(light: Color, dark: Color) { self.light = light; self.dark = dark }

    public func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.colorScheme == .dark ? dark : light).resolve(in: environment)
    }

    public var nsColor: NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(self.dark) : NSColor(self.light)
        }
    }

    public func opacity(_ value: Double) -> DSColor { DSColor(light: light.opacity(value), dark: dark.opacity(value)) }
}

extension Color {
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

public enum DS {
    public enum Background {
        public static let window = DSColor(0xFFFFFF, dark: 0x1E1E1E)
        public static let sidebar = DSColor(0xF5F5F7, dark: 0x262628)
        public static let content = DSColor(0xFFFFFF, dark: 0x1C1C1E)
        public static let elevated = DSColor(0xFFFFFF, dark: 0x2C2C2E)
        public static let hud = DSColor(0xF7F7F9, dark: 0x2A2A2D)
        public static let canvas = DSColor(0xE8E8ED, dark: 0x111113)
    }

    public enum Fill {
        public static let control = DSColor(0xEDEDF0, dark: 0x3A3A3C)
        public static let hover = DSColor(0xE3E3E8, dark: 0x48484A)
        public static let pressed = DSColor(0xD8D8DE, dark: 0x545456)
    }

    public enum Label {
        public static let primary = DSColor(0x1D1D1F, dark: 0xF5F5F7)
        public static let secondary = DSColor(0x6E6E73, dark: 0xA1A1A6)
        public static let tertiary = DSColor(0xAEAEB2, dark: 0x636366)
        /// Texto sobre o âmbar: escuro nos dois modos (contraste 4,5:1+).
        public static let onAccent = DSColor(0x1C1917, dark: 0x1C1917)
    }

    public static let separator = DSColor(0xE5E5EA, dark: 0x38383A)
    /// Âmbar da marca. O Shotport não segue a cor de destaque do sistema: o âmbar é a identidade.
    public static let accent = DSColor(0xD97706, dark: 0xFBBF24)
    public static let accentHover = DSColor(0xB45309, dark: 0xFCD34D)
    public static let accentSoft = DSColor(0xFEF3C7, dark: 0x3A2405)

    public enum Selection {
        public static let dim = DSColor(0x000000, 0.45, dark: 0x000000, 0.55)
        public static let stroke = DSColor(0xFFFFFF, dark: 0xFFFFFF)
    }

    public enum Status {
        public static let rec = DSColor(0xFF3B30, dark: 0xFF453A)
        public static let success = DSColor(0x34C759, dark: 0x30D158)
        public static let warning = DSColor(0xFF9F0A, dark: 0xFFD60A)
    }

    public enum Annotation {
        public static let red = DSColor(0xFF3B30, dark: 0xFF453A)
        public static let orange = DSColor(0xFF9500, dark: 0xFF9F0A)
        public static let yellow = DSColor(0xFFCC00, dark: 0xFFD60A)
        public static let green = DSColor(0x34C759, dark: 0x30D158)
        public static let blue = DSColor(0x0A84FF, dark: 0x0A84FF)
        public static let purple = DSColor(0xAF52DE, dark: 0xBF5AF2)
        public static let black = DSColor(0x1D1D1F, dark: 0x1D1D1F)
        public static let white = DSColor(0xFFFFFF, dark: 0xFFFFFF)
    }

    /// Coleção Dimension (space/2–48, radius/4–20).
    public enum Space {
        public static let s2: CGFloat = 2, s4: CGFloat = 4, s6: CGFloat = 6, s8: CGFloat = 8, s10: CGFloat = 10
        public static let s12: CGFloat = 12, s16: CGFloat = 16, s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32, s48: CGFloat = 48
    }

    public enum Radius {
        public static let r4: CGFloat = 4, r6: CGFloat = 6, r8: CGFloat = 8, r10: CGFloat = 10, r12: CGFloat = 12, r14: CGFloat = 14, r20: CGFloat = 20
    }

    /// Estilos de texto macOS/* do Figma → fonte do sistema com o mesmo tamanho e peso.
    public enum Font {
        public static let largeTitle = SwiftUI.Font.system(size: 26, weight: .bold)
        public static let title2 = SwiftUI.Font.system(size: 17, weight: .bold)
        public static let title3 = SwiftUI.Font.system(size: 15, weight: .semibold)
        public static let headline = SwiftUI.Font.system(size: 13, weight: .semibold)
        public static let body = SwiftUI.Font.system(size: 13)
        public static let callout = SwiftUI.Font.system(size: 12)
        public static let subheadline = SwiftUI.Font.system(size: 11, weight: .semibold)
        public static let footnote = SwiftUI.Font.system(size: 10)
        public static let caption = SwiftUI.Font.system(size: 10)
        public static let mono = SwiftUI.Font.system(size: 12, design: .monospaced)
        public static let monoSmall = SwiftUI.Font.system(size: 11, design: .monospaced)
    }

    /// Tokens de motion (Figma, página 08).
    public enum Motion {
        public static let fast = Animation.easeOut(duration: 0.12)
        public static let base = Animation.easeInOut(duration: 0.2)
        public static let slow = Animation.easeInOut(duration: 0.3)
        public static let spring = Animation.spring(response: 0.35, dampingFraction: 0.8)
    }
}

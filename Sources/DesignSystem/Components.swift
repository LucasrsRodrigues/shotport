import AppKit
import SwiftUI

// Componentes do Figma (página 07): Button, Kbd, Form Row, Sidebar Item, Permission Row, ícone.

public struct DSButtonStyle: ButtonStyle {
    public enum Kind: Sendable { case primary, secondary, plain, destructive }
    let kind: Kind
    public init(_ kind: Kind = .secondary) { self.kind = kind }

    public func makeBody(configuration: Configuration) -> some View {
        StyledBody(kind: kind, configuration: configuration)
    }

    struct StyledBody: View {
        let kind: Kind
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(DS.Font.body.weight(kind == .plain ? .regular : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, kind == .plain ? 6 : 12)
                .frame(minHeight: 24)
                .background(background, in: RoundedRectangle(cornerRadius: DS.Radius.r6))
                .opacity(enabled ? 1 : 0.45)
                .onHover { hover = $0 }
                .animation(DS.Motion.fast, value: hover)
        }

        private var foreground: AnyShapeStyle {
            switch kind {
            case .primary: AnyShapeStyle(DS.Label.onAccent)
            case .secondary: AnyShapeStyle(DS.Label.primary)
            case .plain: AnyShapeStyle(DS.accent)
            case .destructive: AnyShapeStyle(Color.white)
            }
        }

        private var background: AnyShapeStyle {
            let pressed = configuration.isPressed
            switch kind {
            case .primary: return AnyShapeStyle(hover || pressed ? DS.accentHover : DS.accent)
            case .secondary: return AnyShapeStyle(pressed ? DS.Fill.pressed : hover ? DS.Fill.hover : DS.Fill.control)
            case .plain: return AnyShapeStyle(hover ? DS.Fill.hover : DSColor(0, 0, dark: 0, 0))
            case .destructive: return AnyShapeStyle(DS.Status.rec)
            }
        }
    }
}

/// Tecla/atalho no estilo do Figma ("⌘⇧4").
public struct Kbd: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(DS.Font.monoSmall)
            .foregroundStyle(DS.Label.secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(DS.Fill.control, in: RoundedRectangle(cornerRadius: DS.Radius.r4))
    }
}

/// Grupo de linhas de ajuste com título (Ajustes, tela 11).
public struct FormGroup<Content: View>: View {
    let title: String?
    let content: Content
    public init(_ title: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(DS.Font.subheadline).foregroundStyle(DS.Label.secondary).padding(.leading, 2) }
            VStack(spacing: 0) { content }
                .background(DS.Background.sidebar, in: RoundedRectangle(cornerRadius: DS.Radius.r10))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.r10).strokeBorder(DS.separator))
        }
    }
}

/// Uma linha: título, descrição e o controle à direita; separador abaixo, exceto na última.
public struct FormRow<Control: View>: View {
    let title: String
    let detail: String?
    let last: Bool
    let control: Control
    public init(_ title: String, detail: String? = nil, last: Bool = false, @ViewBuilder control: () -> Control) {
        self.title = title; self.detail = detail; self.last = last; self.control = control()
    }
    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DS.Font.body).foregroundStyle(DS.Label.primary)
                if let detail { Text(detail).font(DS.Font.footnote).foregroundStyle(DS.Label.secondary) }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(minHeight: 36)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(DS.separator).frame(height: 1).padding(.leading, 10) } }
    }
}

/// Toggle com o âmbar da marca (knob desliza 150 ms).
public struct DSToggle: View {
    @Binding var isOn: Bool
    let label: String
    public init(_ label: String, isOn: Binding<Bool>) { self.label = label; _isOn = isOn }
    public var body: some View {
        Toggle(label, isOn: $isOn.animation(.easeOut(duration: 0.15)))
            .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(DS.accent.light)
    }
}

/// Quadradinho colorido com símbolo branco, como nos Ajustes do Sistema.
public struct IconTile: View {
    let symbol: String
    let color: Color
    let size: CGFloat
    public init(_ symbol: String, color: Color, size: CGFloat = 20) { self.symbol = symbol; self.color = color; self.size = size }
    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.25))
    }
}

/// Ícone da barra de menu (Figma 7:471): cantos de visor + ponto central. Imagem template.
public enum MenuBarIcon {
    @MainActor public static func image(recording: Bool = false) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let corners = NSBezierPath()
            corners.lineWidth = 1.6; corners.lineCapStyle = .round; corners.lineJoinStyle = .round
            // Cada canto: segmento, arco de raio 2, segmento (como o SVG do Figma).
            func corner(_ a: NSPoint, _ c: NSPoint, _ b: NSPoint) { corners.move(to: a); corners.appendArc(from: c, to: b, radius: 2); corners.line(to: b) }
            corner(NSPoint(x: 2, y: 6), NSPoint(x: 2, y: 2), NSPoint(x: 6, y: 2))
            corner(NSPoint(x: 12, y: 2), NSPoint(x: 16, y: 2), NSPoint(x: 16, y: 6))
            corner(NSPoint(x: 16, y: 12), NSPoint(x: 16, y: 16), NSPoint(x: 12, y: 16))
            corner(NSPoint(x: 6, y: 16), NSPoint(x: 2, y: 16), NSPoint(x: 2, y: 12))
            NSColor.black.setStroke(); corners.stroke()
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 6.6, y: 6.6, width: 4.8, height: 4.8)).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Shotport"
        return img
    }
}

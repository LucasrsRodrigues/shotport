import AppKit
import CoreGraphics

/// Um monitor como o Shotport enxerga: id do CoreGraphics, quadro em pontos e escala.
public struct DisplayInfo: Sendable, Equatable {
    public let id: CGDirectDisplayID
    /// Quadro global em pontos, origem no canto **superior esquerdo** do monitor principal
    /// (o espaço do CoreGraphics e do ScreenCaptureKit).
    public let frame: CGRect
    /// Pixels por ponto (2 em Retina, 1 em monitor comum).
    public let scale: CGFloat

    public init(id: CGDirectDisplayID, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        self.scale = scale
    }

    /// Todos os monitores ligados, a partir do `NSScreen` (precisa da thread principal).
    @MainActor
    public static func all() -> [DisplayInfo] {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return DisplayInfo(
                id: id,
                frame: ScreenGeometry.flip(screen.frame, mainScreenHeight: mainHeight),
                scale: screen.backingScaleFactor
            )
        }
    }
}

public enum ScreenGeometry {
    /// Converte entre o espaço do AppKit (origem embaixo à esquerda) e o do CoreGraphics
    /// (origem em cima à esquerda). A operação é a própria inversa.
    public static func flip(_ rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Monitor que contém a maior parte do retângulo (espaço CoreGraphics).
    public static func display(for rect: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        displays.max { area(rect.intersection($0.frame)) < area(rect.intersection($1.frame)) }
            .flatMap { area(rect.intersection($0.frame)) > 0 ? $0 : nil }
    }

    /// Retângulo relativo ao monitor (o `sourceRect` do ScreenCaptureKit), arredondado para
    /// pixels inteiros do monitor, para que a imagem saia com o tamanho exato e sem borrão.
    public static func sourceRect(for rect: CGRect, on display: DisplayInfo) -> CGRect {
        let local = rect.intersection(display.frame).offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        return pixelAligned(local, scale: display.scale)
    }

    /// Arredonda as bordas para a grade de pixels (expande para não perder a última linha).
    public static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let minX = (rect.minX * scale).rounded(.down) / scale
        let minY = (rect.minY * scale).rounded(.down) / scale
        let maxX = (rect.maxX * scale).rounded(.up) / scale
        let maxY = (rect.maxY * scale).rounded(.up) / scale
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Tamanho em pixels esperado de uma captura do retângulo no monitor.
    public static func pixelSize(of rect: CGRect, scale: CGFloat) -> (width: Int, height: Int) {
        (Int((rect.width * scale).rounded()), Int((rect.height * scale).rounded()))
    }

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
}

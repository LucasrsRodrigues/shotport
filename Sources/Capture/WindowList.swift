import AppKit
import CoreGraphics

/// Janela visível na tela, para o modo Janela (Espaço) do overlay.
public struct WindowInfo: Sendable, Equatable, Identifiable {
    public let id: CGWindowID
    /// Quadro em pontos, espaço CoreGraphics (origem em cima à esquerda).
    public let frame: CGRect
    public let title: String
    public let app: String
    public let pid: pid_t
}

public enum WindowList {
    /// Janelas normais (camada 0) na tela, da frente para trás. Usa o `CGWindowList`, que já vem
    /// na ordem de empilhamento e é síncrono (~1 ms), então o realce segue o cursor sem atraso.
    public static func onScreen(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != excludingPID,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: b),
                  frame.width >= 40, frame.height >= 40 else { return nil }
            return WindowInfo(id: id, frame: frame,
                              title: w[kCGWindowName as String] as? String ?? "",
                              app: w[kCGWindowOwnerName as String] as? String ?? "", pid: pid)
        }
    }

    /// Janela mais à frente sob o ponto (espaço CoreGraphics).
    public static func topmost(at point: CGPoint, in windows: [WindowInfo]) -> WindowInfo? {
        windows.first { $0.frame.contains(point) }
    }
}

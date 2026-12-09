import AppKit
import KeyboardShortcuts

/// Ações do menu da barra (tela 01) com atalho global configurável (Ajustes › Atalhos).
public enum CaptureAction: String, CaseIterable, Sendable {
    case area, window, fullscreen, scrolling, timer, text, translate, recordScreen, recordGIF, allInOne, history

    public var title: String {
        switch self {
        case .area: "Capturar área"
        case .window: "Capturar janela"
        case .fullscreen: "Tela cheia"
        case .scrolling: "Rolagem"
        case .timer: "Timer (5 s)"
        case .text: "Capturar texto"
        case .translate: "Traduzir área"
        case .recordScreen: "Gravar tela"
        case .recordGIF: "Gravar GIF"
        case .allInOne: "Abrir All-in-One"
        case .history: "Histórico"
        }
    }

    /// SF Symbol equivalente ao ícone Lucide do Figma.
    public var symbol: String {
        switch self {
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .fullscreen: "display"
        case .scrolling: "arrow.up.and.down.text.horizontal"
        case .timer: "timer"
        case .text: "text.viewfinder"
        case .translate: "translate"
        case .recordScreen: "record.circle"
        case .recordGIF: "film"
        case .allInOne: "viewfinder"
        case .history: "clock.arrow.circlepath"
        }
    }

    /// Onda em que a ação passa a funcionar (as outras aparecem desabilitadas no menu).
    public var wave: Int {
        switch self {
        case .fullscreen: 1
        case .area, .window, .timer, .allInOne, .history: 2
        case .scrolling, .text: 4
        case .recordScreen, .recordGIF: 5
        case .translate: 9
        }
    }

    public var shortcutName: KeyboardShortcuts.Name { KeyboardShortcuts.Name.forAction(self) }
}

extension KeyboardShortcuts.Name {
    // Padrões do Figma (tela 01). ⌘⇧3/4/5 colidem com o macOS até a pessoa desligar os do sistema.
    static let area = Self("area", default: .init(.four, modifiers: [.command, .shift]))
    static let window = Self("window")
    static let fullscreen = Self("fullscreen", default: .init(.three, modifiers: [.command, .shift]))
    static let scrolling = Self("scrolling", default: .init(.six, modifiers: [.command, .shift]))
    static let timer = Self("timer")
    static let text = Self("text", default: .init(.o, modifiers: [.command, .shift]))
    /// ⌘⇧T seria o "reabrir aba" dos navegadores; ⌘⇧7 segue a fileira de números.
    static let translate = Self("translate", default: .init(.seven, modifiers: [.command, .shift]))
    static let recordScreen = Self("recordScreen", default: .init(.two, modifiers: [.command, .shift]))
    static let recordGIF = Self("recordGIF", default: .init(.two, modifiers: [.command, .shift, .option]))
    static let allInOne = Self("allInOne", default: .init(.five, modifiers: [.command, .shift]))
    static let history = Self("history", default: .init(.h, modifiers: [.command, .shift]))
    /// Mostrar/ocultar todos os pins (tela 07).
    static let togglePins = Self("togglePins", default: .init(.p, modifiers: [.command, .option]))
    /// Esc durante a contagem da gravação (registrado só enquanto conta).
    static let cancelRecording = Self("cancelRecording")

    static func forAction(_ a: CaptureAction) -> Self {
        switch a {
        case .area: .area
        case .window: .window
        case .fullscreen: .fullscreen
        case .scrolling: .scrolling
        case .timer: .timer
        case .text: .text
        case .translate: .translate
        case .recordScreen: .recordScreen
        case .recordGIF: .recordGIF
        case .allInOne: .allInOne
        case .history: .history
        }
    }
}

extension KeyboardShortcuts.Shortcut {
    /// Atalhos de captura do próprio macOS que o Shotport quer substituir.
    var collidesWithSystemScreenshot: Bool {
        let m = modifiers.intersection([.command, .shift, .option, .control])
        return (m == [.command, .shift] || m == [.command, .shift, .control]) && [.three, .four, .five].contains(key)
    }
}

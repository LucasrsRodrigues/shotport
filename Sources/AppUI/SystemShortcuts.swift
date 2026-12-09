import Foundation
import KeyboardShortcuts

/// Atalhos de captura do próprio macOS (Ajustes do Sistema › Teclado › Capturas de Tela).
/// Ficam em `com.apple.symbolichotkeys`; sem registro = padrão de fábrica (ligado).
public enum SystemShortcuts {
    /// id do symbolic hotkey → tecla e se tem ⌃ (variante "para a área de transferência").
    static let table: [(id: Int, key: KeyboardShortcuts.Key, control: Bool, label: String)] = [
        (28, .three, false, "⌘⇧3"), (29, .three, true, "⌃⌘⇧3"),
        (30, .four, false, "⌘⇧4"), (31, .four, true, "⌃⌘⇧4"),
        (184, .five, false, "⌘⇧5"),
    ]

    /// Lê o estado ligado/desligado de cada atalho do sistema. Injetável para teste.
    static func enabledIDs(from hotkeys: [String: Any]?) -> Set<Int> {
        Set(table.map(\.id).filter { id in
            guard let entry = hotkeys?[String(id)] as? [String: Any] else { return true }
            return (entry["enabled"] as? Bool) ?? ((entry["enabled"] as? Int).map { $0 != 0 } ?? true)
        })
    }

    public static func currentHotkeys() -> [String: Any]? {
        UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
            ?? (CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any])
    }

    /// Atalhos do Shotport que o macOS também usa agora (os dois responderiam).
    public static func conflicts(shortcuts: [KeyboardShortcuts.Shortcut], hotkeys: [String: Any]? = currentHotkeys()) -> [String] {
        let on = enabledIDs(from: hotkeys)
        return table.filter { row in
            on.contains(row.id) && shortcuts.contains { s in
                let m = s.modifiers.intersection([.command, .shift, .option, .control])
                return s.key == row.key && m == (row.control ? [.command, .shift, .control] : [.command, .shift])
            }
        }.map(\.label)
    }

    @MainActor
    public static func currentConflicts() -> [String] {
        conflicts(shortcuts: CaptureAction.allCases.compactMap { KeyboardShortcuts.getShortcut(for: $0.shortcutName) })
    }
}

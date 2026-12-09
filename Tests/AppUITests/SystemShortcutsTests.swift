import KeyboardShortcuts
import Testing
@testable import AppUI

@Suite struct SystemShortcutsTests {
    let mine = [KeyboardShortcuts.Shortcut(.four, modifiers: [.command, .shift]), KeyboardShortcuts.Shortcut(.five, modifiers: [.command, .shift])]

    @Test func missingEntriesMeanFactoryOn() {
        #expect(SystemShortcuts.conflicts(shortcuts: mine, hotkeys: [:]) == ["⌘⇧4", "⌘⇧5"])
    }

    @Test func disabledInSystemSettings() {
        let off: [String: Any] = ["30": ["enabled": false], "184": ["enabled": 0]]
        #expect(SystemShortcuts.conflicts(shortcuts: mine, hotkeys: off).isEmpty)
        #expect(SystemShortcuts.conflicts(shortcuts: mine, hotkeys: ["30": ["enabled": false]]) == ["⌘⇧5"])
    }

    @Test func otherShortcutsNeverConflict() {
        let alt = [KeyboardShortcuts.Shortcut(.four, modifiers: [.option, .shift])]
        #expect(SystemShortcuts.conflicts(shortcuts: alt, hotkeys: [:]).isEmpty)
    }
}

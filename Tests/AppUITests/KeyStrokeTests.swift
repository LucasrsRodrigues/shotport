import AppKit
import Testing
@testable import AppUI

@Suite struct KeyStrokeTests {
    @Test func modifiersInMacOrder() {
        let k = KeyStroke.make(flags: [.command, .shift, .control], key: "K")
        #expect(k.caps == ["⌃", "⇧", "⌘", "K"])
        #expect(k.hasModifier)
    }

    @Test func shiftAloneIsNotAShortcut() {
        #expect(!KeyStroke.make(flags: [.shift], key: "A").hasModifier)
        #expect(KeyStroke.make(flags: [.option], key: "A").hasModifier)
    }

    @Test func specialKeys() {
        #expect(KeyStroke.name(keyCode: 36, chars: "\r") == "↩")
        #expect(KeyStroke.name(keyCode: 49, chars: " ") == "Espaço")
        #expect(KeyStroke.name(keyCode: 0, chars: "a") == "A")
        #expect(KeyStroke.name(keyCode: 999, chars: "\u{7}") == nil)
    }
}

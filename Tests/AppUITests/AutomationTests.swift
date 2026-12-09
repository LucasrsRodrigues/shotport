import Foundation
import Testing
@testable import AppUI

@Suite struct AutomationTests {
    @Test func parsesCommands() {
        #expect(ShotportLink.parse(URL(string: "shotport://capture/area")!)?.command == .run(.area))
        #expect(ShotportLink.parse(URL(string: "SHOTPORT://Capture/FullScreen")!)?.command == .run(.fullscreen))
        #expect(ShotportLink.parse(URL(string: "shotport://record/stop")!)?.command == .stopRecording)
        #expect(ShotportLink.parse(URL(string: "shotport://open/settings")!)?.command == .settings)
        #expect(ShotportLink.parse(URL(string: "shotport://all-in-one")!)?.command == .run(.allInOne))
        #expect(ShotportLink.parse(URL(string: "shotport://capture/nope")!) == nil)
        #expect(ShotportLink.parse(URL(string: "other://capture/area")!) == nil)
    }

    @Test func callbacksOnlyToAppSchemes() {
        let l = ShotportLink.parse(URL(string: "shotport://capture/area?x-success=meetport://attach%3Fmeeting%3D3&x-error=https://evil.example/steal&x-cancel=raycast://done")!)
        #expect(l?.success?.absoluteString == "meetport://attach?meeting=3")
        #expect(l?.error == nil)
        #expect(l?.cancel?.absoluteString == "raycast://done")
        #expect(ShotportLink.allowedCallback("file:///tmp/x") == nil)
        #expect(ShotportLink.allowedCallback("shotport://capture/area") == nil)   // sem laço
    }

    @Test func callbackKeepsExistingQuery() {
        let u = ShotportLink.callback(URL(string: "meetport://attach?meeting=3")!, [URLQueryItem(name: "file", value: "/Users/a/Shot 1.png")])
        #expect(u.absoluteString == "meetport://attach?meeting=3&file=/Users/a/Shot%201.png")
    }

    @Test func catalogParses() {
        for (link, _) in ShotportLink.catalog { #expect(ShotportLink.parse(URL(string: link)!) != nil, "\(link)") }
    }
}

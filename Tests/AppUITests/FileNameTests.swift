import Foundation
import Testing
@testable import AppUI

@Suite struct FileNameTests {
    let date: Date = {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 8; c.hour = 14; c.minute = 32; c.second = 10
        return Calendar(identifier: .gregorian).date(from: c)!
    }()

    @Test func defaultTemplateMatchesFigma() {
        #expect(FileNameTemplate(FileNameTemplate.default).render(date: date, app: "Safari", mode: "Área", calendar: Calendar(identifier: .gregorian))
                == "Shotport 2026-12-08 às 14.32.10")
    }

    @Test func allTokens() {
        let n = FileNameTemplate("{app} - {mode} {date}").render(date: date, app: "Safari", mode: "Área", calendar: Calendar(identifier: .gregorian))
        #expect(n == "Safari - Área 2026-12-08")
    }

    @Test func problems() {
        #expect(FileNameTemplate("  ").problem == .empty)
        #expect(FileNameTemplate("Foto {data}").problem == .unknownToken("{data}"))
        #expect(FileNameTemplate("a/b").problem == .invalidCharacter("/"))
        #expect(FileNameTemplate("Shot {time").problem == .unknownToken("{time"))
        #expect(FileNameTemplate("Shot {time}").problem == nil)
    }

    @Test func invalidTemplateFallsBackToDefault() {
        #expect(FileNameTemplate("x {nope}").render(date: date, app: nil, mode: "", calendar: Calendar(identifier: .gregorian)).hasPrefix("Shotport 2026-12-08"))
    }

    @Test func uniqueNameAddsCounter() {
        let folder = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/a.png", "/tmp/x/a 2.png"]
        #expect(FileNameTemplate.uniqueURL(in: folder, name: "a", ext: "png", exists: { taken.contains($0.path) }).lastPathComponent == "a 3.png")
    }

    @MainActor @Test func preferencesDefaults() {
        let p = Preferences(defaults: UserDefaults(suiteName: "test.\(UUID())")!)
        #expect(p.showQuickAccess && p.copyToClipboard && !p.shutterSound)
        #expect(p.imageFormat == .png && p.fileNameTemplate == FileNameTemplate.default && p.historyRetentionDays == 30)
    }
}

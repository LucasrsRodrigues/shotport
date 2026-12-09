import CoreGraphics
import Foundation
import Testing
@testable import AppUI

@MainActor @Suite struct HistoryTests {
    func tempStore() -> (HistoryStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shotport-hist-\(UUID())")
        return (HistoryStore(dir: dir), dir)
    }

    func file(_ name: String) -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())/\(name).png")
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(repeating: 7, count: 1000).write(to: u)
        return u
    }

    @Test func addPersistsAndReloads() {
        let (s, dir) = tempStore()
        s.add(file: file("Shotport A"), thumbnail: nil, app: "Safari", mode: "Área", pixelSize: CGSize(width: 1440, height: 900))
        #expect(s.items.count == 1 && s.totalBytes == 1000)
        let again = HistoryStore(dir: dir)
        #expect(again.items.first?.name == "Shotport A" && again.items.first?.app == "Safari")
        #expect(FileManager.default.fileExists(atPath: again.fileURL(again.items[0]).path))
    }

    @Test func pruneKeepsPinnedAndRecent() {
        let (s, _) = tempStore()
        let now = Date()
        s.add(file: file("velha"), thumbnail: nil, app: nil, mode: "Área", pixelSize: .zero, date: now.addingTimeInterval(-40 * 86_400))
        s.add(file: file("velha fixada"), thumbnail: nil, app: nil, mode: "Área", pixelSize: .zero, date: now.addingTimeInterval(-40 * 86_400))
        s.togglePin(s.items[0].id)
        s.add(file: file("nova"), thumbnail: nil, app: nil, mode: "Área", pixelSize: .zero, date: now)
        #expect(s.prune(retentionDays: 30, now: now) == 1)
        #expect(Set(s.items.map(\.name)) == ["nova", "velha fixada"])
        #expect(s.prune(retentionDays: 0, now: now.addingTimeInterval(1e9)) == 0)
    }

    @Test func searchFindsRecognizedText() {
        let (s, dir) = tempStore()
        s.add(file: file("Shotport B"), thumbnail: nil, app: "Safari", mode: "Área", pixelSize: .zero)
        #expect(s.results(.all, query: "credenciais").isEmpty)
        s.storeText(s.items[0].id, "Use client_credentials aqui\nCredenciais válidas")
        #expect(s.results(.all, query: "credenciais").count == 1)
        #expect(s.results(.all, query: "VALIDAS").count == 1)
        #expect(HistoryStore(dir: dir).items.first?.text?.contains("client_credentials") == true)
    }

    @Test func searchIgnoresAccentsAndCase() {
        let (s, _) = tempStore()
        s.add(file: file("Gravação do menu"), thumbnail: nil, app: "Xcode", mode: "Área", pixelSize: .zero)
        s.add(file: file("Outra"), thumbnail: nil, app: "Safari", mode: "Janela", pixelSize: .zero)
        #expect(s.results(.all, query: "GRAVACAO").map(\.name) == ["Gravação do menu"])
        #expect(s.results(.app("Safari"), query: "").count == 1)
        #expect(s.results(.all, query: "janela").map(\.name) == ["Outra"])
    }

    @Test func sectionsTodayYesterdayDate() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 15))!
        func item(_ daysAgo: Double) -> HistoryItem {
            HistoryItem(id: UUID(), name: "x", ext: "png", kind: .image, date: now.addingTimeInterval(-daysAgo * 86_400), app: nil, mode: "", width: 1, height: 1, bytes: 1)
        }
        let s = HistoryStore.sections([item(0), item(0.1), item(1), item(5)], now: now, calendar: cal)
        #expect(s.map(\.title) == ["Hoje", "Ontem", "3 de dezembro de 2026"])
        #expect(s[0].items.count == 2)
    }

    @Test func badges() {
        var i = HistoryItem(id: UUID(), name: "x", ext: "mp4", kind: .video, date: Date(), app: nil, mode: "", width: 1, height: 1, bytes: 1, duration: 42)
        #expect(i.badge == "MP4 · 0:42")
        i.kind = .image; i.ext = "jpg"
        #expect(i.badge == "JPEG")
    }
}

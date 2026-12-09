import CoreGraphics
import Foundation
import Recording
import Testing
@testable import Studio

@Suite struct StudioProjectTests {
    func project() -> StudioProject { StudioProject(videoPath: "/tmp/x.mp4", duration: 10, size: CGSize(width: 1600, height: 1000), fps: 60) }

    @Test func cutsMapTime() {
        var p = project()
        p.split(at: 2); p.split(at: 4)
        #expect(p.pieces.count == 3)
        p.toggleCut(p.pieces[1])
        #expect(p.kept == [.init(0, 2), .init(4, 10)])
        #expect(p.keptDuration == 8)
        #expect(p.sourceTime(1) == 1)
        #expect(p.sourceTime(3) == 5)
        #expect(p.outputTime(3) == nil)
        #expect(p.outputTime(5) == 3)
        p.toggleCut(p.pieces[1])
        #expect(p.cuts.isEmpty)
    }

    @Test func cannotCutEverything() {
        var p = project()
        p.toggleCut(p.pieces[0])
        #expect(p.cuts.isEmpty)
    }

    @Test func autoZoomFromClicksKeepsManual() {
        var p = project()
        p.addZoom(at: 7)
        var tel = RecordingTelemetry(size: CGSize(width: 800, height: 500))
        tel.clicks = [.init(t: 1, x: 100, y: 100, button: .left), .init(t: 1.5, x: 120, y: 90, button: .left)]
        p.regenerateAutoZoom(tel)
        #expect(p.zooms.count == 2)
        #expect(p.zooms.filter(\.manual).count == 1)
        p.intensity = 2.6
        p.regenerateAutoZoom(tel)
        #expect(p.zooms.first { !$0.manual }?.scale == 2.6)
    }

    @Test func canvasAndVideoRect() {
        var p = project()
        p.format = .vertical
        #expect(p.canvasSize == CGSize(width: 900, height: 1600))
        p.padding = 0
        let r = p.videoRect(in: p.canvasSize)
        #expect(abs(r.width - 900) < 0.5)
        #expect(abs(r.midY - 800) < 0.5)
    }

    @Test func roundTrip() throws {
        var p = project()
        p.split(at: 3); p.addZoom(at: 5)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("p-\(UUID()).shotport")
        try p.save(to: url)
        #expect(try StudioProject.load(url) == p)
    }
}

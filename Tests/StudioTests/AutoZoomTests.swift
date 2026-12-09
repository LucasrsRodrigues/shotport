import Foundation
import Testing
@testable import Studio

@Suite struct AutoZoomTests {
    @Test func nearbyClicksMergeIntoOneSegment() {
        let clicks = [ClickEvent(t: 2, x: 0.3, y: 0.3), ClickEvent(t: 3, x: 0.4, y: 0.3), ClickEvent(t: 10, x: 0.8, y: 0.7)]
        let segs = AutoZoom.segments(clicks: clicks, duration: 20)
        #expect(segs.count == 2)
        #expect(segs[0].start == 1.4 && segs[0].end == 5)
        #expect(segs[1].end == 12)
    }

    @Test func cameraIsCriticallyDampedAndStaysInFrame() {
        let segs = [ZoomSegment(start: 1, end: 4, scale: 2)]
        let cursor = stride(from: 0.0, through: 6, by: 1.0 / 60).map { CursorSample(t: $0, x: 0.95, y: 0.05) }
        let path = CameraPath(segments: segs, cursor: cursor, duration: 6, fps: 60)
        let c = path.comfort(segments: segs)
        #expect(c.maxOvershoot < 0.001)
        for s in path.states {
            let h = 0.5 / s.scale
            #expect(s.cx >= h - 1e-9 && s.cx <= 1 - h + 1e-9 && s.cy >= h - 1e-9)
        }
        #expect(path.state(atFrame: 0) == .identity)
        #expect(abs(path.state(atFrame: 3 * 60).scale - 2) < 0.02)     // já chegou no zoom
        #expect(abs(path.states.last!.scale - 1) < 0.01)               // e voltou
    }

    @Test func springMatchesClosedForm() {
        var s = SpringSimulator(stiffness: 36, damping: 12, mass: 1)
        s.reset(position: 0)
        let r = s.step(toward: 1, deltaTime: 0.5)
        // x(t) = 1 − (1 + ωt)e^(−ωt), ω = 6
        #expect(abs(r.position - (1 - 4 * exp(-3.0))) < 1e-9)
    }
}

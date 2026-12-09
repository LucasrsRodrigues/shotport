import CoreGraphics
import Testing
@testable import Capture

@Suite struct GeometryTests {
    let retina = DisplayInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
    let external = DisplayInfo(id: 2, frame: CGRect(x: 1512, y: -200, width: 1920, height: 1080), scale: 1)

    @Test func flipIsItsOwnInverse() {
        let r = CGRect(x: 10, y: 20, width: 300, height: 200)
        #expect(ScreenGeometry.flip(ScreenGeometry.flip(r, mainScreenHeight: 982), mainScreenHeight: 982) == r)
        #expect(ScreenGeometry.flip(r, mainScreenHeight: 982).minY == CGFloat(762))
    }

    @Test func picksDisplayWithLargestOverlap() {
        let r = CGRect(x: 1400, y: 100, width: 400, height: 100)   // 112 pt no Retina, 288 no externo
        #expect(ScreenGeometry.display(for: r, in: [retina, external])?.id == 2)
        #expect(ScreenGeometry.display(for: CGRect(x: -500, y: 0, width: 10, height: 10), in: [retina, external]) == nil)
    }

    @Test func sourceRectIsLocalAndPixelAligned() {
        let r = CGRect(x: 1600.3, y: -150.7, width: 100.2, height: 50.1)
        let s = ScreenGeometry.sourceRect(for: r, on: external)
        #expect(s == CGRect(x: 88, y: 49, width: 101, height: 51))
        let h = ScreenGeometry.sourceRect(for: CGRect(x: 10.25, y: 10.75, width: 20.1, height: 5), on: retina)
        #expect(h.minX == 10 && h.minY == 10.5 && h.maxX == 30.5 && h.maxY == 16)
        #expect(ScreenGeometry.pixelSize(of: h, scale: 2) == (41, 11))
    }

    @Test func selectionIsClippedToItsDisplay() {
        let s = ScreenGeometry.sourceRect(for: CGRect(x: 1400, y: 0, width: 400, height: 100), on: external)
        #expect(s.minX == 0 && s.width == 288)
    }
}

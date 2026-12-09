import CoreGraphics
import Testing
@testable import Annotation

@Suite struct MeasureTests {
    @Test func shiftLocksToDominantAxis() {
        #expect(Measure.rect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 110, y: 30), straight: true) == CGRect(x: 10, y: 10, width: 100, height: 0))
        #expect(Measure.rect(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 40, y: 10), straight: false) == CGRect(x: 40, y: 10, width: 10, height: 70))
    }

    @Test func distancesUseNearestGuide() {
        let r = CGRect(x: 100, y: 50, width: 200, height: 100)
        let d = Measure.distances(r, in: CGSize(width: 1000, height: 600), guidesX: [40, 80, 900], guidesY: [500])
        #expect(d == Measure.Distances(left: 20, top: 50, right: 600, bottom: 350))
    }

    @Test func pointsDivideByScale() {
        #expect(Measure.format(496, unit: .px, scale: 2) == "496")
        #expect(Measure.format(496, unit: .pt, scale: 2) == "248")
        #expect(Measure.format(495, unit: .pt, scale: 2) == "247,5")
    }

    @Test func rulerStepGrowsWhenZoomedOut() {
        #expect(Measure.rulerStep(zoom: 1) == 100)
        #expect(Measure.rulerStep(zoom: 0.25) == 250)
        #expect(Measure.rulerStep(zoom: 8) == 10)
        #expect(Measure.hex(r: 253, g: 186, b: 116) == "#FDBA74")
    }
}

import CoreGraphics
import Testing
@testable import AppUI

@Suite struct SelectionTests {
    @Test func dragAnyDirection() {
        let r = SelectionGeometry.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 40, y: 20), ratio: nil, lockRatio: false, fromCenter: false)
        #expect(r == CGRect(x: 40, y: 20, width: 60, height: 80))
    }

    @Test func shiftMakesSquare() {
        let r = SelectionGeometry.drag(from: .zero, to: CGPoint(x: 50, y: 120), ratio: nil, lockRatio: true, fromCenter: false)
        #expect(r == CGRect(x: 0, y: 0, width: 120, height: 120))
    }

    @Test func ratioAndCenter() {
        let r = SelectionGeometry.drag(from: CGPoint(x: 500, y: 500), to: CGPoint(x: 660, y: 510), ratio: 16.0 / 9, lockRatio: false, fromCenter: true)
        #expect(r.width == 320 && abs(r.height - 180) < 0.001 && r.midX == 500 && r.midY == 500)
    }

    @Test func resizeEdgesAndFlip() {
        let base = CGRect(x: 100, y: 100, width: 200, height: 100)
        #expect(SelectionGeometry.resize(base, handle: .right, to: CGPoint(x: 350, y: 0), ratio: nil, fromCenter: false) == CGRect(x: 100, y: 100, width: 250, height: 100))
        // Arrastar a alça esquerda além da direita inverte sem quebrar.
        #expect(SelectionGeometry.resize(base, handle: .left, to: CGPoint(x: 340, y: 0), ratio: nil, fromCenter: false) == CGRect(x: 300, y: 100, width: 40, height: 100))
    }

    @Test func resizeCornerKeepsRatio() {
        let base = CGRect(x: 0, y: 0, width: 160, height: 90)
        let r = SelectionGeometry.resize(base, handle: .bottomRight, to: CGPoint(x: 320, y: 100), ratio: 16.0 / 9, fromCenter: false)
        #expect(r.origin == .zero && r.width == 320 && abs(r.height - 180) < 0.001)
        let l = SelectionGeometry.resize(base, handle: .topLeft, to: CGPoint(x: -160, y: 0), ratio: 16.0 / 9, fromCenter: false)
        #expect(l.maxX == 160 && abs(l.maxY - 90) < 0.001 && l.width == 320)
    }

    @Test func fixedPixelPresetOnRetina() {
        let r = SelectionGeometry.apply(.hd720, to: CGRect(x: 0, y: 0, width: 1000, height: 1000), scale: 2)
        #expect(r.size == CGSize(width: 640, height: 360) && r.midX == 500)
    }

    @Test func ratioCycleWraps() {
        var a = AspectRatio.free
        for _ in AspectRatio.allCases { a = a.next }
        #expect(a == .free)
    }

    @Test func handleHitArea() {
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 311, y: 111), in: r) == nil)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 309, y: 191), in: r) == .bottomRight)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 200, y: 95), in: r) == .top)
    }

    @Test func hudGoesAboveWhenNoRoom() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 680, height: 52)
        #expect(SelectionGeometry.hudOrigin(size: size, selection: CGRect(x: 400, y: 200, width: 400, height: 300), screen: screen).y == 512)
        #expect(SelectionGeometry.hudOrigin(size: size, selection: CGRect(x: 400, y: 400, width: 400, height: 480), screen: screen) == CGPoint(x: 260, y: 336))
    }

    @Test func clampKeepsSize() {
        let r = SelectionGeometry.clampMove(CGRect(x: 1400, y: -20, width: 100, height: 50), into: CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(r == CGRect(x: 1340, y: 0, width: 100, height: 50))
    }
}

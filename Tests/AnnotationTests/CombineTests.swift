import CoreGraphics
import Testing
@testable import Annotation

@Suite struct CombineTests {
    let sizes = [CGSize(width: 400, height: 300), CGSize(width: 200, height: 100), CGSize(width: 300, height: 200)]

    func spec(_ l: CombineSpec.Layout, _ a: CombineSpec.Align = .center) -> CombineSpec {
        var s = CombineSpec(); s.layout = l; s.align = a; s.spacing = 10; s.padding = 20; s.scale = 1; return s
    }

    @Test func sideBySideCentersVertically() {
        let (canvas, f) = Combine.layout(sizes, spec: spec(.side))
        #expect(canvas == CGSize(width: 20 + 400 + 10 + 200 + 10 + 300 + 20, height: 340))
        #expect(f[0] == CGRect(x: 20, y: 20, width: 400, height: 300))
        #expect(f[1] == CGRect(x: 430, y: 120, width: 200, height: 100))
        #expect(f[2].minX == 640 && f[2].minY == 70)
    }

    @Test func stackAlignsToEnd() {
        let (canvas, f) = Combine.layout(sizes, spec: spec(.stack, .end))
        #expect(canvas == CGSize(width: 440, height: 20 + 300 + 10 + 100 + 10 + 200 + 20))
        #expect(f[1] == CGRect(x: 220, y: 330, width: 200, height: 100))
    }

    @Test func gridUsesTwoColumns() {
        let (canvas, f) = Combine.layout(sizes, spec: spec(.grid, .start))
        // colunas 400 e 200; linhas 300 e 200
        #expect(canvas == CGSize(width: 20 + 400 + 10 + 200 + 20, height: 20 + 300 + 10 + 200 + 20))
        #expect(f[1].origin == CGPoint(x: 430, y: 20))
        #expect(f[2].origin == CGPoint(x: 20, y: 330))
    }

    @Test func renderHasCanvasSize() throws {
        let imgs = sizes.map { s -> CGImage in
            let c = CGContext(data: nil, width: Int(s.width), height: Int(s.height), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(origin: .zero, size: s)); return c.makeImage()!
        }
        let out = try #require(Combine.render(imgs, spec: spec(.side)))
        #expect(out.width == 960 && out.height == 340)
        let small = try #require(Combine.render(imgs, spec: spec(.side), maxSide: 480))
        #expect(small.width == 480 && small.height == 170)
    }
}

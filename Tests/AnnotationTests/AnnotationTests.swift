import CoreGraphics
import Foundation
import Testing
@testable import Annotation

@Suite struct AnnotationTests {
    /// Imagem branca opaca w × h.
    func white(_ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// Cor (r, g, b) do pixel em (x, y) com y para baixo.
    func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        var d = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &d, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
        return (Int(d[0]), Int(d[1]), Int(d[2]))
    }

    @Test func rectDrawsWhereExpected() {
        var a = Annotation(kind: .rect); a.start = CGPoint(x: 20, y: 30); a.end = CGPoint(x: 120, y: 80); a.shadow = false; a.width = 6
        var m = Markup(); m.annotations = [a]
        let out = Renderer().render(image: white(200, 120), markup: m)!
        #expect(out.width == 200 && out.height == 120)
        let edge = pixel(out, 70, 30), inside = pixel(out, 70, 55)
        #expect(edge.0 > 200 && edge.1 < 100)       // vermelho na borda de cima (y para baixo)
        #expect(inside == (255, 255, 255))
    }

    @Test func cropChangesOutputAndOffsets() {
        var a = Annotation(kind: .rect); a.start = CGPoint(x: 50, y: 50); a.end = CGPoint(x: 90, y: 90); a.shadow = false
        var m = Markup(); m.annotations = [a]; m.crop = CGRect(x: 40, y: 40, width: 100, height: 60)
        let out = Renderer().render(image: white(200, 120), markup: m)!
        #expect(out.width == 100 && out.height == 60)
        #expect(pixel(out, 30, 10).1 < 100)           // borda em (50,50) da original → (10,10)…(50,10)
    }

    @Test func backgroundLayoutWithAspectAndAlignment() {
        var m = Markup(scale: 2); var bg = Background(fill: .solid(RGBA(0x000000))); bg.padding = 50; bg.aspect = .square
        m.background = bg
        let lay = Renderer.layout(imageSize: CGSize(width: 400, height: 200), markup: m)
        #expect(lay.output == CGSize(width: 600, height: 600))
        #expect(lay.content == CGRect(x: 100, y: 200, width: 400, height: 200))
        m.background!.alignY = 0
        #expect(Renderer.layout(imageSize: CGSize(width: 400, height: 200), markup: m).content.minY == 100)
    }

    @Test func balanceCentersOpaquePart() {
        var m = Markup(scale: 1); m.background = Background(fill: .transparent); m.background!.padding = 10
        // Parte opaca deslocada para a esquerda: x 0…80 de uma imagem de 100.
        let lay = Renderer.layout(imageSize: CGSize(width: 100, height: 50), markup: m, opaqueBounds: CGRect(x: 0, y: 0, width: 80, height: 50))
        #expect(lay.output == CGSize(width: 100, height: 70))
        #expect(lay.content.minX == 10)
    }

    @Test func hitTesting() {
        var r = Annotation(kind: .rect); r.start = CGPoint(x: 0, y: 0); r.end = CGPoint(x: 100, y: 100); r.width = 4
        #expect(r.hit(CGPoint(x: 50, y: 1), tol: 3))
        #expect(!r.hit(CGPoint(x: 50, y: 50), tol: 3))           // retângulo é só a borda
        var arrow = Annotation(kind: .arrow); arrow.start = .zero; arrow.end = CGPoint(x: 100, y: 0)
        #expect(arrow.hit(CGPoint(x: 50, y: 4), tol: 3) && !arrow.hit(CGPoint(x: 50, y: 20), tol: 3))
        var m = Markup(); m.annotations = [r, arrow]
        #expect(m.hit(CGPoint(x: 50, y: 0), tol: 3)?.kind == .arrow)  // a de cima ganha
    }

    @Test func handlesAndConstraints() {
        var a = Annotation(kind: .line); a.start = .zero; a.end = CGPoint(x: 100, y: 0)
        a.drag(.end, to: CGPoint(x: 100, y: 90), constrain: true)
        #expect(abs(a.end.x - a.end.y) < 0.001)                   // 45°
        var r = Annotation(kind: .rect); r.start = .zero; r.end = CGPoint(x: 50, y: 50)
        r.drag(.corner(2), to: CGPoint(x: 80, y: 120), constrain: true)
        #expect(r.rect == CGRect(x: 0, y: 0, width: 120, height: 120))
        var arrow = Annotation(kind: .arrow); arrow.start = .zero; arrow.end = CGPoint(x: 100, y: 0)
        arrow.drag(.control, to: CGPoint(x: 50, y: 40), constrain: false)
        let mid = arrow.handles.first { $0.0 == .control }!.1
        #expect(abs(mid.x - 50) < 0.001 && abs(mid.y - 40) < 0.001)  // a alça fica onde soltou
    }

    @Test func counterNumbering() {
        var m = Markup()
        #expect(m.nextCounter == 1)
        var c = Annotation(kind: .counter); c.number = 3; m.annotations = [c]
        #expect(m.nextCounter == 4)
    }

    @Test func pixelateHidesDetail() {
        // Listras pretas/brancas de 1 px somem depois de pixelar.
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); for x in stride(from: 0, to: 64, by: 2) { ctx.fill(CGRect(x: x, y: 0, width: 1, height: 64)) }
        var p = Annotation(kind: .pixelate); p.start = .zero; p.end = CGPoint(x: 64, y: 64)
        var m = Markup(); m.annotations = [p]
        let out = Renderer().render(image: ctx.makeImage()!, markup: m)!
        let a = pixel(out, 10, 10).0, b = pixel(out, 11, 10).0
        #expect(abs(a - b) < 10)
    }

    @Test func markupRoundTripsAsJSON() throws {
        var m = Markup(scale: 2)
        var t = Annotation(kind: .text); t.text = "Use client_credentials aqui"; t.textStyle = .bubble
        m.annotations = [t]; m.background = Background.presets[1]; m.crop = CGRect(x: 1, y: 2, width: 3, height: 4)
        let back = try JSONDecoder().decode(Markup.self, from: JSONEncoder().encode(m))
        #expect(back == m)
    }
}

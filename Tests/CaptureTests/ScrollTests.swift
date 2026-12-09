import CoreGraphics
import Testing
@testable import Capture

/// Página sintética com cabeçalho e rodapé fixos; os quadros são janelas dela em posições
/// conhecidas. A junção tem que reconstruir a página pixel a pixel.
enum SyntheticPage {
    static func page(width: Int, height: Int, seed: UInt64 = 7) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var rng = seed
        func rnd() -> Double { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Double(rng >> 11) / Double(1 << 53) }
        var y = 20
        while y < height - 20 {
            // "linhas de texto": blocos cinza de largura aleatória, às vezes um card colorido
            if rnd() < 0.12 {
                ctx.setFillColor(CGColor(red: rnd(), green: rnd(), blue: rnd(), alpha: 1))
                let h = 40 + Int(rnd() * 120)
                ctx.fill(CGRect(x: 40, y: y, width: width - 80, height: h)); y += h + 24
            } else {
                var x = 40
                while x < width - 80 {
                    let w = 20 + Int(rnd() * 90)
                    ctx.setFillColor(CGColor(gray: 0.15 + rnd() * 0.5, alpha: 1))
                    ctx.fill(CGRect(x: x, y: y, width: min(w, width - 40 - x), height: 12)); x += w + 8
                }
                y += 12 + 10 + Int(rnd() * 8)
            }
        }
        return ctx.makeImage()!
    }

    /// Quadro de altura `h` mostrando a página a partir da linha `top` (de cima), com faixas fixas.
    static func frame(of page: CGImage, top: Int, height h: Int, header: Int, footer: Int) -> CGImage {
        let w = page.width
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        // CGContext: origem embaixo. A linha `top` da página vai para a linha 0 (de cima) do quadro.
        ctx.draw(page, in: CGRect(x: 0, y: h - (page.height - top), width: w, height: page.height))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: h - header, width: w, height: header))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 10, y: h - header + 10, width: 60, height: 8))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: footer))
        return ctx.makeImage()!
    }

    /// Resultado esperado: cabeçalho, página de `header` até o fim visível, rodapé.
    static func pixelsDiffer(_ a: CGImage, _ b: CGImage) -> Int {
        guard a.width == b.width, a.height == b.height else { return -1 }
        let da = normalized(a), db = normalized(b)
        var diff = 0
        for i in stride(from: 0, to: da.count, by: 4) where da[i] != db[i] || da[i + 1] != db[i + 1] || da[i + 2] != db[i + 2] { diff += 1 }
        return diff
    }

    static func normalized(_ img: CGImage) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &buf, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return buf
    }
}

@Suite struct ScrollTests {
    @Test(arguments: [ScrollOffset.Method.rows, .auto])
    func reconstructsPageWithStickyHeaderAndFooter(method: ScrollOffset.Method) throws {
        let page = SyntheticPage.page(width: 800, height: 6000)
        let H = 700, header = 64, footer = 48
        var tops = [0]
        var rng: UInt64 = 3
        while tops.last! < page.height - H {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            tops.append(min(page.height - H, tops.last! + 20 + Int(rng >> 33) % 400))
        }
        let session = ScrollSession(method: method)
        for t in tops { session.add(SyntheticPage.frame(of: page, top: t, height: H, header: header, footer: footer)) }

        // Esperado: cabeçalho + página [header, fim - footer) + rodapé  → altura = page.height
        let expected = SyntheticPage.frame(of: page, top: 0, height: page.height, header: header, footer: footer)
        let image = try #require(session.image)
        #expect(session.stats.failed == 0)
        #expect(image.height == expected.height)
        #expect(SyntheticPage.pixelsDiffer(image, expected) == 0)
    }

    @Test func rowMatchFindsExactOffsetAndDirection() {
        let page = SyntheticPage.page(width: 600, height: 3000)
        let a = SyntheticPage.frame(of: page, top: 500, height: 600, header: 40, footer: 0)
        let b = SyntheticPage.frame(of: page, top: 731, height: 600, header: 40, footer: 0)
        let fixed = FixedRegions(header: 40, footer: 0)
        #expect(ScrollOffset.rowMatch(from: a, to: b, ignoring: fixed) == 231)
        #expect(ScrollOffset.rowMatch(from: b, to: a, ignoring: fixed) == -231)
    }

    @Test func identicalFramesAreNoChange() {
        let page = SyntheticPage.page(width: 400, height: 2000)
        let f = SyntheticPage.frame(of: page, top: 100, height: 500, header: 0, footer: 0)
        let s = ScrollSession()
        s.add(f)
        if case .noChange = s.add(f) {} else { Issue.record("esperava noChange") }
    }

    @Test func transposeSwapsAxes() throws {
        let page = SyntheticPage.page(width: 300, height: 200)
        let t = try #require(Transpose.image(page))
        #expect(t.width == 200 && t.height == 300)
        let a = SyntheticPage.normalized(page), b = SyntheticPage.normalized(t)
        for (x, y) in [(0, 0), (45, 21), (299, 199), (120, 77)] {
            let pa = (y * 300 + x) * 4, pb = (x * 200 + y) * 4
            #expect(Array(a[pa..<pa + 4]) == Array(b[pb..<pb + 4]))
        }
        #expect(SyntheticPage.pixelsDiffer(try #require(Transpose.image(t)), page) == 0)
    }

    /// Página larga rolada para a direita, com barras fixas à esquerda e à direita.
    @Test func reconstructsHorizontalScroll() throws {
        let tall = SyntheticPage.page(width: 500, height: 4000)
        let W = 900, side = 50, other = 30
        var lefts = [0]
        while lefts.last! < tall.height - W { lefts.append(min(tall.height - W, lefts.last! + 137 + lefts.count * 13)) }
        let session = ScrollSession(axis: .horizontal)
        for l in lefts {
            let vertical = SyntheticPage.frame(of: tall, top: l, height: W, header: side, footer: other)
            session.add(try #require(Transpose.image(vertical)))
        }
        let expected = try #require(Transpose.image(SyntheticPage.frame(of: tall, top: 0, height: tall.height, header: side, footer: other)))
        let image = try #require(session.image)
        #expect(session.stats.failed == 0)
        #expect(image.width == expected.width && image.height == expected.height)
        #expect(SyntheticPage.pixelsDiffer(image, expected) == 0)
    }
}

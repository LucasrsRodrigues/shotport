import AppKit
import CoreGraphics
import Testing
@testable import Capture

@Suite struct TranslationLayoutTests {
    @Test func groupsParagraphLinesAndKeepsTitleAndColumnsApart() {
        let lines: [(String, CGRect)] = [
            ("Getting started", CGRect(x: 40, y: 20, width: 300, height: 40)),        // título (maior)
            ("To authenticate, create a", CGRect(x: 40, y: 90, width: 420, height: 22)),
            ("client ID in the dash-", CGRect(x: 40, y: 116, width: 380, height: 22)),
            ("board and exchange it.", CGRect(x: 40, y: 142, width: 370, height: 22)),
            ("Sidebar note", CGRect(x: 700, y: 92, width: 160, height: 22)),          // outra coluna, mesma altura
            ("Rate limits", CGRect(x: 40, y: 230, width: 160, height: 26)),           // longe: outro bloco
        ]
        let b = TranslationLayout.group(lines)
        #expect(b.count == 4)
        #expect(b[0].text == "Getting started")
        #expect(b[1].text == "To authenticate, create a client ID in the dashboard and exchange it.")
        #expect(b[1].lines == 3)
        #expect(b[1].rect == CGRect(x: 40, y: 90, width: 420, height: 74))
        #expect(b[2].text == "Sidebar note")
        #expect(b[3].text == "Rate limits")
    }

    @Test func fontShrinksForLongerText() {
        let box = CGSize(width: 200, height: 24)
        let short = TranslationLayout.fittingFontSize("Hello", in: box, start: 18)
        let long = TranslationLayout.fittingFontSize("Uma frase bem mais comprida que não cabe numa linha só", in: box, start: 18)
        #expect(short == 18)
        #expect(long < 18 && long >= 6)
    }

    @Test func renderCoversBlockWithSampledBackground() throws {
        // Fundo azul-escuro com um "texto" branco; o rótulo traduzido tem que manter o azul em volta.
        let W = 400, H = 120
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.15, blue: 0.4, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 40, y: 50, width: 200, height: 20))
        let img = ctx.makeImage()!
        let block = TextBlock(text: "Hello", rect: CGRect(x: 40, y: 50, width: 200, height: 20), lineHeight: 20)
        let (bg, fg) = Pixels(img).colors(around: block.rect)
        #expect(abs(bg.components![2] - 0.4) < 0.02)
        #expect(fg.components![0] > 0.95)
        let out = try #require(TranslationLayout.render(img, blocks: [block], translations: ["Olá"]))
        #expect(out.width == W && out.height == H)
        // O meio do retângulo branco agora é fundo (azul) ou texto, não mais todo branco.
        let p = Pixels(out)
        var white = 0
        for x in stride(from: 120, to: 240, by: 4) where p.rgb(x, 60).0 > 240 { white += 1 }
        #expect(white < 20)
    }
}

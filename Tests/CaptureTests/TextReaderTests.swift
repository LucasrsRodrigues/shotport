import AppKit
import CoreImage
import Testing
@testable import Capture

@Suite struct TextReaderTests {
    static func render(_ lines: [String], size: CGSize = CGSize(width: 900, height: 300)) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.setFillColor(.white); ctx.fill(CGRect(origin: .zero, size: size))
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        for (i, l) in lines.enumerated() {
            NSAttributedString(string: l, attributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: 30, y: size.height - 70 - CGFloat(i) * 70))
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    @Test func readsLinesInOrder() async {
        let r = await TextReader.read(Self.render(["Captura de tela", "Shotport 2026"]))
        #expect(r.lines.count == 2)
        #expect(r.lines.first?.contains("Captura") == true)
        #expect(r.lines.last?.contains("2026") == true)
    }

    @Test func blankImageHasNoText() async {
        let r = await TextReader.read(Self.render([]))
        #expect(r.isEmpty)
    }

    @Test func readsQRCode() async {
        let f = CIFilter(name: "CIQRCodeGenerator")!
        f.setValue("https://shotport.app".data(using: .utf8), forKey: "inputMessage")
        let qr = f.outputImage!.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let ci = CIContext()
        let padded = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -60, dy: -60)))
        let img = ci.createCGImage(padded, from: padded.extent)!
        let r = await TextReader.read(img)
        #expect(r.codes == ["https://shotport.app"])
    }

    @Test func mergesSameRowColumns() {
        let a = TextReader.Line(text: "Nome", box: CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.05))
        let b = TextReader.Line(text: "Valor", box: CGRect(x: 0.6, y: 0.805, width: 0.2, height: 0.05))
        let c = TextReader.Line(text: "Total", box: CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.05))
        #expect(TextReader.arrange([c, b, a]) == ["Nome Valor", "Total"])
    }
}

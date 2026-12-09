import AppKit
import CoreGraphics
import Vision

/// Um parágrafo (ou título) reconhecido na imagem, em pixels com origem no canto de cima.
public struct TextBlock: Sendable, Equatable {
    public var text: String
    public var rect: CGRect
    /// Altura média de uma linha do bloco (≈ 1,2 × o tamanho da fonte).
    public var lineHeight: CGFloat
    public var lines: Int

    public init(text: String, rect: CGRect, lineHeight: CGFloat, lines: Int = 1) {
        self.text = text; self.rect = rect; self.lineHeight = lineHeight; self.lines = lines
    }
}

/// Tradução de área (tela 14): onde está cada bloco de texto e como desenhar a versão traduzida
/// por cima, com a cor de fundo amostrada. A tradução em si (Translation da Apple) fica no AppUI.
public enum TranslationLayout {
    /// Lê as linhas com posição (Vision, no Mac) e agrupa em parágrafos.
    public static func blocks(in image: CGImage) async -> [TextBlock] {
        await withCheckedContinuation { (cont: CheckedContinuation<[TextBlock], Never>) in
            DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: blocksSync(in: image)) }
        }
    }

    public static func blocksSync(in image: CGImage) -> [TextBlock] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        let W = CGFloat(image.width), H = CGFloat(image.height)
        let lines: [(String, CGRect)] = (req.results ?? []).compactMap { o in
            guard let s = o.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
            let b = o.boundingBox   // normalizado, origem embaixo
            return (s, CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H))
        }
        return group(lines)
    }

    /// Junta linhas consecutivas do mesmo parágrafo: logo abaixo da anterior, altura parecida e
    /// alinhadas na mesma coluna. Colunas lado a lado continuam separadas.
    public static func group(_ lines: [(String, CGRect)]) -> [TextBlock] {
        struct Open { var block: TextBlock; var last: CGRect }
        var open: [Open] = []
        for (text, r) in lines.sorted(by: { $0.1.minY < $1.1.minY }) {
            let idx = open.indices.reversed().first { i in
                let last = open[i].last
                let h = max(last.height, r.height)
                let gap = r.minY - last.maxY
                let similar = r.height / last.height > 0.75 && r.height / last.height < 1.33
                let sameColumn = abs(r.minX - last.minX) < h * 1.5
                    || (r.minX < last.maxX && r.maxX > last.minX && abs(r.minX - open[i].block.rect.minX) < h * 3)
                return gap > -h * 0.3 && gap < h * 0.9 && similar && sameColumn
            }
            if let i = idx {
                var b = open[i].block
                b.text = join(b.text, text)
                b.rect = b.rect.union(r)
                b.lineHeight = (b.lineHeight * CGFloat(b.lines) + r.height) / CGFloat(b.lines + 1)
                b.lines += 1
                open[i].block = b
                open[i].last = r
            } else {
                open.append(Open(block: TextBlock(text: text, rect: r, lineHeight: r.height), last: r))
            }
        }
        return open.map(\.block).sorted { abs($0.rect.minY - $1.rect.minY) > 4 ? $0.rect.minY < $1.rect.minY : $0.rect.minX < $1.rect.minX }
    }

    /// "pala-" + "vra" → "palavra"; o resto ganha um espaço.
    static func join(_ a: String, _ b: String) -> String {
        if a.hasSuffix("-"), let f = b.first, f.isLowercase { return String(a.dropLast()) + b }
        return a + " " + b
    }

    // MARK: Desenho

    /// A imagem original com cada bloco coberto por um rótulo da cor do fundo e o texto traduzido
    /// no mesmo lugar, encolhendo a fonte se a tradução for mais longa.
    public static func render(_ image: CGImage, blocks: [TextBlock], translations: [String]) -> CGImage? {
        let W = image.width, H = image.height
        let px = Pixels(image)
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
        // Origem no canto de cima, como os retângulos dos blocos.
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
        let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        defer { NSGraphicsContext.restoreGraphicsState() }
        let pad = max(2, (blocks.map(\.lineHeight).min() ?? 8) * 0.15)
        for (b, t) in zip(blocks, translations) where !t.isEmpty {
            let (bg, fg) = px.colors(around: b.rect)
            let area = b.rect.insetBy(dx: -pad, dy: -pad)
            ctx.setFillColor(bg)
            ctx.addPath(CGPath(roundedRect: area, cornerWidth: pad, cornerHeight: pad, transform: nil)); ctx.fillPath()
            let size = fittingFontSize(t, in: CGSize(width: area.width, height: area.height + pad), start: b.lineHeight / 1.2)
            let style = NSMutableParagraphStyle(); style.lineBreakMode = .byWordWrapping
            let weight: NSFont.Weight = b.lines == 1 && b.lineHeight > 1.4 * median(blocks.map(\.lineHeight)) ? .semibold : .regular
            let attr = NSAttributedString(string: t, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: NSColor(cgColor: fg) ?? .black, .paragraphStyle: style,
            ])
            attr.draw(with: CGRect(x: b.rect.minX, y: b.rect.minY - pad * 0.5, width: b.rect.width + pad, height: area.height + pad * 2),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        return ctx.makeImage()
    }

    /// Maior fonte (até `start`) em que o texto quebrado cabe no retângulo; nunca abaixo de 6 px.
    public static func fittingFontSize(_ text: String, in box: CGSize, start: CGFloat) -> CGFloat {
        var size = max(6, start)
        while size > 6 {
            let r = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size)])
                .boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
            if r.height <= box.height { break }
            size -= max(0.5, size * 0.06)
        }
        return max(6, size)
    }

    static func median(_ v: [CGFloat]) -> CGFloat { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
}

/// Pixels RGBA de uma imagem para amostrar cores (fundo do bloco e cor do texto).
struct Pixels {
    let w: Int, h: Int
    let buf: [UInt8]

    init(_ img: CGImage) {
        w = img.width; h = img.height
        var b = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        buf = b
    }

    func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let i = (min(h - 1, max(0, y)) * w + min(w - 1, max(0, x))) * 4
        return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
    }

    /// Fundo = mediana do anel logo fora do bloco; texto = média dos pixels de dentro que mais
    /// diferem do fundo (ou preto/branco pelo contraste, se não houver).
    func colors(around r: CGRect) -> (CGColor, CGColor) {
        let x0 = Int(r.minX) - 3, x1 = Int(r.maxX) + 3, y0 = Int(r.minY) - 3, y1 = Int(r.maxY) + 3
        var ring: [(Int, Int, Int)] = []
        let stepX = max(1, (x1 - x0) / 60), stepY = max(1, (y1 - y0) / 20)
        for x in stride(from: x0, through: x1, by: stepX) { ring.append(rgb(x, y0)); ring.append(rgb(x, y1)) }
        for y in stride(from: y0, through: y1, by: stepY) { ring.append(rgb(x0, y)); ring.append(rgb(x1, y)) }
        func med(_ k: KeyPath<(Int, Int, Int), Int>) -> Int { ring.map { $0[keyPath: k] }.sorted()[ring.count / 2] }
        let bg = (med(\.0), med(\.1), med(\.2))
        var sum = (0, 0, 0), n = 0
        let sx = max(1, Int(r.width) / 80), sy = max(1, Int(r.height) / 30)
        for y in stride(from: Int(r.minY), to: Int(r.maxY), by: sy) {
            for x in stride(from: Int(r.minX), to: Int(r.maxX), by: sx) {
                let p = rgb(x, y)
                if abs(p.0 - bg.0) + abs(p.1 - bg.1) + abs(p.2 - bg.2) > 160 { sum.0 += p.0; sum.1 += p.1; sum.2 += p.2; n += 1 }
            }
        }
        let lum = (0.299 * Double(bg.0) + 0.587 * Double(bg.1) + 0.114 * Double(bg.2)) / 255
        let fg: (Int, Int, Int) = n > 0 ? (sum.0 / n, sum.1 / n, sum.2 / n) : (lum > 0.5 ? (20, 20, 22) : (245, 245, 247))
        func c(_ t: (Int, Int, Int)) -> CGColor { CGColor(srgbRed: CGFloat(t.0) / 255, green: CGFloat(t.1) / 255, blue: CGFloat(t.2) / 255, alpha: 1) }
        return (c(bg), c(fg))
    }
}

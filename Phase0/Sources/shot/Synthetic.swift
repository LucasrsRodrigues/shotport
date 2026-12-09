import AVFoundation
import CoreGraphics
import Foundation
import Studio

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

struct RNG { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) } }

/// Página longa parecida com um site/documento: texto, títulos, cards, blocos de código.
func syntheticPage(width: Int, height: Int, seed: UInt64) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: sRGB, bitmapInfo: bgra)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var r = RNG(s: seed)
    var y = 30
    let m = width / 20
    while y < height - 30 {
        let k = r.next()
        if k < 0.08 {          // card com gradiente
            let h = 80 + Int(r.next() * 200)
            let g = CGGradient(colorsSpace: sRGB, colors: [CGColor(red: r.next(), green: r.next(), blue: r.next(), alpha: 1), CGColor(red: r.next(), green: r.next(), blue: r.next(), alpha: 1)] as CFArray, locations: nil)!
            ctx.saveGState(); ctx.clip(to: CGRect(x: m, y: y, width: width - 2 * m, height: h))
            ctx.drawLinearGradient(g, start: CGPoint(x: m, y: y), end: CGPoint(x: width - m, y: y + h), options: [])
            ctx.restoreGState(); y += h + 30
        } else if k < 0.14 {   // bloco de código
            let lines = 3 + Int(r.next() * 8)
            ctx.setFillColor(CGColor(gray: 0.95, alpha: 1)); ctx.fill(CGRect(x: m, y: y, width: width - 2 * m, height: lines * 22 + 20))
            for l in 0..<lines {
                var x = m + 16
                while x < width - 2 * m, r.next() > 0.15 {
                    let w = 8 * (2 + Int(r.next() * 10))
                    ctx.setFillColor(CGColor(red: 0.2 + r.next() * 0.6, green: 0.2 + r.next() * 0.4, blue: 0.3 + r.next() * 0.6, alpha: 1))
                    ctx.fill(CGRect(x: x, y: y + 12 + l * 22, width: w, height: 11)); x += w + 8
                }
            }
            y += lines * 22 + 44
        } else if k < 0.2 {    // título
            ctx.setFillColor(CGColor(gray: 0.08, alpha: 1)); ctx.fill(CGRect(x: m, y: y + 8, width: Int(Double(width - 2 * m) * (0.3 + r.next() * 0.4)), height: 22)); y += 54
        } else {               // linha de texto
            var x = m
            let end = width - m - Int(r.next() * Double(width / 4))
            while x < end {
                let w = 14 + Int(r.next() * 70)
                ctx.setFillColor(CGColor(gray: 0.25 + r.next() * 0.3, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: min(w, end - x), height: 10)); x += w + 7
            }
            y += 24
        }
    }
    return ctx.makeImage()!
}

/// Janela de `h` linhas da página a partir de `top`, com cabeçalho e rodapé fixos.
func scrollFrame(page: CGImage, top: Int, height h: Int, header: Int, footer: Int) -> CGImage {
    let w = page.width
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB, bitmapInfo: bgra)!
    ctx.draw(page, in: CGRect(x: 0, y: h - (page.height - top), width: w, height: page.height))
    if header > 0 {
        ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)); ctx.fill(CGRect(x: 0, y: h - header, width: w, height: header))
        ctx.setFillColor(CGColor(red: 0.85, green: 0.47, blue: 0.02, alpha: 1)); ctx.fill(CGRect(x: 20, y: h - header + header / 3, width: 120, height: header / 3))
    }
    if footer > 0 { ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: footer)) }
    return ctx.makeImage()!
}

func normalizedBytes(_ img: CGImage) -> [UInt8] {
    var buf = [UInt8](repeating: 0, count: img.width * img.height * 4)
    let ctx = CGContext(data: &buf, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4, space: sRGB, bitmapInfo: bgra)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    return buf
}

/// Linhas que diferem entre duas imagens (−1 se o tamanho não bate).
func differingRows(_ a: CGImage, _ b: CGImage) -> Int {
    guard a.width == b.width, a.height == b.height else { return -1 }
    let da = normalizedBytes(a), db = normalizedBytes(b)
    let bpr = a.width * 4
    var rows = 0
    for y in 0..<a.height where da[(y * bpr)..<((y + 1) * bpr)] != db[(y * bpr)..<((y + 1) * bpr)] { rows += 1 }
    return rows
}

// MARK: - Vídeo de demonstração

struct DemoEvents: Codable { var duration: Double; var fps: Double; var cursor: [CursorSample]; var clicks: [ClickEvent] }

/// "Gravação de tela" sintética: app com barra lateral, conteúdo que rola de vez em quando,
/// cursor que anda entre alvos e clica. Gera o .mov (H.264) e os eventos (cursor e cliques).
func makeDemo(to url: URL, seconds: Double, width: Int = 1920, height: Int = 1080, fps: Double = 60) async throws -> DemoEvents {
    let page = syntheticPage(width: width - 300, height: height * 6, seed: 42)
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
    ])
    writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)

    var r = RNG(s: 9)
    // Roteiro: alvos a cada ~2,5 s, clique em parte deles; rolagens suaves de vez em quando.
    var targets: [(t: Double, x: Double, y: Double, click: Bool)] = [(0, 0.5, 0.5, false)]
    var t = 1.0
    while t < seconds { targets.append((t, 0.2 + r.next() * 0.7, 0.15 + r.next() * 0.75, r.next() < 0.6)); t += 1.5 + r.next() * 2.5 }
    var cursor: [CursorSample] = [], clicks: [ClickEvent] = []
    let n = Int(seconds * fps)
    var scroll = 0.0
    for i in 0..<n {
        let t = Double(i) / fps
        let k = targets.lastIndex { $0.t <= t } ?? 0
        let a = targets[k], b = k + 1 < targets.count ? targets[k + 1] : a
        // anda nos primeiros 0,6 s do intervalo (ease in-out) e para no alvo
        let move = min(1, max(0, (t - a.t) / 0.6))
        let e = move < 0.5 ? 2 * move * move : 1 - pow(-2 * move + 2, 2) / 2
        let prev = k > 0 ? targets[k - 1] : a
        let x = prev.x + (a.x - prev.x) * e, y = prev.y + (a.y - prev.y) * e
        _ = b
        cursor.append(CursorSample(t: t, x: x, y: y))
        if a.click, abs(t - (a.t + 0.7)) < 0.5 / fps { clicks.append(ClickEvent(t: t, x: x, y: y)) }
        if Int(t) % 7 == 3 { scroll += 6 }

        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: sRGB, bitmapInfo: bgra)!
        ctx.setFillColor(CGColor(gray: 0.93, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: height))
        for j in 0..<10 { ctx.setFillColor(CGColor(gray: 0.55, alpha: 1)); ctx.fill(CGRect(x: 40, y: height - 120 - j * 40, width: 160, height: 10)) }
        let top = min(Double(page.height - height), scroll)
        ctx.draw(page, in: CGRect(x: 300, y: height - (page.height - Int(top)), width: page.width, height: page.height))
        // cursor (seta) e anel de clique
        let cx = x * Double(width), cy = Double(height) - y * Double(height)
        if a.click, t >= a.t + 0.7, t < a.t + 1.0 {
            ctx.setStrokeColor(CGColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 1)); ctx.setLineWidth(4)
            let rr = 10 + (t - a.t - 0.7) * 80; ctx.strokeEllipse(in: CGRect(x: cx - rr, y: cy - rr, width: 2 * rr, height: 2 * rr))
        }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.move(to: CGPoint(x: cx, y: cy)); ctx.addLine(to: CGPoint(x: cx, y: cy - 26)); ctx.addLine(to: CGPoint(x: cx + 18, y: cy - 19)); ctx.closePath(); ctx.fillPath()
        CVPixelBufferUnlockBaseAddress(pb!, [])
        adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return DemoEvents(duration: seconds, fps: fps, cursor: cursor, clicks: clicks)
}

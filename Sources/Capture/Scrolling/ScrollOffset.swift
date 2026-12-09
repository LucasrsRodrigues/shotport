// Parte Vision adaptada do Capso (https://github.com/lzhgus/Capso), Copyright (c) 2026 lzhgus,
// licença MIT. A busca por linhas (`rowMatch`) é do Shotport. Ver THIRD_PARTY.md.
import CoreGraphics
import Vision

/// Linhas que não se movem enquanto a página rola (barra de abas, rodapé fixo).
public struct FixedRegions: Equatable, Sendable {
    public var header = 0
    public var footer = 0

    public init(header: Int = 0, footer: Int = 0) {
        self.header = header
        self.footer = footer
    }

    public static func detect(frame1: CGImage, frame2: CGImage) -> FixedRegions {
        FixedRegions(
            header: HeaderDetector.detectHeaderHeight(frame1: frame1, frame2: frame2),
            footer: HeaderDetector.detectFooterHeight(frame1: frame1, frame2: frame2)
        )
    }

    func scrollingArea(in frame: CGImage) -> CGRect? {
        let rect = CGRect(x: 0, y: header, width: frame.width, height: frame.height - header - footer)
        return rect.height > 0 ? rect : nil
    }
}

/// Quantas linhas de pixel `later` está rolado para baixo em relação a `earlier`.
public enum ScrollOffset {
    public enum Method: String, Sendable, CaseIterable {
        /// `VNTranslationalImageRegistrationRequest` (o que o Capso usa).
        case vision
        /// Assinatura de cada linha + melhor sobreposição. Conteúdo de tela rolado é idêntico
        /// pixel a pixel, então isso costuma ser exato e mais rápido; falha em vídeo/animação.
        case rows
        /// `rows` e, se não houver confiança, `vision`.
        case auto
    }

    public static func measure(from earlier: CGImage, to later: CGImage, ignoring fixed: FixedRegions, method: Method) -> Int? {
        switch method {
        case .vision: vision(from: earlier, to: later, ignoring: fixed)
        case .rows: rowMatch(from: earlier, to: later, ignoring: fixed)
        case .auto: rowMatch(from: earlier, to: later, ignoring: fixed) ?? vision(from: earlier, to: later, ignoring: fixed)
        }
    }

    public static func vision(from earlier: CGImage, to later: CGImage, ignoring fixed: FixedRegions) -> Int? {
        guard let area = fixed.scrollingArea(in: earlier),
              let a = earlier.cropping(to: area),
              let b = later.cropping(to: area) else { return nil }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: a)
        do { try VNImageRequestHandler(cgImage: b, options: [:]).perform([request]) } catch { return nil }
        guard let observation = request.results?.first else { return nil }
        return Int(observation.alignmentTransform.ty.rounded())
    }

    /// Mínimo de linhas "com conteúdo" que precisam coincidir para aceitar um deslocamento.
    static let minInformativeRows = 24
    /// Fração das linhas com conteúdo na sobreposição que precisa bater.
    static let minMatchRatio = 0.97

    public static func rowMatch(from earlier: CGImage, to later: CGImage, ignoring fixed: FixedRegions) -> Int? {
        guard let area = fixed.scrollingArea(in: earlier),
              let a = RowSignatures(image: earlier, rows: area),
              let b = RowSignatures(image: later, rows: area) else { return nil }
        let n = a.hashes.count
        guard n == b.hashes.count, n > minInformativeRows else { return nil }

        // Linha i de `later` corresponde à linha i + d de `earlier` quando a página desceu d linhas.
        var best: (offset: Int, matches: Int, ratio: Double)?
        for d in -(n - minInformativeRows)...(n - minInformativeRows) {
            var matches = 0, informative = 0
            let lo = max(0, -d), hi = min(n, n - d)
            var i = lo
            while i < hi {
                if b.informative[i] {
                    informative += 1
                    if a.hashes[i + d] == b.hashes[i] { matches += 1 }
                }
                i += 1
            }
            guard informative >= minInformativeRows else { continue }
            let ratio = Double(matches) / Double(informative)
            if ratio >= minMatchRatio, matches > (best?.matches ?? 0) {
                best = (d, matches, ratio)
            }
        }
        return best?.offset
    }
}

/// Uma assinatura por linha de pixel (amostra de colunas) e se a linha tem conteúdo
/// (linhas lisas, como fundo branco, batem em qualquer posição e não contam como evidência).
struct RowSignatures {
    var hashes: [UInt64]
    var informative: [Bool]

    init?(image: CGImage, rows: CGRect) {
        let width = image.width
        guard let data = image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return nil }
        let bpr = image.bytesPerRow, bpp = image.bitsPerPixel / 8
        guard bpp >= 3 else { return nil }
        let first = Int(rows.minY), count = Int(rows.height)
        let samples = min(width, 256)
        let step = max(1, width / samples)
        hashes = []; informative = []
        hashes.reserveCapacity(count); informative.reserveCapacity(count)
        for r in first..<(first + count) {
            var h: UInt64 = 0xcbf29ce484222325
            let base = r * bpr
            let p0 = Int(ptr[base]) | Int(ptr[base + 1]) << 8 | Int(ptr[base + 2]) << 16
            var varied = false
            var c = 0
            while c < width {
                let o = base + c * bpp
                let px = UInt64(ptr[o]) | UInt64(ptr[o + 1]) << 8 | UInt64(ptr[o + 2]) << 16
                h = (h ^ px) &* 0x100000001b3
                if !varied, Int(px) != p0 { varied = true }
                c += step
            }
            hashes.append(h)
            informative.append(varied)
        }
    }
}

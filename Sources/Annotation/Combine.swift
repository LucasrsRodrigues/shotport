import CoreGraphics
import Foundation

/// Combinar capturas (tela 15): várias imagens lado a lado, empilhadas ou em grade, sobre o
/// mesmo fundo do editor. Tudo em pixels; espaço e margem vêm em pontos × `scale`.
public struct CombineSpec: Codable, Equatable, Sendable {
    public enum Layout: String, Codable, CaseIterable, Sendable {
        case side = "Lado a lado", stack = "Empilhado", grid = "Grade"
    }
    public enum Align: String, Codable, CaseIterable, Sendable {
        case start, center, end
    }

    public var layout: Layout = .side
    /// 0…64 pt entre as capturas.
    public var spacing: Double = 24
    public var align: Align = .center
    /// Margem do fundo em pontos (0 com fundo transparente fica justo nas capturas).
    public var padding: Double = 36
    public var background: Background = Background.presets[1]
    /// Pixels por ponto da saída (a maior escala entre as capturas).
    public var scale: Double = 2

    public init() {}

    public static let maxImages = 12

    /// Rótulo do alinhamento conforme o eixo (topo/centro/base ou esquerda/centro/direita).
    public func alignTitle(_ a: Align) -> String {
        switch (layout == .stack, a) {
        case (false, .start): "Topo"
        case (false, .center): "Centro"
        case (false, .end): "Base"
        case (true, .start): "Esquerda"
        case (true, .center): "Centro"
        case (true, .end): "Direita"
        }
    }
}

public enum Combine {
    /// Posição de cada imagem (origem no canto de cima) e o tamanho total da tela, já com margem.
    public static func layout(_ sizes: [CGSize], spec: CombineSpec) -> (canvas: CGSize, frames: [CGRect]) {
        guard !sizes.isEmpty else { return (.zero, []) }
        let gap = (spec.spacing * spec.scale).rounded()
        let pad = (spec.padding * spec.scale).rounded()
        // Linhas de imagens: uma linha (lado a lado), uma por imagem (empilhado) ou duas colunas.
        let rows: [[Int]] = switch spec.layout {
        case .side: [Array(sizes.indices)]
        case .stack: sizes.indices.map { [$0] }
        case .grid: stride(from: 0, to: sizes.count, by: 2).map { Array($0..<min($0 + 2, sizes.count)) }
        }
        var frames = Array(repeating: CGRect.zero, count: sizes.count)
        if spec.layout == .grid {
            // Grade: colunas com a largura da maior imagem da coluna, linhas com a altura da maior da linha.
            let colW = (0..<2).map { c in rows.compactMap { $0.count > c ? sizes[$0[c]].width : nil }.max() ?? 0 }
            var y = pad
            for row in rows {
                let rowH = row.map { sizes[$0].height }.max() ?? 0
                var x = pad
                for (c, i) in row.enumerated() {
                    let s = sizes[i]
                    frames[i] = CGRect(x: x + offset(colW[c] - s.width, spec.align), y: y + offset(rowH - s.height, spec.align), width: s.width, height: s.height)
                    x += colW[c] + gap
                }
                y += rowH + gap
            }
            let w = pad * 2 + colW.reduce(0, +) + (colW[1] > 0 ? gap : 0)
            return (CGSize(width: w, height: y - gap + pad), frames)
        }
        if spec.layout == .side {
            let h = sizes.map(\.height).max() ?? 0
            var x = pad
            for (i, s) in sizes.enumerated() {
                frames[i] = CGRect(x: x, y: pad + offset(h - s.height, spec.align), width: s.width, height: s.height)
                x += s.width + gap
            }
            return (CGSize(width: x - gap + pad, height: h + pad * 2), frames)
        }
        let w = sizes.map(\.width).max() ?? 0
        var y = pad
        for (i, s) in sizes.enumerated() {
            frames[i] = CGRect(x: pad + offset(w - s.width, spec.align), y: y, width: s.width, height: s.height)
            y += s.height + gap
        }
        return (CGSize(width: w + pad * 2, height: y - gap + pad), frames)
    }

    private static func offset(_ free: CGFloat, _ a: CombineSpec.Align) -> CGFloat {
        switch a { case .start: 0; case .center: (free / 2).rounded(); case .end: free }
    }

    /// `maxSide` > 0 reduz a saída (para a prévia ao vivo).
    public static func render(_ images: [CGImage], spec: CombineSpec, maxSide: CGFloat = 0) -> CGImage? {
        let lay = layout(images.map { CGSize(width: $0.width, height: $0.height) }, spec: spec)
        guard lay.canvas.width > 0, lay.canvas.height > 0 else { return nil }
        let k = maxSide > 0 ? min(1, maxSide / max(lay.canvas.width, lay.canvas.height)) : 1
        let W = Int((lay.canvas.width * k).rounded()), H = Int((lay.canvas.height * k).rounded())
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        // y para baixo, como o layout.
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: k, y: -k)
        let all = CGRect(origin: .zero, size: lay.canvas)
        let bg = spec.background
        switch bg.fill {
        case .solid(let c): ctx.setFillColor(c.cg); ctx.fill(all)
        case .gradient(let cs):
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cs.map(\.cg) as CFArray, locations: nil)!
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: all.maxX, y: all.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        case .transparent: break
        }
        let s = spec.scale
        let radius = bg.fill == .transparent ? 0 : bg.corner * s
        for (img, r) in zip(images, lay.frames) {
            let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if bg.shadow > 0, bg.fill != .transparent {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -18 * s * k), blur: 40 * s * k, color: CGColor(gray: 0, alpha: bg.shadow))
                ctx.addPath(path); ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            Renderer.drawImage(img, in: r, ctx: ctx)
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}

// Adaptado do Capso (https://github.com/lzhgus/Capso), Copyright (c) 2026 lzhgus, licença MIT.
// Ver THIRD_PARTY.md na raiz do Shotport.
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GIFQuality: String, Sendable, CaseIterable {
    case maximum, social, web

    var fps: Double { switch self { case .maximum: 25; case .social: 20; case .web: 15 } }
    var maxWidth: CGFloat { switch self { case .maximum: 1920; case .social: 1080; case .web: 720 } }
}

public enum GIFExportError: Error { case noVideo, readFailed, createFailed, finalizeFailed }

/// Vídeo → GIF animado com ImageIO.
///
/// Decodifica em sequência (AVAssetReader), reduz para o fps do preset e usa o intervalo real
/// entre quadros como atraso de cada quadro do GIF (gravações de tela têm buracos quando nada
/// muda). Cada quadro é copiado para memória própria: o quantizador de cor do ImageIO percorre
/// todos os quadros no `Finalize`, e memória emprestada do CVPixelBuffer derruba o processo.
public enum GIFExporter {
    public static func export(source: URL, to destination: URL, quality: GIFQuality, maxFrames: Int = 600,
                              progress: (@Sendable (Double) -> Void)? = nil) async throws -> (frames: Int, bytes: Int) {
        let asset = AVURLAsset(url: source)
        let total = try await asset.load(.duration).seconds
        guard total > 0, let track = try await asset.loadTracks(withMediaType: .video).first else { throw GIFExportError.noVideo }

        let raw = Int((total * quality.fps).rounded(.up))
        let fps = raw > maxFrames ? Double(maxFrames) / total : quality.fps
        let estimated = max(1, Int((total * fps).rounded(.up)))

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw GIFExportError.readFailed }

        try? FileManager.default.removeItem(at: destination)
        guard let dest = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString, estimated, nil) else {
            throw GIFExportError.createFailed
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)

        let interval = 1 / fps, minDelay = 0.02
        var next = 0.0, pending: CGImage?, pendingTime = 0.0, emitted = 0
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

        while reader.status == .reading, let sb = output.copyNextSampleBuffer() {
            let pts = sb.presentationTimeStamp.seconds
            guard pts.isFinite, pts >= next, let pb = sb.imageBuffer,
                  let image = standaloneImage(from: pb, maxWidth: quality.maxWidth, colorSpace: sRGB) else { continue }
            if let prev = pending { add(prev, delay: max(minDelay, pts - pendingTime), to: dest); emitted += 1 }
            pending = image; pendingTime = pts; next += interval
            progress?(min(0.99, pts / total))
        }
        if reader.status == .failed { throw GIFExportError.readFailed }
        if let last = pending { add(last, delay: max(minDelay, interval), to: dest); emitted += 1 }
        guard emitted > 0, CGImageDestinationFinalize(dest) else { throw GIFExportError.finalizeFailed }
        progress?(1)
        let bytes = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return (emitted, bytes)
    }

    private static func add(_ image: CGImage, delay: Double, to dest: CGImageDestination) {
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
        ]] as CFDictionary)
    }

    /// Cópia RGBA8 sRGB em memória própria (ver o comentário do tipo).
    static func standaloneImage(from pb: CVPixelBuffer, maxWidth: CGFloat, colorSpace: CGColorSpace) -> CGImage? {
        let sw = CVPixelBufferGetWidth(pb), sh = CVPixelBufferGetHeight(pb)
        guard sw > 0, sh > 0 else { return nil }
        let k = maxWidth > 0 && CGFloat(sw) > maxWidth ? maxWidth / CGFloat(sw) : 1
        let dw = max(1, Int((CGFloat(sw) * k).rounded())), dh = max(1, Int((CGFloat(sh) * k).rounded()))
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let sbpr = CVPixelBufferGetBytesPerRow(pb)
        guard let srcProvider = CGDataProvider(dataInfo: nil, data: base, size: sbpr * sh, releaseData: { _, _, _ in }),
              let src = CGImage(width: sw, height: sh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: sbpr, space: colorSpace,
                                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
                                provider: srcProvider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let dbpr = dw * 4, count = dbpr * dh
        guard let buf = malloc(count) else { return nil }
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: buf, width: dw, height: dh, bitsPerComponent: 8, bytesPerRow: dbpr, space: colorSpace, bitmapInfo: info) else {
            free(buf); return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: dw, height: dh))
        guard let provider = CGDataProvider(dataInfo: nil, data: buf, size: count, releaseData: { _, d, _ in free(UnsafeMutableRawPointer(mutating: d)) }) else {
            free(buf); return nil
        }
        return CGImage(width: dw, height: dh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: dbpr, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

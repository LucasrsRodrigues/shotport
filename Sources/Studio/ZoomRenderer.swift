import AVFoundation
import CoreImage
import Foundation

/// Aplica um `CameraPath` a um vídeo: lê quadro a quadro, recorta o recorte da câmera,
/// amplia de volta ao tamanho original (Core Image, GPU) e regrava em H.264.
public enum ZoomRenderer {
    public struct Result: Sendable { public var frames: Int; public var seconds: Double; public var videoDuration: Double }

    public static func render(source: URL, to destination: URL, path: CameraPath) async throws -> Result {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw GIFExportError.noVideo }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        let fps = Double(try await track.load(.nominalFrameRate))

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)

        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(size.width * size.height * Double(max(fps, 30)) * 0.1)],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw GIFExportError.readFailed }
        writer.startSession(atSourceTime: .zero)

        let ctx = CIContext(options: [.cacheIntermediates: false])
        let clock = ContinuousClock.now
        var frames = 0
        while let sb = output.copyNextSampleBuffer() {
            guard let pb = sb.imageBuffer else { continue }
            let pts = sb.presentationTimeStamp
            let cam = path.state(atFrame: Int((pts.seconds * path.fps).rounded()))
            var image = CIImage(cvPixelBuffer: pb)
            if cam.scale > 1.001 {
                let vp = cam.viewport(in: size)
                // CIImage tem origem embaixo à esquerda.
                let crop = CGRect(x: vp.minX, y: size.height - vp.maxY, width: vp.width, height: vp.height)
                image = image.cropped(to: crop)
                    .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                    .transformed(by: CGAffineTransform(scaleX: size.width / crop.width, y: size.height / crop.height))
                    .clampedToExtent().cropped(to: CGRect(origin: .zero, size: size))
            }
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            guard let pool = adaptor.pixelBufferPool else { break }
            var outPB: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outPB)
            guard let outPB else { continue }
            ctx.render(image, to: outPB)
            adaptor.append(outPB, withPresentationTime: pts)
            frames += 1
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status == .failed { throw writer.error ?? GIFExportError.finalizeFailed }
        let elapsed = ContinuousClock.now - clock
        return Result(frames: frames, seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18, videoDuration: duration)
    }
}

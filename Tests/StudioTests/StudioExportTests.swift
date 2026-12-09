import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import Studio

@Suite struct StudioExportTests {
    /// Vídeo vermelho de 2 s, 320 × 200, 30 fps.
    static func makeVideo() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("studio-src-\(UUID()).mov")
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 200])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 200])
        w.add(input)
        w.startWriting(); w.startSession(atSourceTime: .zero)
        let ctx = CIContext()
        for i in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
            ctx.render(CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 200)), to: pb!)
            ad.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await w.finishWriting()
        return url
    }

    @Test func exportsWithCutsAndFormat() async throws {
        let src = try await Self.makeVideo()
        var p = StudioProject(videoPath: src.path, duration: 2, size: CGSize(width: 320, height: 200), fps: 30)
        p.format = .square
        p.padding = 0.1
        p.split(at: 0.5); p.split(at: 1.0)
        p.toggleCut(p.pieces[1])
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("studio-out-\(UUID()).mp4")
        try await StudioComposer.exportMP4(p, telemetry: nil, to: out) { _ in }
        let asset = AVURLAsset(url: out)
        let d = try await asset.load(.duration).seconds
        #expect(abs(d - 1.5) < 0.1)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 720, height: 720))

        // O canto é fundo (não o vermelho do vídeo).
        let gen = AVAssetImageGenerator(asset: asset)
        let img = try await gen.image(at: CMTime(seconds: 0.2, preferredTimescale: 600)).image
        let data = CFDataGetBytePtr(img.dataProvider!.data!)!
        let corner = (Int(data[0]), Int(data[1]), Int(data[2]))
        #expect(!(corner.0 > 200 && corner.1 < 60 && corner.2 < 60) && !(corner.2 > 200 && corner.1 < 60 && corner.0 < 60))
    }
}

import AVFoundation
import CoreMedia
import Testing
@testable import Recording

@Suite struct PauseClockTests {
    let f = CMTime(value: 1, timescale: 60)
    func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

    @Test func pauseRemovesTheGap() {
        var c = PauseClock()
        #expect(c.videoTime(t(10), frame: f) == t(10))
        #expect(c.videoTime(t(11), frame: f) == t(11))
        c.pause()
        #expect(c.videoTime(t(12), frame: f) == nil)
        #expect(c.audioTime(t(12)) == nil)
        c.resume()
        // Áudio espera o primeiro quadro depois da pausa.
        #expect(c.audioTime(t(20)) == nil)
        let v = c.videoTime(t(20), frame: f)!
        #expect(abs((v - t(11)).seconds - f.seconds) < 0.002)
        #expect(abs((c.audioTime(t(20.5))! - v).seconds - 0.5) < 0.002)
    }

    @Test func resumeWithoutPauseChangesNothing() {
        var c = PauseClock()
        _ = c.videoTime(t(1), frame: f)
        c.resume()
        #expect(c.videoTime(t(2), frame: f) == t(2))
    }
}

@Suite struct MovieFinalizerTests {
    /// .mov de 1 s: vídeo 64×64 a 30 fps + duas faixas AAC (como a gravação com mic e áudio do sistema).
    static func makeMovie(at url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
        let a1 = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
        let a2 = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
        [v, a1, a2].forEach { $0.expectsMediaDataInRealTime = true; w.add($0) }
        #expect(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for i in 0..<30 {
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
            ad.append(pb!, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
        }
        for (k, input) in [a1, a2].enumerated() {
            for chunk in 0..<47 {
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                input.append(sine(start: chunk * 1024, freq: k == 0 ? 440 : 660))
            }
        }
        [v, a1, a2].forEach { $0.markAsFinished() }
        await w.finishWriting()
        #expect(w.status == .completed)
    }

    static func sine(start: Int, freq: Double) -> CMSampleBuffer {
        let n = 1024
        var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                               mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var fmt: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        var samples = [Float](repeating: 0, count: n * 2)
        for i in 0..<n { let x = Float(sin(2 * .pi * freq * Double(start + i) / 48_000) * 0.3); samples[2 * i] = x; samples[2 * i + 1] = x }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 8, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 8, flags: 0, blockBufferOut: &block)
        samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: n * 8) }
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: fmt!, sampleCount: n,
                                                             presentationTimeStamp: CMTime(value: Int64(start), timescale: 48_000), packetDescriptions: nil, sampleBufferOut: &sb)
        return sb!
    }

    @Test func mixesAudioIntoOneTrackAndKeepsVideo() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shotport-rec-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let mov = dir.appendingPathComponent("in.mov"), mp4 = dir.appendingPathComponent("out.mp4")
        try await Self.makeMovie(at: mov)
        #expect(try await AVURLAsset(url: mov).loadTracks(withMediaType: .audio).count == 2)
        try await MovieFinalizer.finalize(mov, to: mp4)
        let out = AVURLAsset(url: mp4)
        #expect(try await out.loadTracks(withMediaType: .audio).count == 1)
        let vt = try await out.loadTracks(withMediaType: .video)
        #expect(vt.count == 1)
        #expect(try await vt[0].load(.naturalSize) == CGSize(width: 64, height: 64))
        let d = try await out.load(.duration).seconds
        #expect(d > 0.9 && d < 1.2)
    }
}

@Suite struct TelemetryTests {
    @Test func clockSkipsPauses() {
        var c = TelemetryClock()
        #expect(c.time(at: 5) == nil)
        c.begin(at: 10)
        #expect(c.time(at: 12) == 2)
        c.pause(at: 13)
        #expect(c.time(at: 14) == nil)
        c.resume(at: 20)
        #expect(c.time(at: 21) == 4)
    }

    @Test func roundTrip() throws {
        var t = RecordingTelemetry(size: CGSize(width: 800, height: 600))
        t.cursor.append(.init(t: 0.5, x: 10, y: 20))
        t.clicks.append(.init(t: 1, x: 10, y: 20, button: .right))
        t.keys.append(.init(t: 2, text: "⌘⇧K", hasModifier: true))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tel-\(UUID()).json")
        try t.write(to: url)
        #expect(try RecordingTelemetry.read(url) == t)
    }
}

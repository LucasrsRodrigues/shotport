import AVFoundation
import Foundation

/// .mov da gravação (vídeo + até 2 faixas de áudio) → .mp4 com o vídeo copiado sem recomprimir
/// e o microfone e o áudio do sistema misturados numa faixa só (players tocam só a 1ª faixa).
public enum MovieFinalizer {
    public enum Failure: Error { case noVideo, reader, writer(String) }

    public static func finalize(_ source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let hint = try await video.load(.formatDescriptions).first

        let reader = try AVAssetReader(asset: asset)
        let vOut = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        vOut.alwaysCopiesSampleData = false
        reader.add(vOut)
        var aOut: AVAssetReaderAudioMixOutput?
        if !audio.isEmpty {
            let m = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ])
            reader.add(m)
            aOut = m
        }

        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
        vIn.transform = try await video.load(.preferredTransform)
        writer.add(vIn)
        var aIn: AVAssetWriterInput?
        if aOut != nil {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
            ])
            writer.add(a)
            aIn = a
        }
        guard reader.startReading() else { throw Failure.reader }
        guard writer.startWriting() else { throw Failure.writer(writer.error?.localizedDescription ?? "") }
        writer.startSession(atSourceTime: .zero)

        let pumps = [(vOut as AVAssetReaderOutput, vIn)] + (aOut.map { [($0 as AVAssetReaderOutput, aIn!)] } ?? [])
        await withTaskGroup(of: Void.self) { group in
            for (i, (out, input)) in pumps.enumerated() {
                let box = Pump(out: out, input: input)
                group.addTask {
                    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                        let q = DispatchQueue(label: "app.shotport.finalize.\(i)")
                        box.input.requestMediaDataWhenReady(on: q) {
                            while box.input.isReadyForMoreMediaData {
                                guard let sb = box.out.copyNextSampleBuffer() else {
                                    box.input.markAsFinished()
                                    c.resume()
                                    return
                                }
                                box.input.append(sb)
                            }
                        }
                    }
                }
            }
        }
        if reader.status == .failed { writer.cancelWriting(); throw Failure.reader }
        await writer.finishWriting()
        if writer.status != .completed { throw Failure.writer(writer.error?.localizedDescription ?? "") }
    }

    private final class Pump: @unchecked Sendable {
        let out: AVAssetReaderOutput
        let input: AVAssetWriterInput
        init(out: AVAssetReaderOutput, input: AVAssetWriterInput) { self.out = out; self.input = input }
    }
}

import AVFoundation
import Foundation

/// Sincronia A/V: instantes em que o painel do Lab fica branco (vídeo) × onde o bipe "Tink"
/// aparece em cada faixa de áudio, achado por correlação com a forma de onda do próprio som
/// (funciona mesmo com música tocando por baixo).
enum Sync {
    static func pcm(_ asset: AVAsset, _ track: AVAssetTrack) throws -> (t0: Double, s: [Float]) {
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVSampleRateKey: 48_000,
                                                                     AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1])
        r.add(o); r.startReading()
        var out: [Float] = [], t0: Double?
        while let sb = o.copyNextSampleBuffer(), let b = sb.dataBuffer {
            if t0 == nil { t0 = sb.presentationTimeStamp.seconds }
            let n = CMBlockBufferGetDataLength(b) / 4
            var d = [Float](repeating: 0, count: n); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: n * 4, destination: &d)
            out += d
        }
        return (t0 ?? 0, out)
    }

    static func template() throws -> [Float] {
        let f = try AVAudioFile(forReading: URL(fileURLWithPath: "/System/Library/Sounds/Tink.aiff"))
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        let conv = AVAudioConverter(from: f.processingFormat, to: fmt)!
        let inBuf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: inBuf)
        let outBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(f.length) * 48_000 / f.processingFormat.sampleRate) + 1024)!
        var done = false
        _ = conv.convert(to: outBuf, error: nil) { _, st in if done { st.pointee = .endOfStream; return nil }; done = true; st.pointee = .haveData; return inBuf }
        let p = outBuf.floatChannelData![0]
        return Array(UnsafeBufferPointer(start: p, count: min(Int(outBuf.frameLength), 4800)))   // 100 ms iniciais
    }

    static func flashes(_ asset: AVAsset, x: Int, y: Int) async throws -> [Double] {
        let track = try await asset.loadTracks(withMediaType: .video).first!
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        r.add(o); r.startReading()
        var out: [Double] = [], was = false
        while let sb = o.copyNextSampleBuffer() {
            guard let pb = sb.imageBuffer else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let v = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)[y * CVPixelBufferGetBytesPerRow(pb) + x * 4 + 1]
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            if v > 200, !was { out.append(sb.presentationTimeStamp.seconds) }
            was = v > 200
        }
        return out
    }

    static func report(url: URL, x: Int, y: Int) async throws -> String {
        let asset = AVURLAsset(url: url)
        let fl = try await flashes(asset, x: x, y: y)
        let tpl = try template()
        let tn = sqrt(tpl.reduce(0) { $0 + $1 * $1 })
        var lines = ["\(fl.count) flashes"]
        for (k, track) in try await asset.loadTracks(withMediaType: .audio).enumerated() {
            let (t0, s) = try pcm(asset, track)
            var deltas: [Double] = []
            for f in fl {
                let lo = max(0, Int((f - 0.3 - t0) * 48_000)), hi = min(s.count - tpl.count, Int((f + 0.6 - t0) * 48_000))
                guard hi > lo else { continue }
                var best = (i: lo, c: -1.0 as Float)
                var i = lo
                while i < hi {
                    var dot: Float = 0, e: Float = 0
                    for j in 0..<tpl.count { let v = s[i + j]; dot += v * tpl[j]; e += v * v }
                    let c = dot / (tn * sqrt(e) + 1e-9)
                    if c > best.c { best = (i, c) }
                    i += 4
                }
                if best.c > 0.3 { deltas.append((t0 + Double(best.i) / 48_000 - f) * 1000) }
            }
            let name = k == 0 ? "áudio do sistema" : "microfone"
            guard !deltas.isEmpty else { lines.append("\(name): bipe não encontrado"); continue }
            let sorted = deltas.sorted()
            let drift = (deltas.suffix(3).reduce(0, +) - deltas.prefix(3).reduce(0, +)) / Double(min(3, deltas.count))
            lines.append(String(format: "%@: bipe − flash mediana %.0f ms (%.0f a %.0f) · deriva início→fim %.0f ms · %d/%d achados",
                                name, sorted[sorted.count / 2], sorted.first!, sorted.last!, drift, deltas.count, fl.count))
        }
        return lines.joined(separator: " · ")
    }
}

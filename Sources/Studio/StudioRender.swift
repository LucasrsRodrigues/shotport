import Annotation
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Recording

/// Tudo que um quadro precisa, congelado (o compositor roda fora do MainActor).
public struct StudioScene: @unchecked Sendable {
    public let project: StudioProject
    public let path: CameraPath
    public let clicks: [RecordingTelemetry.Click]
    let telSize: CGSize
    let canvas: CGSize
    let videoRect: CGRect
    let background: CIImage

    public init(project: StudioProject, telemetry: RecordingTelemetry?) {
        self.project = project
        path = project.cameraPath(telemetry)
        clicks = project.showClicks ? (telemetry?.clicks ?? []) : []
        telSize = CGSize(width: telemetry?.width ?? project.width, height: telemetry?.height ?? project.height)
        canvas = project.canvasSize
        videoRect = project.videoRect(in: canvas)
        background = Self.background(project.background.fill, size: canvas)
    }

    static func background(_ fill: Background.Fill, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        switch fill {
        case .solid(let c):
            return CIImage(color: CIColor(cgColor: c.cg)).cropped(to: rect)
        case .gradient(let cs) where cs.count >= 2:
            // Mesmo sentido do editor de imagem: de cima à esquerda para baixo à direita.
            let g = CIFilter.linearGradient()
            g.point0 = CGPoint(x: 0, y: size.height)
            g.point1 = CGPoint(x: size.width, y: 0)
            g.color0 = CIColor(cgColor: cs.first!.cg)
            g.color1 = CIColor(cgColor: cs.last!.cg)
            return (g.outputImage ?? CIImage(color: .black)).cropped(to: rect)
        default:
            return CIImage(color: .black).cropped(to: rect)
        }
    }

    /// Um quadro do vídeo final. `source` é o quadro original; `t` em tempo do original.
    public func render(source: CIImage, at t: Double) -> CIImage {
        let size = project.videoSize
        let src = source.transformed(by: CGAffineTransform(scaleX: size.width / source.extent.width, y: size.height / source.extent.height))
        let cam = path.state(atFrame: Int((t * path.fps).rounded()))
        let vp = cam.viewport(in: size)                                     // y para baixo
        let crop = CGRect(x: vp.minX, y: size.height - vp.maxY, width: vp.width, height: vp.height)
        var video = src.cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: videoRect.width / crop.width, y: videoRect.height / crop.height))
            .transformed(by: CGAffineTransform(translationX: videoRect.minX, y: videoRect.minY))
            .cropped(to: videoRect)

        // Anéis nos cliques (400 ms), no mesmo lugar do conteúdo ampliado.
        for c in clicks where t >= c.t && t < c.t + 0.4 {
            let nx = c.x / max(telSize.width, 1) * size.width, ny = c.y / max(telSize.height, 1) * size.height
            let px = videoRect.minX + (nx - vp.minX) / vp.width * videoRect.width
            let py = videoRect.maxY - (ny - vp.minY) / vp.height * videoRect.height
            let p = (t - c.t) / 0.4
            let k = videoRect.width / size.width * cam.scale
            video = Self.ring(at: CGPoint(x: px, y: py), radius: 22 * k * (0.15 + 0.85 * (1 - pow(1 - p, 3))),
                              alpha: p < 0.6 ? 1 : (1 - p) / 0.4, right: c.button == .right, scale: k).composited(over: video)
        }

        let radius = project.background.corner * videoRect.width / max(size.width / 2, 1)   // corner em pontos da captura (2×)
        let fullBleed = project.padding < 0.001
        var out = background
        if !fullBleed, project.background.shadow > 0 {
            let k = videoRect.width / 1000
            let sh = CIFilter.roundedRectangleGenerator()
            sh.extent = videoRect.offsetBy(dx: 0, dy: -18 * k)
            sh.radius = Float(radius)
            sh.color = CIColor(red: 0, green: 0, blue: 0, alpha: project.background.shadow)
            if let s = sh.outputImage?.applyingGaussianBlur(sigma: 20 * k) { out = s.composited(over: out) }
        }
        if !fullBleed, radius > 0.5 {
            let mask = CIFilter.roundedRectangleGenerator()
            mask.extent = videoRect
            mask.radius = Float(radius)
            mask.color = .white
            let blend = CIFilter.blendWithMask()
            blend.inputImage = video
            blend.backgroundImage = out
            blend.maskImage = mask.outputImage
            out = blend.outputImage ?? video.composited(over: out)
        } else {
            out = video.composited(over: out)
        }
        return out.cropped(to: CGRect(origin: .zero, size: canvas))
    }

    private static func ring(at c: CGPoint, radius r: Double, alpha: Double, right: Bool, scale: Double) -> CIImage {
        let color = right ? CIColor(red: 0.04, green: 0.52, blue: 1, alpha: alpha) : CIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: alpha)
        let w = 3 * scale
        let g = CIFilter.radialGradient()
        g.center = c
        g.radius0 = Float(max(0, r - w))
        g.radius1 = Float(r)
        g.color0 = CIColor(red: color.red, green: color.green, blue: color.blue, alpha: alpha * 0.22)
        g.color1 = color
        let fill = (g.outputImage ?? CIImage.empty())
        // Fora do raio some (o gradiente radial repete a última cor).
        let m = CIFilter.radialGradient()
        m.center = c; m.radius0 = Float(r); m.radius1 = Float(r + 1)
        m.color0 = .white; m.color1 = .clear
        let mask = m.outputImage ?? CIImage.empty()
        let box = CGRect(x: c.x - r - 2, y: c.y - r - 2, width: 2 * r + 4, height: 2 * r + 4)
        return fill.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask]).cropped(to: box)
    }
}

// MARK: - AVFoundation

final class StudioInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let scene: StudioScene
    let trackID: CMPersistentTrackID

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, scene: StudioScene) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.scene = scene
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
    }
}

final class StudioCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    var sourcePixelBufferAttributes: [String: any Sendable]? { [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA] }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA] }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let ins = request.videoCompositionInstruction as? StudioInstruction,
              let src = request.sourceFrame(byTrackID: ins.trackID),
              let out = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "Studio", code: 1)); return
        }
        let t = ins.scene.project.sourceTime(request.compositionTime.seconds)
        let image = ins.scene.render(source: CIImage(cvPixelBuffer: src), at: t)
        context.render(image, to: out, bounds: CGRect(origin: .zero, size: ins.scene.canvas), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        request.finish(withComposedVideoFrame: out)
    }
}

public enum StudioComposer {
    public enum Failure: Error { case noVideo, export(String) }

    /// Vídeo sem os cortes + composição com fundo, formato e zoom. Serve para a prévia e para exportar.
    public static func build(_ project: StudioProject, telemetry: RecordingTelemetry?) async throws -> (AVComposition, AVVideoComposition) {
        let asset = AVURLAsset(url: project.videoURL)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let aTracks = try await asset.loadTracks(withMediaType: .audio)
        let comp = AVMutableComposition()
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.noVideo }
        let ca = aTracks.isEmpty ? nil : comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        let scale: CMTimeScale = 600
        let total = try await asset.load(.duration)
        for k in project.kept {
            let start = CMTime(seconds: k.start, preferredTimescale: scale)
            let end = CMTimeMinimum(CMTime(seconds: k.end, preferredTimescale: scale), total)
            let range = CMTimeRange(start: start, end: end)
            guard range.duration > .zero else { continue }
            try cv.insertTimeRange(range, of: vTrack, at: cursor)
            if let ca, let a = aTracks.first { try? ca.insertTimeRange(range, of: a, at: cursor) }
            cursor = cursor + range.duration
        }
        let scene = StudioScene(project: project, telemetry: telemetry)
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = StudioCompositor.self
        vc.renderSize = scene.canvas
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(24, min(60, project.fps.rounded()))))
        vc.instructions = [StudioInstruction(timeRange: CMTimeRange(start: .zero, duration: comp.duration), trackID: cv.trackID, scene: scene)]
        return (comp, vc)
    }

    /// MP4 (H.264, codificação por hardware) com o progresso de 0 a 1.
    public static func exportMP4(_ project: StudioProject, telemetry: RecordingTelemetry?, to url: URL,
                                 progress: @escaping @Sendable (Double) -> Void) async throws {
        let (comp, vc) = try await build(project, telemetry: telemetry)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw Failure.export("sem sessão") }
        session.videoComposition = vc
        try? FileManager.default.removeItem(at: url)
        struct Box: @unchecked Sendable { let s: AVAssetExportSession }
        let box = Box(s: session)
        let watcher = Task {
            for await state in box.s.states(updateInterval: 0.2) {
                if case .exporting(let p) = state { progress(p.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        do { try await session.export(to: url, as: .mp4) } catch { throw Failure.export(error.localizedDescription) }
        progress(1)
    }

    /// Picos do áudio (0…1) em `bins` partes, para a onda da linha do tempo.
    public static func waveform(_ url: URL, bins: Int) async -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let duration = try? await asset.load(.duration).seconds, duration > 0,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 8000,
        ])
        reader.add(out)
        guard reader.startReading() else { return [] }
        let perBin = max(1, Int(duration * 8000) / bins)
        var peaks = [Float](repeating: 0, count: bins)
        var n = 0
        while let sb = out.copyNextSampleBuffer(), let block = sb.dataBuffer {
            var length = 0
            var ptr: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == noErr, let ptr else { continue }
            ptr.withMemoryRebound(to: Int16.self, capacity: length / 2) { s in
                for i in 0..<(length / 2) {
                    let b = min(bins - 1, n / perBin)
                    peaks[b] = max(peaks[b], Float(abs(Int32(s[i]))) / 32768)
                    n += 1
                }
            }
        }
        let top = max(peaks.max() ?? 1, 0.05)
        return peaks.map { $0 / top }
    }
}

import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit

public struct RecordingConfig: Sendable {
    public var displayID: CGDirectDisplayID
    /// Área no monitor (pontos, relativa ao monitor, origem em cima à esquerda). `nil` = tela toda.
    public var sourceRect: CGRect?
    /// Tamanho do vídeo; a área é encaixada mantendo a proporção.
    public var maxSize = CGSize(width: 1920, height: 1080)
    public var fps = 60
    public var showsCursor = true
    public var systemAudio = true
    public var microphone = true
    /// Bits por pixel por quadro do H.264 (0,1 ≈ 12 Mb/s em 1080p60).
    public var bitsPerPixel = 0.1
    public var excludedBundleIDs: Set<String> = []
    /// Gravar só uma janela (segue a janela mesmo se ela se mover ou ficar atrás de outra).
    public var windowID: CGWindowID?
    /// Não gravar o som do próprio Shotport (o Lab desliga para medir a sincronia com um bipe).
    public var excludesOwnAudio = true
    /// Janelas do próprio app que entram no vídeo mesmo com o app excluído (câmera, cliques, teclas).
    public var includedWindowIDs: [CGWindowID] = []

    public init(displayID: CGDirectDisplayID) { self.displayID = displayID }
}

/// Números da gravação, para a prova da Fase 0 e para o aviso de problemas na UI.
public struct RecordingStats: Sendable, CustomStringConvertible {
    public var duration: Double = 0
    public var videoSize = CGSize.zero
    /// Quadros novos entregues pelo ScreenCaptureKit (status `.complete`).
    public var framesComplete = 0
    /// Quadros "nada mudou" (`.idle`), que não são gravados.
    public var framesIdle = 0
    /// Quadros que o AVAssetWriter não aceitou a tempo (o que conta como perdido).
    public var framesDropped = 0
    /// Maior intervalo entre dois quadros completos, em ms.
    public var maxFrameGapMs: Double = 0
    public var systemAudioBuffers = 0
    public var micBuffers = 0
    public var audioDropped = 0
    /// Diferença entre o fim do último áudio e o do último vídeo (s); perto de 0 = sincronizado.
    public var avEndSkew: Double = 0

    public var description: String {
        String(format: "%.1fs %dx%d · quadros %d (%.1f/s) idle %d perdidos %d · maior intervalo %.0f ms · áudio sist %d mic %d perdidos %d · fim A−V %.3fs",
               duration, Int(videoSize.width), Int(videoSize.height), framesComplete,
               duration > 0 ? Double(framesComplete) / duration : 0, framesIdle, framesDropped, maxFrameGapMs,
               systemAudioBuffers, micBuffers, audioDropped, avEndSkew)
    }
}

public enum RecordingError: Error, LocalizedError {
    case noDisplay, writer(String), notRecording, noFrames
    public var errorDescription: String? {
        switch self {
        case .noDisplay: "Monitor não encontrado."
        case .writer(let s): "Falha ao gravar o arquivo: \(s)"
        case .notRecording: "Nada sendo gravado."
        case .noFrames: "Nenhum quadro chegou."
        }
    }
}

/// SCStream (tela + áudio do sistema + microfone) → AVAssetWriter (.mov, H.264 + 2 faixas AAC).
///
/// Tudo que toca o writer roda na mesma fila serial em que o ScreenCaptureKit entrega as
/// amostras. A sessão começa no primeiro quadro de vídeo; áudio anterior a ele é descartado,
/// assim as faixas começam juntas.
public final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public let outputURL: URL
    private let queue = DispatchQueue(label: "app.shotport.recording", qos: .userInteractive)
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var sessionStart: CMTime?
    private var lastVideoPTS: CMTime = .zero
    private var lastAudioEnd: CMTime = .zero
    private var lastFrameHost: CMTime?
    private var stats = RecordingStats()
    public private(set) var streamError: Error?
    private var clock = PauseClock()
    private var mutedMic = false
    private var mutedSystem = false
    private var level: Float = 0
    private var frameDuration = CMTime(value: 1, timescale: 60)

    public init(outputURL: URL) { self.outputURL = outputURL }

    public func start(_ config: RecordingConfig) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == config.displayID }) else { throw RecordingError.noDisplay }
        let filter: SCContentFilter
        let area: CGRect
        if let wid = config.windowID, let w = content.windows.first(where: { $0.windowID == wid }) {
            filter = SCContentFilter(desktopIndependentWindow: w)
            area = CGRect(origin: .zero, size: w.frame.size)
        } else {
            // Exclui o app inteiro (não só as janelas de agora): a barra de controles aparece depois.
            let apps = content.applications.filter { config.excludedBundleIDs.contains($0.bundleIdentifier) }
            let keep = content.windows.filter { config.includedWindowIDs.contains($0.windowID) }
            filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: keep)
            area = config.sourceRect ?? CGRect(x: 0, y: 0, width: display.width, height: display.height)
        }
        let size = Self.fit(area.size, scale: CGFloat(filter.pointPixelScale), into: config.maxSize)

        let sc = SCStreamConfiguration()
        if config.windowID == nil { sc.sourceRect = area }
        sc.width = Int(size.width)
        sc.height = Int(size.height)
        sc.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        frameDuration = sc.minimumFrameInterval
        sc.queueDepth = 8
        sc.pixelFormat = kCVPixelFormatType_32BGRA
        sc.colorSpaceName = CGColorSpace.sRGB
        sc.showsCursor = config.showsCursor
        sc.capturesAudio = config.systemAudio
        sc.excludesCurrentProcessAudio = config.excludesOwnAudio
        sc.sampleRate = 48_000
        sc.channelCount = 2
        sc.captureMicrophone = config.microphone

        try setUpWriter(size: size, fps: config.fps, bitsPerPixel: config.bitsPerPixel, systemAudio: config.systemAudio, microphone: config.microphone)
        stats.videoSize = size

        let stream = SCStream(filter: filter, configuration: sc, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if config.systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if config.microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        self.stream = stream
        try await stream.startCapture()
    }

    public func stop() async throws -> RecordingStats {
        guard let stream else { throw RecordingError.notRecording }
        try? await stream.stopCapture()
        self.stream = nil
        return try await withCheckedThrowingContinuation { cont in
            queue.async { [self] in
                guard let writer, sessionStart != nil else { cont.resume(throwing: RecordingError.noFrames); return }
                writer.endSession(atSourceTime: max(lastVideoPTS, lastAudioEnd))
                videoInput?.markAsFinished(); systemInput?.markAsFinished(); micInput?.markAsFinished()
                writer.finishWriting { [self] in
                    if let w = self.writer, w.status == .failed {
                        cont.resume(throwing: RecordingError.writer(w.error?.localizedDescription ?? "?"))
                        return
                    }
                    var s = stats
                    s.duration = (lastVideoPTS - (sessionStart ?? .zero)).seconds
                    s.avEndSkew = lastAudioEnd == .zero ? 0 : (lastAudioEnd - lastVideoPTS).seconds
                    cont.resume(returning: s)
                }
            }
        }
    }

    /// Estatísticas parciais (para o contador ao vivo).
    public func snapshot() -> RecordingStats { queue.sync { stats } }

    /// Pausar: as amostras param de entrar e, ao retomar, o tempo pula a pausa (o vídeo não tem buraco).
    public func setPaused(_ paused: Bool) { queue.async { [self] in paused ? clock.pause() : clock.resume() } }
    /// Durante a gravação só dá para mudar o mudo (as fontes são escolhidas antes).
    public func setMuted(microphone: Bool, system: Bool) { queue.async { [self] in mutedMic = microphone; mutedSystem = system } }
    /// Pico de áudio recente, 0…1, para o medidor.
    public func audioLevel() -> Float { queue.sync { let l = level; level *= 0.6; return l } }
    /// Segundos gravados (sem as pausas).
    public func elapsed() -> Double { queue.sync { sessionStart.map { (lastVideoPTS - $0).seconds } ?? 0 } }

    // MARK: Writer

    private func setUpWriter(size: CGSize, fps: Int, bitsPerPixel: Double, systemAudio: Bool, microphone: Bool) throws {
        try? FileManager.default.removeItem(at: outputURL)
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov) } catch { throw RecordingError.writer(error.localizedDescription) }
        let bitrate = Int(size.width * size.height * Double(fps) * bitsPerPixel)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        videoInput = video
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
        ]
        if systemAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            a.expectsMediaDataInRealTime = true
            writer.add(a); systemInput = a
        }
        if microphone {
            let m = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            m.expectsMediaDataInRealTime = true
            writer.add(m); micInput = m
        }
        guard writer.startWriting() else { throw RecordingError.writer(writer.error?.localizedDescription ?? "startWriting") }
        self.writer = writer
    }

    // MARK: SCStreamOutput (na fila `queue`)

    public func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid, let writer, writer.status == .writing else { return }
        switch type {
        case .screen:
            guard let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
            guard status == .complete else { if status == .idle { stats.framesIdle += 1 }; return }
            guard let pts = clock.videoTime(sb.presentationTimeStamp, frame: frameDuration),
                  let out = sb.retimed(to: pts) else { return }
            if sessionStart == nil { writer.startSession(atSourceTime: pts); sessionStart = pts }
            if let prev = lastFrameHost { stats.maxFrameGapMs = max(stats.maxFrameGapMs, (pts - prev).seconds * 1000) }
            lastFrameHost = pts
            stats.framesComplete += 1
            if videoInput?.isReadyForMoreMediaData == true, videoInput?.append(out) == true { lastVideoPTS = pts }
            else { stats.framesDropped += 1 }
        case .audio, .microphone:
            if type == .microphone || !mutedSystem { level = max(level, sb.peak) }
            guard let start = sessionStart, let pts = clock.audioTime(sb.presentationTimeStamp), pts >= start else { return }
            if (type == .audio && mutedSystem) || (type == .microphone && mutedMic) { return }
            guard let out = sb.retimed(to: pts) else { return }
            let input = type == .audio ? systemInput : micInput
            if type == .audio { stats.systemAudioBuffers += 1 } else { stats.micBuffers += 1 }
            if input?.isReadyForMoreMediaData == true, input?.append(out) == true {
                lastAudioEnd = max(lastAudioEnd, pts + sb.duration)
            } else { stats.audioDropped += 1 }
        @unknown default: break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) { streamError = error }

    /// Tamanho em pixels (par, exigência do H.264) que cabe em `box` mantendo a proporção.
    static func fit(_ points: CGSize, scale: CGFloat, into box: CGSize) -> CGSize {
        let px = CGSize(width: points.width * scale, height: points.height * scale)
        let k = min(1, box.width / px.width, box.height / px.height)
        func even(_ v: CGFloat) -> CGFloat { max(2, (v * k / 2).rounded() * 2) }
        return CGSize(width: even(px.width), height: even(px.height))
    }
}

/// Relógio que esconde as pausas: depois de retomar, tudo é deslocado pelo tempo parado.
public struct PauseClock: Sendable {
    public private(set) var offset = CMTime.zero
    public private(set) var paused = false
    private var needsGap = false
    private var lastRawVideo: CMTime?

    public init() {}

    public mutating func pause() { paused = true }
    public mutating func resume() { if paused { paused = false; needsGap = true } }

    /// Tempo do quadro na gravação, ou `nil` se está pausado.
    public mutating func videoTime(_ raw: CMTime, frame: CMTime) -> CMTime? {
        guard !paused else { return nil }
        if needsGap, let last = lastRawVideo {
            // O primeiro quadro depois da pausa vem 1 quadro depois do último antes dela.
            offset = raw - last - frame + offset
            needsGap = false
        }
        lastRawVideo = raw
        return raw - offset
    }

    /// Áudio só volta depois que o primeiro quadro de vídeo acertou o deslocamento.
    public func audioTime(_ raw: CMTime) -> CMTime? {
        guard !paused, !needsGap else { return nil }
        return raw - offset
    }
}

extension CMSampleBuffer {
    func retimed(to pts: CMTime) -> CMSampleBuffer? {
        if pts == presentationTimeStamp { return self }
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: self, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &out)
        return out
    }

    /// Pico do áudio (Float32, como o ScreenCaptureKit entrega).
    var peak: Float {
        var blockBuffer: CMBlockBuffer?
        var abl = AudioBufferList()
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(self, bufferListSizeNeededOut: nil, bufferListOut: &abl,
                                                                        bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil,
                                                                        blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &blockBuffer) == noErr,
              let data = abl.mBuffers.mData else { return 0 }
        let n = Int(abl.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
        let p = data.assumingMemoryBound(to: Float.self)
        var m: Float = 0
        var i = 0
        while i < n { m = max(m, abs(p[i])); i += 8 }
        return min(1, m)
    }
}

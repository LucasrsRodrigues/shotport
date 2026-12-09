import Annotation
import CoreGraphics
import Foundation
import Recording

/// Projeto do Studio (tela 09): o vídeo original fica intocado; tudo o que se edita mora aqui e
/// é salvo em `<nome>.shotport` (JSON), então reabrir mantém zoom, cortes e fundo editáveis.
public struct StudioProject: Codable, Equatable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable {
        case landscape, square, vertical
        public var title: String { switch self { case .landscape: "Paisagem"; case .square: "Quadrado"; case .vertical: "Vertical" } }
        public var ratio: CGFloat { switch self { case .landscape: 16.0 / 9; case .square: 1; case .vertical: 9.0 / 16 } }
    }
    public enum Output: String, Codable, CaseIterable, Sendable { case mp4, gif }

    public struct Zoom: Codable, Equatable, Sendable, Identifiable {
        public var id = UUID()
        public var start: Double
        public var end: Double
        public var scale: Double
        /// `false` = gerado pelos cliques (volta a ser gerado se mudar a intensidade).
        public var manual: Bool
        public init(start: Double, end: Double, scale: Double, manual: Bool) {
            self.start = start; self.end = end; self.scale = scale; self.manual = manual
        }
    }

    public struct Range: Codable, Equatable, Hashable, Sendable {
        public var start: Double, end: Double
        public init(_ start: Double, _ end: Double) { self.start = min(start, end); self.end = max(start, end) }
        public var length: Double { end - start }
        public func contains(_ t: Double) -> Bool { t >= start && t < end }
    }

    public var version = 1
    public var videoPath: String
    public var duration: Double
    public var width: Double
    public var height: Double
    public var fps: Double

    public var format: Format = .landscape
    public var output: Output = .mp4
    public var background = Background(fill: Background.presets[1].fill)
    /// Fração do lado menor do quadro.
    public var padding: Double = 0.06
    public var showClicks = false

    public var autoZoom = true
    public var intensity: Double = 2.0
    /// 0 = câmera rápida, 1 = bem suave.
    public var smoothness: Double = 0.5
    public var followCursor = true
    public var zooms: [Zoom] = []

    /// Pontos de divisão (S) e trechos cortados (sempre entre duas divisões ou as pontas).
    public var splits: [Double] = []
    public var cuts: [Range] = []

    public init(videoPath: String, duration: Double, size: CGSize, fps: Double) {
        self.videoPath = videoPath
        self.duration = duration
        width = size.width; height = size.height
        self.fps = fps
        background.padding = 0
        background.corner = 12
        background.shadow = 0.4
    }

    public var videoSize: CGSize { CGSize(width: width, height: height) }
    public var videoURL: URL { URL(fileURLWithPath: videoPath) }

    // MARK: Zoom automático

    /// Refaz os trechos automáticos a partir dos cliques e da digitação (os manuais ficam).
    public mutating func regenerateAutoZoom(_ tel: RecordingTelemetry?) {
        zooms.removeAll { !$0.manual }
        guard autoZoom, let tel else { return }
        var events = tel.clicks.map { CursorSample(t: $0.t, x: $0.x, y: $0.y) }
        // Digitação (sem atalhos) também chama o zoom, no lugar onde o cursor estava.
        for k in tel.keys where !k.hasModifier {
            if let c = tel.cursor.last(where: { $0.t <= k.t }) { events.append(CursorSample(t: k.t, x: c.x, y: c.y)) }
        }
        var opts = AutoZoom.Options()
        opts.scale = intensity
        let auto = AutoZoom.segments(clicks: events, duration: duration, options: opts)
            .filter { s in !zooms.contains { $0.start < s.end && s.start < $0.end } }
            .map { Zoom(start: $0.start, end: $0.end, scale: $0.scale, manual: false) }
        zooms = (zooms + auto).sorted { $0.start < $1.start }
    }

    /// Z: zoom manual de 3 s no playhead.
    public mutating func addZoom(at t: Double) {
        let s = min(max(0, t), max(0, duration - 0.5))
        let z = Zoom(start: s, end: min(duration, s + 3), scale: intensity, manual: true)
        zooms.removeAll { $0.start < z.end && z.start < $0.end }
        zooms.append(z)
        zooms.sort { $0.start < $1.start }
    }

    // MARK: Divisões e cortes

    /// Trechos do clipe entre as divisões.
    public var pieces: [Range] {
        let pts = ([0] + splits.filter { $0 > 0.05 && $0 < duration - 0.05 }.sorted() + [duration])
        return zip(pts, pts.dropFirst()).map { Range($0, $1) }.filter { $0.length > 0.01 }
    }

    public mutating func split(at t: Double) {
        guard t > 0.05, t < duration - 0.05, !splits.contains(where: { abs($0 - t) < 0.05 }) else { return }
        splits.append(t)
        splits.sort()
    }

    public func isCut(_ piece: Range) -> Bool { cuts.contains { $0.start <= piece.start + 0.001 && piece.end <= $0.end + 0.001 } }

    /// Corta ou recupera o trecho; não deixa cortar o vídeo inteiro.
    public mutating func toggleCut(_ piece: Range) {
        if isCut(piece) {
            var out: [Range] = []
            for c in cuts {
                if c.end <= piece.start || c.start >= piece.end { out.append(c); continue }
                if c.start < piece.start { out.append(Range(c.start, piece.start)) }
                if c.end > piece.end { out.append(Range(piece.end, c.end)) }
            }
            cuts = out
        } else {
            guard keptDuration - piece.length > 0.2 else { return }
            cuts.append(piece)
            cuts = Self.merge(cuts)
        }
    }

    static func merge(_ rs: [Range]) -> [Range] {
        var out: [Range] = []
        for r in rs.sorted(by: { $0.start < $1.start }) {
            if let l = out.last, r.start <= l.end + 0.001 { out[out.count - 1] = Range(l.start, max(l.end, r.end)) } else { out.append(r) }
        }
        return out
    }

    /// Trechos que ficam no vídeo final, em tempo do original.
    public var kept: [Range] {
        var out: [Range] = []
        var t = 0.0
        for c in Self.merge(cuts) where c.end > t {
            if c.start > t { out.append(Range(t, c.start)) }
            t = max(t, c.end)
        }
        if t < duration { out.append(Range(t, duration)) }
        return out.filter { $0.length > 0.001 }
    }

    public var keptDuration: Double { kept.reduce(0) { $0 + $1.length } }

    /// Tempo do vídeo final → tempo do original.
    public func sourceTime(_ out: Double) -> Double {
        var acc = 0.0
        for k in kept {
            if out < acc + k.length { return k.start + (out - acc) }
            acc += k.length
        }
        return kept.last?.end ?? out
    }

    /// Tempo do original → tempo do vídeo final (`nil` dentro de um corte).
    public func outputTime(_ src: Double) -> Double? {
        var acc = 0.0
        for k in kept {
            if src < k.start { return nil }
            if src < k.end { return acc + (src - k.start) }
            acc += k.length
        }
        return abs(src - duration) < 0.001 ? acc : nil
    }

    // MARK: Quadro

    /// Tamanho do vídeo exportado: lado maior entre 720 e 1920 px, sempre par.
    public var canvasSize: CGSize {
        let long = min(1920, max(720, max(width, height)))
        let r = format.ratio
        let w = r >= 1 ? long : long * r
        let h = r >= 1 ? long / r : long
        return CGSize(width: (w / 2).rounded() * 2, height: (h / 2).rounded() * 2)
    }

    /// Onde o vídeo fica dentro do quadro (y para cima, como o Core Image).
    public func videoRect(in canvas: CGSize) -> CGRect {
        let pad = padding * min(canvas.width, canvas.height)
        let box = CGRect(origin: .zero, size: canvas).insetBy(dx: pad, dy: pad)
        let k = min(box.width / width, box.height / height)
        let s = CGSize(width: width * k, height: height * k)
        return CGRect(x: box.midX - s.width / 2, y: box.midY - s.height / 2, width: s.width, height: s.height)
    }

    /// Caminho da câmera em tempo do original. Cursor normalizado pela telemetria.
    public func cameraPath(_ tel: RecordingTelemetry?) -> CameraPath {
        let cursor: [CursorSample]
        if followCursor, let tel, tel.width > 0, tel.height > 0 {
            cursor = tel.cursor.map { CursorSample(t: $0.t, x: min(max($0.x / tel.width, 0), 1), y: min(max($0.y / tel.height, 0), 1)) }
        } else {
            // Sem cursor: centro dos cliques de cada trecho, ou o meio do quadro.
            cursor = (tel?.clicks ?? []).map { CursorSample(t: $0.t, x: $0.x / max(tel?.width ?? 1, 1), y: $0.y / max(tel?.height ?? 1, 1)) }
        }
        var tuning = CameraPath.Tuning()
        tuning.panOmega = 9 - 6 * smoothness
        tuning.zoomOmega = 8 - 5 * smoothness
        let segs = zooms.map { ZoomSegment(start: $0.start, end: $0.end, scale: $0.scale) }
        return CameraPath(segments: segs, cursor: cursor, duration: duration, fps: min(fps, 60), tuning: tuning)
    }

    // MARK: Arquivo

    public static func projectURL(for video: URL) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shotport/Studio/\(video.deletingPathExtension().lastPathComponent).shotport")
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }

    public static func load(_ url: URL) throws -> StudioProject {
        try JSONDecoder().decode(StudioProject.self, from: Data(contentsOf: url))
    }
}

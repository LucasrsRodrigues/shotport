import CoreGraphics
import Foundation

/// O que aconteceu durante a gravação, para o Studio (Onda 8) refazer zoom, cursor e cliques.
/// Tempo em segundos do vídeo (pausas descontadas); posição em pontos, relativa à área gravada,
/// origem em cima à esquerda.
public struct RecordingTelemetry: Codable, Sendable, Equatable {
    public struct Cursor: Codable, Sendable, Equatable {
        public var t: Double; public var x: Double; public var y: Double
        public init(t: Double, x: Double, y: Double) { self.t = t; self.x = x; self.y = y }
    }
    public struct Click: Codable, Sendable, Equatable {
        public enum Button: String, Codable, Sendable { case left, right, other }
        public var t: Double; public var x: Double; public var y: Double; public var button: Button
        public init(t: Double, x: Double, y: Double, button: Button) { self.t = t; self.x = x; self.y = y; self.button = button }
    }
    public struct Key: Codable, Sendable, Equatable {
        public var t: Double; public var text: String; public var hasModifier: Bool
        public init(t: Double, text: String, hasModifier: Bool) { self.t = t; self.text = text; self.hasModifier = hasModifier }
    }

    public var version = 1
    public var width: Double
    public var height: Double
    public var cursor: [Cursor] = []
    public var clicks: [Click] = []
    public var keys: [Key] = []

    public init(size: CGSize) { width = size.width; height = size.height }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }

    public static func read(_ url: URL) throws -> RecordingTelemetry {
        try JSONDecoder().decode(RecordingTelemetry.self, from: Data(contentsOf: url))
    }
}

/// Relógio do vídeo: tempo de parede menos as pausas (igual ao PauseClock das amostras).
public struct TelemetryClock: Sendable {
    private var start: Double?
    private var pausedAt: Double?
    private var pausedTotal: Double = 0

    public init() {}
    public mutating func begin(at now: Double) { start = now; pausedAt = nil; pausedTotal = 0 }
    public mutating func pause(at now: Double) { if pausedAt == nil { pausedAt = now } }
    public mutating func resume(at now: Double) {
        if let p = pausedAt { pausedTotal += now - p; pausedAt = nil }
    }
    public var isPaused: Bool { pausedAt != nil }
    /// `nil` antes de começar e durante a pausa (eventos pausados não entram no vídeo).
    public func time(at now: Double) -> Double? {
        guard let start, pausedAt == nil else { return nil }
        return max(0, now - start - pausedTotal)
    }
}

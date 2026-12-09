import CoreGraphics
import Foundation

/// Junta quadros de uma área que a pessoa (ou o app) vai rolando, sem saber de onde eles vêm:
/// o laço de captura (ScreenCaptureKit a cada ~150 ms) só chama `add(_:)`. Isso deixa o
/// algoritmo testável com quadros sintéticos.
public final class ScrollSession {
    public struct Stats: Sendable {
        public var frames = 0
        public var stitched = 0
        public var unchanged = 0
        public var failed = 0
        public var reversed = 0
        public var visionFallbacks = 0
    }

    public let method: ScrollOffset.Method
    public let maxHeight: Int
    /// `.horizontal`: os quadros entram transpostos; `image` sai na orientação original.
    public let axis: ScrollAxis
    public private(set) var stats = Stats()
    public private(set) var fixed: FixedRegions?

    private let stitcher = ScrollStitcher()
    private var last: CGImage?

    public init(method: ScrollOffset.Method = .auto, maxHeight: Int = 30_000, axis: ScrollAxis = .vertical) {
        self.method = method
        self.maxHeight = maxHeight
        self.axis = axis
    }

    public var image: CGImage? {
        guard let merged = stitcher.mergedImage else { return nil }
        return axis == .horizontal ? Transpose.image(merged) : merged
    }
    public var height: Int { stitcher.totalHeight }
    public var isFull: Bool { stitcher.totalHeight >= maxHeight }

    @discardableResult
    public func add(_ input: CGImage) -> StitchResult {
        guard let frame = axis == .horizontal ? Transpose.image(input) : input else { return .alignmentFailed }
        stats.frames += 1
        guard let last else {
            stitcher.setInitialFrame(frame)
            self.last = frame
            stats.stitched += 1
            return .stitched(yOffset: 0)
        }
        if Self.identical(last, frame) { stats.unchanged += 1; return .noChange }

        if fixed == nil {
            let regions = FixedRegions.detect(frame1: last, frame2: frame)
            fixed = regions
            stitcher.setFooterHeight(regions.footer)
        }
        let regions = fixed ?? FixedRegions()

        var offset: Int?
        switch method {
        case .auto:
            offset = ScrollOffset.rowMatch(from: last, to: frame, ignoring: regions)
            if offset == nil {
                stats.visionFallbacks += 1
                offset = ScrollOffset.vision(from: last, to: frame, ignoring: regions)
            }
        default:
            offset = ScrollOffset.measure(from: last, to: frame, ignoring: regions, method: method)
        }
        guard let offset else { stats.failed += 1; return .alignmentFailed }
        if offset == 0 { stats.unchanged += 1; return .noChange }
        if offset < 0 { stats.reversed += 1; return .reversedScroll }

        let result = stitcher.stitch(newFrame: frame, detectedOffset: offset)
        switch result {
        case .stitched: stats.stitched += 1; self.last = frame
        case .alignmentFailed: stats.failed += 1
        default: break
        }
        return result
    }

    static func identical(_ a: CGImage, _ b: CGImage) -> Bool {
        guard let da = a.dataProvider?.data, let db = b.dataProvider?.data,
              CFDataGetLength(da) == CFDataGetLength(db) else { return false }
        return memcmp(CFDataGetBytePtr(da), CFDataGetBytePtr(db), CFDataGetLength(da)) == 0
    }
}

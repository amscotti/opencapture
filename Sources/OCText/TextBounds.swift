import CoreGraphics
import Foundation

/// One recognized text line's bounds, in top-left-origin pixels of the
/// source image revision the provider examined.
public struct TextBound: Sendable, Equatable, Codable {
    /// Bounding box of the full line.
    public var rect: CodableRect
    /// Mean line height in pixels, for brush sizing.
    public var lineHeight: Double
    /// Recognized string, when the provider returns one.
    public var text: String?

    public init(rect: CodableRect, lineHeight: Double, text: String? = nil) {
        self.rect = rect
        self.lineHeight = lineHeight
        self.text = text
    }

    public var cgRect: CGRect {
        rect.cgRect
    }
}

/// JSON-stable rectangle. Vision and Core Graphics disagree on origins;
/// providers normalize to top-left before returning.
public struct CodableRect: Sendable, Equatable, Codable {
    // x/y are the JSON and Core Graphics vocabulary; renaming the stored
    // properties would churn the cache contract for no gain.
    // swiftlint:disable:next identifier_name
    public var x: Double
    // swiftlint:disable:next identifier_name
    public var y: Double
    public var width: Double
    public var height: Double

    // swiftlint:disable:next identifier_name
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.init(
            x: Double(rect.origin.x), y: Double(rect.origin.y), width: Double(rect.size.width),
            height: Double(rect.size.height))
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Text-bound detection result for one source revision.
public struct TextBoundsResult: Sendable, Equatable {
    public var bounds: [TextBound]
    /// Opaque revision of the source image these bounds describe.
    public var sourceRevision: UInt64
    /// Resolved Vision request revision, for the test record.
    public var requestRevision: Int

    public init(bounds: [TextBound], sourceRevision: UInt64, requestRevision: Int) {
        self.bounds = bounds
        self.sourceRevision = sourceRevision
        self.requestRevision = requestRevision
    }
}

/// Detects text bounds in a raster. Implementations are injectable so
/// the highlighter never depends on Vision availability directly; a
/// manual-size fallback covers providers that return nothing.
public protocol TextBoundsProvider: Sendable {
    /// Detects line bounds in `image`. `sourceRevision` identifies the
    /// exact pixels examined, for cache keying.
    func detectBounds(in image: CGImage, sourceRevision: UInt64) async throws -> TextBoundsResult
}

/// Caches detection per source revision so pointer tracking never runs
/// recognition synchronously: the highlighter reads the last cached
/// result for the current revision and refreshes it in the background.
public actor CachedTextBoundsProvider {
    private let inner: any TextBoundsProvider
    private var cache: [UInt64: TextBoundsResult] = [:]
    private var inFlight: Set<UInt64> = []

    public init(inner: any TextBoundsProvider) {
        self.inner = inner
    }

    /// Cached bounds for `sourceRevision`, if detection already ran.
    public func cachedBounds(for sourceRevision: UInt64) -> TextBoundsResult? {
        cache[sourceRevision]
    }

    /// Runs detection unless this revision is cached or already
    /// in flight, then returns the cached result (nil while the first
    /// pass is still running).
    public func bounds(for image: CGImage, sourceRevision: UInt64) async -> TextBoundsResult? {
        if let hit = cache[sourceRevision] {
            return hit
        }
        guard !inFlight.contains(sourceRevision) else {
            return nil
        }
        inFlight.insert(sourceRevision)
        defer { inFlight.remove(sourceRevision) }
        do {
            let result = try await inner.detectBounds(in: image, sourceRevision: sourceRevision)
            cache[sourceRevision] = result
            return result
        } catch {
            return nil
        }
    }

    /// Drops every revision except `keeping`, bounding memory while the
    /// document changes underneath the tool.
    public func prune(keeping: UInt64?) {
        if let keeping, let hit = cache[keeping] {
            cache = [keeping: hit]
        } else if keeping == nil {
            cache = [:]
        } else {
            cache = [:]
        }
    }

    public var cachedRevisionCount: Int {
        cache.count
    }
}

import Foundation

/// The single scroll-capture configuration: bounds, overlap policy,
/// and quality gates. The length warning may be overridden by
/// settings (up to the hard limit); the hard allocation bounds and
/// the quality gates may not.
public struct ScrollLimits: Sendable, Equatable {
    /// Maximum frames per capture.
    public var maxFrames: Int
    /// Hard cap: stitched length along the axis, in pixels.
    public var maxLongEdgePixels: Int
    /// Hard cap: total stitched pixels (bounds the final raster).
    public var maxTotalPixels: Int
    /// Default length warning, in pixels. Settings may raise this up
    /// to `maxLongEdgePixels`; it can never exceed the hard cap.
    public var warnLongEdgePixels: Int
    /// Smallest accepted overlap, in pixels.
    public var minOverlapPixels: Int
    /// Smallest accepted new content per frame, in pixels. Frames
    /// contributing less are treated as no-progress, never stitched.
    public var minNewContentPixels: Int
    /// Maximum lateral drift searched per seam, in pixels.
    public var maxDriftPixels: Int
    /// Maximum accumulated lateral drift per capture, in pixels.
    public var maxTotalDriftPixels: Int
    /// Minimum overlap agreement (0–1) for an accepted seam.
    public var minAgreement: Double
    /// Minimum 2-D agreement margin between the best and runner-up
    /// candidates. Near-ties are ambiguity, not signal; an expected
    /// shift breaks them instead.
    public var ambiguityMargin: Double
    /// Minimum margin by which a sticky verification must beat the
    /// best plain verification to claim a repeated leading edge.
    public var stickyWinMargin: Double
    /// Minimum seam-half agreement (0–1). Halves that disagree mean
    /// partial occlusion (a tooltip, a live region) mid-capture.
    public var minSeamHalfAgreement: Double
    /// Minimum axial-third agreement (0–1). Systematic mismatch
    /// concentrated along the axis must not dilute into a pass.
    public var minSegmentAgreement: Double
    /// Maximum sticky leading edge searched, in pixels.
    public var maxStickyPixels: Int
    /// Minimum line-signal standard deviation (gray levels) for a
    /// trusted match. Near-uniform regions align everywhere.
    public var minSignalStddev: Double
    /// Settle retries when a fresh frame looks identical to the last.
    public var maxSettleRetries: Int
    /// Base settle delay after an automatic scroll step, in
    /// nanoseconds, before the first grab. Divided by scroll speed.
    public var baseSettleNanoseconds: UInt64

    public init(
        maxFrames: Int = 50,
        maxLongEdgePixels: Int = 16_000,
        maxTotalPixels: Int = 48_000_000,
        warnLongEdgePixels: Int = 8_000,
        minOverlapPixels: Int = 48,
        minNewContentPixels: Int = 16,
        maxDriftPixels: Int = 8,
        maxTotalDriftPixels: Int = 64,
        minAgreement: Double = 0.90,
        ambiguityMargin: Double = 0.02,
        stickyWinMargin: Double = 0.01,
        minSeamHalfAgreement: Double = 0.85,
        minSegmentAgreement: Double = 0.85,
        maxStickyPixels: Int = 96,
        minSignalStddev: Double = 2.0,
        maxSettleRetries: Int = 3,
        baseSettleNanoseconds: UInt64 = 250_000_000
    ) {
        self.maxFrames = maxFrames
        self.maxLongEdgePixels = maxLongEdgePixels
        self.maxTotalPixels = maxTotalPixels
        self.warnLongEdgePixels = warnLongEdgePixels
        self.minOverlapPixels = minOverlapPixels
        self.minNewContentPixels = minNewContentPixels
        self.maxDriftPixels = maxDriftPixels
        self.maxTotalDriftPixels = maxTotalDriftPixels
        self.minAgreement = minAgreement
        self.ambiguityMargin = ambiguityMargin
        self.stickyWinMargin = stickyWinMargin
        self.minSeamHalfAgreement = minSeamHalfAgreement
        self.minSegmentAgreement = minSegmentAgreement
        self.maxStickyPixels = maxStickyPixels
        self.minSignalStddev = minSignalStddev
        self.maxSettleRetries = maxSettleRetries
        self.baseSettleNanoseconds = baseSettleNanoseconds
    }

    /// Clamps a settings warning override into (0, maxLongEdgePixels].
    /// Values outside the range fall back to the default: the warning
    /// may move, but never past the hard cap and never to zero.
    public func clampedWarningOverride(_ pixels: Int?) -> Int {
        guard let pixels, pixels > 0 else {
            return warnLongEdgePixels
        }
        return min(pixels, maxLongEdgePixels)
    }
}

import CoreGraphics
import Foundation

/// Axis along which scrolled content grows.
public enum ScrollAxis: Sendable, Hashable, Equatable, Codable {
    case vertical
    case horizontal
}

/// Supplies one region frame per call. The app implements this over
/// the screenshot engine; the stitcher never touches capture APIs.
public protocol ScrollFrameSource: Sendable {
    func captureFrame() async throws -> CGImage
}

/// Advances scrolled content by one step. Manual capture has no
/// driver (the user scrolls); automatic capture posts events through
/// an injected driver that owns its own grant checks.
public protocol ScrollDriver: Sendable {
    /// Scrolls by roughly `pixels` along `axis`, targeting `point`
    /// (Quartz desktop points, for focus routing).
    func scrollStep(axis: ScrollAxis, pixels: Int, at point: CGPoint) async throws
}

/// Live scroll-capture progress for HUD updates.
public struct ScrollProgress: Sendable, Equatable {
    /// Frames stitched so far (≥1 once the first frame lands).
    public var frameCount: Int
    /// Current stitched length along the axis, in pixels.
    public var lengthPixels: Int
    /// Cross-axis extent in pixels (grows with lateral drift).
    public var crossPixels: Int
    /// True once the overridable length warning fired.
    public var warned: Bool
    /// Agreement of the last accepted overlap (0–1).
    public var lastConfidence: Double

    public init(frameCount: Int, lengthPixels: Int, crossPixels: Int, warned: Bool, lastConfidence: Double) {
        self.frameCount = frameCount
        self.lengthPixels = lengthPixels
        self.crossPixels = crossPixels
        self.warned = warned
        self.lastConfidence = lastConfidence
    }

    public static let empty = ScrollProgress(
        frameCount: 0, lengthPixels: 0, crossPixels: 0, warned: false, lastConfidence: 0)
}

/// Finished scroll capture.
public struct ScrollResult: Sendable, Equatable {
    public var image: CGImage
    public var axis: ScrollAxis
    public var frameCount: Int
    /// Mean overlap agreement across accepted seams (0–1).
    public var meanConfidence: Double
    /// Worst seam-half agreement (0–1); the automated seam verdict.
    public var seamScore: Double

    public init(image: CGImage, axis: ScrollAxis, frameCount: Int, meanConfidence: Double, seamScore: Double) {
        self.image = image
        self.axis = axis
        self.frameCount = frameCount
        self.meanConfidence = meanConfidence
        self.seamScore = seamScore
    }

    public static func == (lhs: ScrollResult, rhs: ScrollResult) -> Bool {
        lhs.axis == rhs.axis
            && lhs.frameCount == rhs.frameCount
            && lhs.meanConfidence == rhs.meanConfidence
            && lhs.seamScore == rhs.seamScore
            && lhs.image.width == rhs.image.width
            && lhs.image.height == rhs.image.height
    }
}

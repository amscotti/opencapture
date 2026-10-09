import CoreGraphics
import Foundation
import OCCore

/// One captured source: pixels plus provenance. Multi-display results
/// carry one entry per display; no atomic-instant promise is made across
/// independent displays.
public struct CapturedSource: Sendable, Equatable {
    public enum Origin: Sendable, Hashable, Equatable, Codable {
        case display(displayID: UInt32)
        case window(windowID: UInt32)
    }

    public let origin: Origin
    public let image: CGImage
    /// Host time of the snapshot (seconds, `CFAbsoluteTime` domain).
    public let capturedAt: Double
    /// Coverage in Quartz desktop points.
    public let coveragePoints: CGRect
    public let scale: OCScale

    public init(origin: Origin, image: CGImage, capturedAt: Double, coveragePoints: CGRect, scale: OCScale) {
        self.origin = origin
        self.image = image
        self.capturedAt = capturedAt
        self.coveragePoints = coveragePoints
        self.scale = scale
    }
}

/// Final capture output: normalized pixels plus per-source provenance.
public struct CaptureResult: Sendable, Equatable {
    public let kind: CaptureKind
    public let image: CGImage
    /// Output scale the pixels are rendered at.
    public let scale: OCScale
    /// Classified output profile.
    public let profile: OCColorProfile
    /// True when a cursor stamp was composited into `image`.
    public let cursorApplied: Bool
    /// True when Retina sources were downscaled to 1x.
    public let downscaledTo1x: Bool
    public let sources: [CapturedSource]

    public init(
        kind: CaptureKind, image: CGImage, scale: OCScale, profile: OCColorProfile, cursorApplied: Bool,
        downscaledTo1x: Bool, sources: [CapturedSource]
    ) {
        self.kind = kind
        self.image = image
        self.scale = scale
        self.profile = profile
        self.cursorApplied = cursorApplied
        self.downscaledTo1x = downscaledTo1x
        self.sources = sources
    }

    public var pixelSize: CGSize {
        CGSize(width: image.width, height: image.height)
    }
}

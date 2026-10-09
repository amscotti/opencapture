import CoreGraphics
import Foundation

/// What kind of screenshot is being taken. Recording kinds arrive with
/// their own engine; text recognition produces clipboard text, not an
/// image card, so it needs no kind.
public enum CaptureKind: String, Sendable, Hashable, Equatable, Codable {
    case area
    case window
    case display
    case scroll
    case record
}

/// Size/aspect constraint applied while selecting (CAP-11).
public enum AspectPreset: Sendable, Hashable, Equatable, Codable {
    /// Fixed width:height ratio (for example 16:9).
    case ratio(width: Double, height: Double)
    /// Exact output size in pixels (for example 800x600).
    case exactPixels(width: Int, height: Int)
    case unconstrained

    /// The full ratio set (16:9, 4:3, 5:4, 1:1, 9:16). Custom ratios
    /// and exact pixel sizes are separate toolbar entries.
    public static let standardRatios: [(label: String, preset: AspectPreset)] = [
        ("16:9", .ratio(width: 16, height: 9)),
        ("4:3", .ratio(width: 4, height: 3)),
        ("5:4", .ratio(width: 5, height: 4)),
        ("1:1", .ratio(width: 1, height: 1)),
        ("9:16", .ratio(width: 9, height: 16)),
    ]

    /// Applies the constraint to a dragged rect, anchoring at its origin.
    public func apply(to rect: CGRect, outputScale: OCScale) -> CGRect {
        switch self {
        case .unconstrained:
            return rect
        case .ratio(let width, let height):
            guard width > 0, height > 0 else {
                return rect
            }
            let ratio = width / height
            var next = rect
            if next.width / max(next.height, 0.0001) > ratio {
                next.size.width = next.height * ratio
            } else {
                next.size.height = next.width / ratio
            }
            return next
        case .exactPixels(let width, let height):
            let factor = CGFloat(outputScale.pixelsPerPoint)
            return CGRect(
                x: rect.origin.x, y: rect.origin.y,
                width: CGFloat(width) / factor, height: CGFloat(height) / factor)
        }
    }
}

/// Output resolution policy (CAP-14).
public enum RetinaMode: String, Sendable, Hashable, Equatable, Codable {
    /// Keep native backing pixels.
    case native
    /// Downscale Retina sources to 1x logical pixels.
    case scaled1x
}

/// Cursor handling for one capture (CAP-09).
public enum CursorCapture: String, Sendable, Hashable, Equatable, Codable {
    case include
    case exclude
}

/// Export color policy (CAP-15).
public enum ColorExportPolicy: String, Sendable, Hashable, Equatable, Codable {
    /// Embed the captured profile unchanged.
    case preserve
    /// Convert to sRGB on export.
    case convertToSRGB
}

/// A cursor stamp injected by the platform layer (cursor pixels are
/// AppKit-owned; the engine only composites them).
public struct CursorStamp: Sendable, Equatable {
    /// Cursor pixels, top-left origin, at `scale`.
    public let image: CGImage
    /// Hotspot offset in stamp pixels from the stamp's top-left.
    public let hotspot: CGPoint
    /// Hotspot position in Quartz desktop points.
    public let positionQuartzPoints: CGPoint
    public let scale: OCScale

    public init(image: CGImage, hotspot: CGPoint, positionQuartzPoints: CGPoint, scale: OCScale) {
        self.image = image
        self.hotspot = hotspot
        self.positionQuartzPoints = positionQuartzPoints
        self.scale = scale
    }
}

/// Identifies one frozen source frame (CAP-08). A display frame and a
/// window frame are different sources with independent timestamps; a
/// frozen display image never supplies a window capture.
public enum FrozenSourceKey: Sendable, Hashable, Equatable, Codable {
    case display(displayID: UInt32)
    case window(windowID: UInt32)
}

/// One frozen frame: stored pixels plus when they were taken. Capture
/// paths crop these stored pixels; they never recapture a later moment.
public struct FrozenFrame: Sendable, Equatable {
    public let key: FrozenSourceKey
    /// Pixels in the source's native orientation and scale.
    public let image: CGImage
    /// Host time of the snapshot (seconds, `CFAbsoluteTime` domain).
    public let capturedAt: Double
    /// Display-frame geometry the pixels cover, in desktop points.
    public let coveragePoints: CGRect
    /// Pixels per point of the stored image.
    public let scale: OCScale

    public init(key: FrozenSourceKey, image: CGImage, capturedAt: Double, coveragePoints: CGRect, scale: OCScale) {
        self.key = key
        self.image = image
        self.capturedAt = capturedAt
        self.coveragePoints = coveragePoints
        self.scale = scale
    }
}

/// Which displays a selection touches, with the single output scale and
/// profile choice for the capture (D-07 spanning policy).
public struct SpanningSelection: Sendable, Equatable {
    /// Selection rect in desktop points.
    public let rectPoints: CGRect
    /// Display IDs intersected by the rect, in snapshot order.
    public let displayIDs: [UInt32]
    /// Single output scale: the maximum scale of the intersected
    /// displays, so the sharpest source is never downsampled and every
    /// source lands on whole output pixels without gaps or duplicates.
    public let outputScale: OCScale

    public init(rectPoints: CGRect, displayIDs: [UInt32], outputScale: OCScale) {
        self.rectPoints = rectPoints
        self.displayIDs = displayIDs
        self.outputScale = outputScale
    }
}

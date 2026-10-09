import CoreGraphics
import Foundation

/// Display scale: physical pixels per logical point on one display.
public struct OCScale: Sendable, Hashable, Equatable {
    /// Pixels per point. Always finite and positive.
    public let pixelsPerPoint: Double

    /// Creates a scale, clamping non-finite or non-positive input to 1.0.
    public init(pixelsPerPoint: Double) {
        if pixelsPerPoint.isFinite && pixelsPerPoint > 0 {
            self.pixelsPerPoint = pixelsPerPoint
        } else {
            self.pixelsPerPoint = 1
        }
    }

    public static let one = OCScale(pixelsPerPoint: 1)
    public static let retina = OCScale(pixelsPerPoint: 2)
}

/// Size measured in physical output pixels.
public struct OCPixelSize: Sendable, Hashable, Equatable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public init(points: CGSize, scale: OCScale) {
        self.width = points.width * scale.pixelsPerPoint
        self.height = points.height * scale.pixelsPerPoint
    }

    /// Pixel dimensions rounded outward so the raster covers the logical size.
    public var roundedOut: (width: Int, height: Int) {
        (Int(width.rounded(.up)), Int(height.rounded(.up)))
    }
}

/// A display's geometry as an immutable snapshot: origin and size in desktop
/// points plus the scale that converts them to physical pixels.
public struct OCDisplayFrame: Sendable, Hashable, Equatable {
    public let displayID: UInt32
    public let framePoints: CGRect
    public let scale: OCScale

    public init(displayID: UInt32, framePoints: CGRect, scale: OCScale) {
        self.displayID = displayID
        self.framePoints = framePoints
        self.scale = scale
    }

    /// Frame edges converted to physical pixels (fractional; align before raster use).
    public var framePixels: CGRect {
        OCGeometry.pointsToPixels(framePoints, scale: scale)
    }

    /// Pixel bounds expanded outward to whole pixels.
    public var pixelBounds: CGRect {
        OCGeometry.alignRectToPixels(framePixels)
    }
}

/// Pure coordinate math shared by capture, overlay, and export paths.
public enum OCGeometry {
    /// Converts a point-rect to physical pixels at the given scale.
    public static func pointsToPixels(_ rect: CGRect, scale: OCScale) -> CGRect {
        let factor = CGFloat(scale.pixelsPerPoint)
        return CGRect(
            x: rect.origin.x * factor,
            y: rect.origin.y * factor,
            width: rect.size.width * factor,
            height: rect.size.height * factor
        )
    }

    /// Converts a physical-pixel rect back to logical points.
    public static func pixelsToPoints(_ rect: CGRect, scale: OCScale) -> CGRect {
        let factor = CGFloat(scale.pixelsPerPoint)
        return CGRect(
            x: rect.origin.x / factor,
            y: rect.origin.y / factor,
            width: rect.size.width / factor,
            height: rect.size.height / factor
        )
    }

    /// Expands a rect outward to whole-pixel boundaries (floor origin, ceil end).
    public static func alignRectToPixels(_ rect: CGRect) -> CGRect {
        let minX = rect.minX.rounded(.down)
        let minY = rect.minY.rounded(.down)
        let maxX = rect.maxX.rounded(.up)
        let maxY = rect.maxY.rounded(.up)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// True when the rect has finite, non-negative dimensions.
    public static func isValidCaptureRect(_ rect: CGRect) -> Bool {
        rect.width.isFinite && rect.height.isFinite && rect.width >= 0 && rect.height >= 0
            && rect.origin.x.isFinite && rect.origin.y.isFinite
    }

    /// True when the rect has finite, strictly positive dimensions.
    public static func isNonEmptyCaptureRect(_ rect: CGRect) -> Bool {
        isValidCaptureRect(rect) && rect.width > 0 && rect.height > 0
    }

    /// Classifies a selection against immutable display snapshots: which
    /// displays it touches and the single output scale for the capture.
    /// Returns nil for an empty rect or when no display is intersected.
    public static func classifySelection(_ rect: CGRect, displays: [OCDisplayFrame]) -> SpanningSelection? {
        guard isNonEmptyCaptureRect(rect), !displays.isEmpty else {
            return nil
        }
        let touched = displays.filter { $0.framePoints.intersects(rect) }
        guard !touched.isEmpty else {
            return nil
        }
        let maxScale = touched.map { $0.scale.pixelsPerPoint }.max() ?? 1
        return SpanningSelection(
            rectPoints: rect,
            displayIDs: touched.map { $0.displayID },
            outputScale: OCScale(pixelsPerPoint: maxScale))
    }

    /// Output pixel bounds for a classified selection: the rect scaled by
    /// the single output scale, aligned outward to whole pixels.
    public static func outputPixels(for selection: SpanningSelection) -> CGRect {
        alignRectToPixels(pointsToPixels(selection.rectPoints, scale: selection.outputScale))
    }

    /// Converts a desktop-points rect into one display's pixel space,
    /// clipped to that display's pixel bounds. Used to crop each source
    /// frame when stitching a spanning selection.
    static func clipToDisplayPixels(_ rect: CGRect, display: OCDisplayFrame) -> CGRect {
        alignRectToPixels(pointsToPixels(rect, scale: display.scale)).intersection(display.pixelBounds)
    }

    /// Maps a source crop in display pixels onto the spanning output
    /// canvas: desktop coordinates scaled by the output scale, relative
    /// to the output origin. Positions derive from desktop geometry, so
    /// tiles abut without geometric gaps or duplicates.
    public static func mapToOutput(_ rect: CGRect, selection: SpanningSelection, outputOrigin: CGPoint) -> CGRect {
        let scaled = pointsToPixels(rect, scale: selection.outputScale)
        return scaled.offsetBy(dx: -outputOrigin.x, dy: -outputOrigin.y)
    }

    /// Converts an AppKit desktop rect (bottom-left origin) to Quartz
    /// desktop coordinates (top-left origin). `mainHeightPoints` is the
    /// main display's height in points. Capture requests always use
    /// Quartz coordinates; the session converts snapshots once, up front.
    public static func appKitToQuartz(_ rect: CGRect, mainHeightPoints: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX, y: mainHeightPoints - rect.maxY,
            width: rect.width, height: rect.height)
    }

    /// Converts a Quartz desktop rect back to AppKit coordinates.
    public static func quartzToAppKit(_ rect: CGRect, mainHeightPoints: CGFloat) -> CGRect {
        appKitToQuartz(rect, mainHeightPoints: mainHeightPoints)
    }
}

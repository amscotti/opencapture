import CoreGraphics
import Foundation
import OCCore
import OCRecording

/// Camera bubble placement in the output frame (REC-06). Corners
/// plus a fullscreen toggle; the layout resolves to the normalized
/// rect the compositor burns, so the preview bubble and the export
/// always agree.
public enum RecordingBubblePosition: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

public enum CameraBubbleLayout {
    /// Default bubble width as a fraction of output width.
    public static let defaultWidthFraction: Double = 0.22
    /// Margin from the output edges as a fraction of output width.
    public static let marginFraction: Double = 0.03
    /// Fullscreen letterbox margin (fraction of output size), so
    /// fullscreen camera never touches the frame edge.
    public static let fullscreenMargin: Double = 0.02

    /// Default bubble aspect ratio for the selected shape.
    public static func aspectRatio(for shape: CameraBubbleShape) -> Double {
        switch shape {
        case .rectangle:
            return 16.0 / 9.0
        case .circle, .square:
            return 1.0
        }
    }

    /// Resolves a corner placement to a normalized output rect,
    /// preserving the camera aspect inside the budgeted width.
    public static func rect(
        outputWidth: Int,
        outputHeight: Int,
        cameraAspect: Double,
        position: RecordingBubblePosition,
        widthFraction: Double = defaultWidthFraction
    ) -> NormalizedRect {
        let width = max(min(widthFraction, 0.9), 0.05)
        let aspect = max(cameraAspect, 0.01)
        let outputAspect = Double(outputWidth) / Double(max(outputHeight, 1))
        // Height fraction follows from the camera aspect: the
        // bubble is `width` wide in output units.
        let height = min(width * outputAspect / aspect, 1 - 2 * marginFraction)
        let margin = marginFraction
        let originX: Double =
            switch position {
            case .topLeft, .bottomLeft: margin
            case .topRight, .bottomRight: max(1 - margin - width, margin)
            }
        let originY: Double =
            switch position {
            case .topLeft, .topRight: margin
            case .bottomLeft, .bottomRight: max(1 - margin - height, margin)
            }
        return NormalizedRect(x: originX, y: originY, width: width, height: max(height, 0.01))
    }

    /// Resolves fullscreen camera: aspect-fit inside the output
    /// with a small letterbox margin.
    public static func fullscreenRect(
        outputWidth: Int,
        outputHeight: Int,
        cameraAspect: Double
    ) -> NormalizedRect {
        let aspect = max(cameraAspect, 0.01)
        let outputAspect = Double(outputWidth) / Double(max(outputHeight, 1))
        var width = 1 - 2 * fullscreenMargin
        var height = width * outputAspect / aspect
        if height > 1 - 2 * fullscreenMargin {
            height = 1 - 2 * fullscreenMargin
            width = height * aspect / outputAspect
        }
        return NormalizedRect(
            x: (1 - width) / 2,
            y: (1 - height) / 2,
            width: width,
            height: height)
    }

    /// Converts a normalized rect to pixels in an output frame.
    public static func pixels(_ rect: NormalizedRect, outputWidth: Int, outputHeight: Int) -> CGRect {
        CGRect(
            x: rect.x * Double(outputWidth),
            y: rect.y * Double(outputHeight),
            width: rect.width * Double(outputWidth),
            height: rect.height * Double(outputHeight))
    }
}

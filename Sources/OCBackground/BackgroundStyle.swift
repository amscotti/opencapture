import CoreGraphics
import Foundation

/// Serializable background fill. Library designs render procedurally;
/// custom images resolve through an asset lookup at render time.
public enum BackgroundFillSpec: Sendable, Hashable, Equatable, Codable {
    case none
    case color(red: Double, green: Double, blue: Double, alpha: Double)
    case library(designID: String)
    case customImage(assetName: String)
}

/// Content placement in the 3×3 alignment grid.
public enum BackgroundAlignment: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case topLeft
    case topCenter
    case topRight
    case middleLeft
    case center
    case middleRight
    case bottomLeft
    case bottomCenter
    case bottomRight

    /// Horizontal placement factor: 0 = leading, 0.5 = centered, 1 = trailing.
    public var horizontalFactor: Double {
        switch self {
        case .topLeft, .middleLeft, .bottomLeft: return 0
        case .topCenter, .center, .bottomCenter: return 0.5
        case .topRight, .middleRight, .bottomRight: return 1
        }
    }

    /// Vertical placement factor in top-left-origin space: 0 = top, 1 = bottom.
    public var verticalFactor: Double {
        switch self {
        case .topLeft, .topCenter, .topRight: return 0
        case .middleLeft, .center, .middleRight: return 0.5
        case .bottomLeft, .bottomCenter, .bottomRight: return 1
        }
    }
}

/// Output aspect ratio. `.content` keeps the padded content size;
/// every other case grows the canvas to fit, never cropping content.
public enum BackgroundAspect: Sendable, Hashable, Equatable, Codable {
    case content
    case square
    case ratio(width: Double, height: Double)

    public static let landscape4x3 = BackgroundAspect.ratio(width: 4, height: 3)
    public static let portrait3x4 = BackgroundAspect.ratio(width: 3, height: 4)
    public static let wide16x9 = BackgroundAspect.ratio(width: 16, height: 9)
    public static let vertical9x16 = BackgroundAspect.ratio(width: 9, height: 16)
    public static let ratio5x4 = BackgroundAspect.ratio(width: 5, height: 4)
    public static let ratio4x5 = BackgroundAspect.ratio(width: 4, height: 5)

    /// Target width/height, if the aspect constrains the canvas.
    public var targetRatio: Double? {
        switch self {
        case .content: return nil
        case .square: return 1
        case .ratio(let width, let height):
            guard height > 0 else {
                return nil
            }
            return width / height
        }
    }
}

/// Complete background setup: fill, spacing, layout, and content
/// styling. Serializable so presets and documents store it directly.
public struct BackgroundStyle: Sendable, Hashable, Equatable, Codable {
    public var fill: BackgroundFillSpec
    public var padding: Double
    public var alignment: BackgroundAlignment
    public var aspect: BackgroundAspect
    public var contentCornerRadius: Double
    public var shadowRadius: Double
    public var shadowOpacity: Double
    public var shadowOffsetY: Double
    /// Optical centering offset in pixels, applied by the layout
    /// solver on top of alignment (Auto Balance, BGT-02). Both axes
    /// must be present to take effect; nil restores pure alignment.
    public var contentOffsetX: Double?
    public var contentOffsetY: Double?

    public init(
        fill: BackgroundFillSpec = .none,
        padding: Double = 48,
        alignment: BackgroundAlignment = .center,
        aspect: BackgroundAspect = .content,
        contentCornerRadius: Double = 12,
        shadowRadius: Double = 40,
        shadowOpacity: Double = 0.35,
        shadowOffsetY: Double = 12,
        contentOffsetX: Double? = nil,
        contentOffsetY: Double? = nil
    ) {
        self.fill = fill
        self.padding = padding
        self.alignment = alignment
        self.aspect = aspect
        self.contentCornerRadius = contentCornerRadius
        self.shadowRadius = shadowRadius
        self.shadowOpacity = shadowOpacity
        self.shadowOffsetY = shadowOffsetY
        self.contentOffsetX = contentOffsetX
        self.contentOffsetY = contentOffsetY
    }

    /// Transparent canvas with the platform-style floating shadow.
    public static let transparentShadowed = BackgroundStyle()
}

/// Canvas geometry for a content image under a style: the canvas size
/// and the content origin inside it (top-left-origin pixels).
public struct BackgroundLayout: Sendable, Equatable {
    public var canvasSize: CGSize
    public var contentOrigin: CGPoint

    public init(canvasSize: CGSize, contentOrigin: CGPoint) {
        self.canvasSize = canvasSize
        self.contentOrigin = contentOrigin
    }
}

public enum BackgroundLayoutSolver {
    /// Solves the canvas size and content placement. The padded content
    /// rect is the minimum canvas; a constraining aspect grows it, and
    /// the alignment places content in the slack. With `.content`
    /// aspect there is no slack, so alignment is a no-op and the result
    /// matches the framing kernel's centered placement exactly.
    public static func layout(contentSize: CGSize, style: BackgroundStyle) -> BackgroundLayout {
        let padding = CGFloat(max(style.padding, 0))
        let padded = CGSize(
            width: contentSize.width + padding * 2,
            height: contentSize.height + padding * 2)
        var canvas = padded
        if let ratio = style.aspect.targetRatio, ratio > 0 {
            let current = padded.width / max(padded.height, 1)
            if current < ratio {
                canvas.width = padded.height * CGFloat(ratio)
            } else {
                canvas.height = padded.width / CGFloat(ratio)
            }
        }
        let slackX = max(canvas.width - padded.width, 0)
        let slackY = max(canvas.height - padded.height, 0)
        var origin = CGPoint(
            x: padding + slackX * CGFloat(style.alignment.horizontalFactor),
            y: padding + slackY * CGFloat(style.alignment.verticalFactor))
        if let offsetX = style.contentOffsetX, let offsetY = style.contentOffsetY,
            offsetX.isFinite, offsetY.isFinite
        {
            origin.x += CGFloat(offsetX)
            origin.y += CGFloat(offsetY)
            // The content must stay on the canvas: clamp the offset
            // instead of letting optical centering push it off-edge.
            origin.x = min(max(origin.x, 0), max(canvas.width - contentSize.width, 0))
            origin.y = min(max(origin.y, 0), max(canvas.height - contentSize.height, 0))
        }
        return BackgroundLayout(canvasSize: canvas, contentOrigin: origin)
    }
}

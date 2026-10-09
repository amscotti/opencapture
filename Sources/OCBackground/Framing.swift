import CoreGraphics
import Foundation

/// Fill behind framed content. Wallpaper images are injected by the
/// caller (desktop-picture lookup is platform code); the renderer only
/// ever sees plain pixels.
public enum BackgroundFill: Sendable, Equatable {
    case none
    case color(red: Double, green: Double, blue: Double, alpha: Double)
    case image(CGImage)
}

/// Shared corner/shadow/padding compositor. Window captures and the
/// later background library render through this one implementation so
/// results stay visually identical across surfaces.
public struct FramingStyle: Sendable, Equatable {
    public var padding: CGFloat
    public var background: BackgroundFill
    public var contentCornerRadius: CGFloat
    public var shadowRadius: CGFloat
    public var shadowOpacity: Double
    /// Vertical shadow cast in screen points. Positive drops the shadow
    /// below the content (toward the screen bottom).
    public var shadowOffsetY: CGFloat

    public init(
        padding: CGFloat = 0,
        background: BackgroundFill = .none,
        contentCornerRadius: CGFloat = 0,
        shadowRadius: CGFloat = 0,
        shadowOpacity: Double = 0,
        shadowOffsetY: CGFloat = 0
    ) {
        self.padding = padding
        self.background = background
        self.contentCornerRadius = contentCornerRadius
        self.shadowRadius = shadowRadius
        self.shadowOpacity = shadowOpacity
        self.shadowOffsetY = shadowOffsetY
    }

    /// Transparent source with the platform-style floating shadow.
    public static let transparentShadowed = FramingStyle(
        padding: 48, background: .none, contentCornerRadius: 12,
        shadowRadius: 40, shadowOpacity: 0.35, shadowOffsetY: 12)

    /// Canvas size in pixels for a base image under this style.
    public func canvasSize(for base: CGImage) -> CGSize {
        CGSize(
            width: CGFloat(base.width) + padding * 2,
            height: CGFloat(base.height) + padding * 2)
    }
}

/// Window framing parameters (CAP-03): padding, background, and
/// shadow composed onto the capture at render time. Composition
/// bakes into the output pixels; the source is not retained as a
/// separate editable layer after capture.
public struct WindowFraming: Sendable, Equatable {
    public var includeShadow: Bool
    public var style: FramingStyle

    public init(includeShadow: Bool = true, style: FramingStyle = .transparentShadowed) {
        self.includeShadow = includeShadow
        self.style = style
    }

    /// Effective style: without a shadow the padding collapses to the
    /// requested background padding only.
    public var effectiveStyle: FramingStyle {
        if includeShadow {
            return style
        }
        var plain = style
        plain.shadowRadius = 0
        plain.shadowOpacity = 0
        plain.shadowOffsetY = 0
        return plain
    }
}

/// Shared content compositor: shadow, corner clip, and draw. Both
/// the window framing path and the background library render content
/// through this one implementation, so identical inputs produce
/// identical pixels on every surface.
/// Shadow under framed content, bundled so the shared compositor
/// stays within the parameter limit.
struct ContentShadow: Sendable {
    var radius: CGFloat
    var opacity: Double
    var offsetY: CGFloat
}

enum FramingCore {
    /// Draws `image` into `rect` (context coordinates: origin at the
    /// bottom-left, growing upward).
    static func drawContent(
        _ image: CGImage, in context: CGContext, rect: CGRect,
        cornerRadius: CGFloat, shadow: ContentShadow
    ) {
        context.saveGState()
        if shadow.opacity > 0, shadow.radius > 0 {
            // Plain contexts grow upward: negate so a positive screen
            // offset drops the shadow below the content.
            context.setShadow(
                offset: CGSize(width: 0, height: -shadow.offsetY),
                blur: shadow.radius,
                color: CGColor(gray: 0, alpha: CGFloat(shadow.opacity)))
        }
        if cornerRadius > 0 {
            let path = CGPath(
                roundedRect: rect,
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil)
            context.addPath(path)
            context.clip()
        }
        context.draw(image, in: rect)
        context.restoreGState()
    }
}

public enum FramingRenderer {
    /// Composes `base` onto a canvas under `style`. Returns nil when the
    /// canvas cannot be allocated. The output keeps the base image's
    /// color space; profile conversion is the export pipeline's job.
    public static func compose(base: CGImage, style: FramingStyle) -> CGImage? {
        let canvas = style.canvasSize(for: base)
        let width = Int(canvas.width.rounded(.up))
        let height = Int(canvas.height.rounded(.up))
        guard width > 0, height > 0 else {
            return nil
        }
        let space = base.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: max(base.bitsPerComponent, 8),
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        drawBackground(style.background, in: context, canvas: canvas, space: space)
        let contentRect = CGRect(
            x: style.padding, y: style.padding,
            width: CGFloat(base.width), height: CGFloat(base.height))
        FramingCore.drawContent(
            base, in: context, rect: contentRect,
            cornerRadius: style.contentCornerRadius,
            shadow: ContentShadow(
                radius: style.shadowRadius, opacity: style.shadowOpacity, offsetY: style.shadowOffsetY))
        return context.makeImage()
    }

    private static func drawBackground(
        _ fill: BackgroundFill, in context: CGContext, canvas: CGSize, space: CGColorSpace
    ) {
        let rect = CGRect(origin: .zero, size: canvas)
        switch fill {
        case .none:
            context.clear(rect)
        case .color(let red, let green, let blue, let alpha):
            // Build the fill in the canvas space so in-gamut colors
            // round-trip exactly instead of drifting through conversion.
            let color =
                CGColor(colorSpace: space, components: [red, green, blue, alpha])
                ?? CGColor(red: red, green: green, blue: blue, alpha: alpha)
            context.setFillColor(color)
            context.fill(rect)
        case .image(let image):
            context.draw(image, in: rect)
        }
    }
}

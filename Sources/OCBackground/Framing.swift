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

    /// Effective style: without a shadow and with no background fill,
    /// padding collapses to zero; otherwise requested padding stays.
    public var effectiveStyle: FramingStyle {
        if includeShadow {
            return style
        }
        var plain = style
        if plain.background == .none {
            plain.padding = 0
        }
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
    /// Returns `image.colorSpace` when it is RGB; falls back to sRGB for
    /// grayscale, indexed, CMYK, or untagged images so 8/16-bpc RGBA
    /// bitmap contexts never fail to allocate.
    static func workingColorSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    static func bitsPerComponent(for image: CGImage) -> Int {
        if image.bitsPerComponent == 16, !image.bitmapInfo.contains(.floatComponents) {
            return 16
        }
        return 8
    }

    /// Draws `image` aspect-filled and clipped inside `rect`.
    static func drawAspectFill(_ image: CGImage, in context: CGContext, rect: CGRect) {
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        guard imageWidth > 0, imageHeight > 0, rect.width > 0, rect.height > 0 else {
            return
        }
        let scale = max(rect.width / imageWidth, rect.height / imageHeight)
        let drawWidth = imageWidth * scale
        let drawHeight = imageHeight * scale
        let drawRect = CGRect(
            x: rect.midX - drawWidth / 2,
            y: rect.midY - drawHeight / 2,
            width: drawWidth,
            height: drawHeight)
        context.saveGState()
        context.clip(to: rect)
        context.interpolationQuality = .high
        context.draw(image, in: drawRect)
        context.restoreGState()
    }

    /// Draws `image` into `rect` (context coordinates: origin at the
    /// bottom-left, growing upward).
    static func drawContent(
        _ image: CGImage, in context: CGContext, rect: CGRect,
        cornerRadius: CGFloat, shadow: ContentShadow
    ) {
        let radius = min(max(cornerRadius, 0), rect.width / 2, rect.height / 2)
        let hasShadow = shadow.opacity > 0 && shadow.radius > 0
        context.saveGState()
        if hasShadow {
            // Plain contexts grow upward: negate so a positive screen
            // offset drops the shadow below the content.
            context.setShadow(
                offset: CGSize(width: 0, height: -shadow.offsetY),
                blur: shadow.radius,
                color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: CGFloat(shadow.opacity)))
        }
        if radius > 0 {
            if hasShadow {
                // Clip inside a transparency layer so the outer shadow
                // renders outside the rounded-corner silhouette.
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            let path = CGPath(
                roundedRect: rect,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil)
            context.addPath(path)
            context.clip()
            context.draw(image, in: rect)
            if hasShadow {
                context.endTransparencyLayer()
            }
        } else {
            context.draw(image, in: rect)
        }
        context.restoreGState()
    }
}

public enum FramingRenderer {
    /// Composes `base` onto a canvas under `style`. Returns nil when the
    /// canvas cannot be allocated. The output keeps RGB base color
    /// spaces and falls back to sRGB for non-RGB or untagged images.
    public static func compose(base: CGImage, style: FramingStyle) -> CGImage? {
        let canvas = style.canvasSize(for: base)
        let width = Int(canvas.width.rounded(.up))
        let height = Int(canvas.height.rounded(.up))
        guard width > 0, height > 0 else {
            return nil
        }
        let space = FramingCore.workingColorSpace(for: base)
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: FramingCore.bitsPerComponent(for: base),
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        drawBackground(style.background, in: context, canvas: canvas)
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
        _ fill: BackgroundFill, in context: CGContext, canvas: CGSize
    ) {
        let rect = CGRect(origin: .zero, size: canvas)
        switch fill {
        case .none:
            context.clear(rect)
        case .color(let red, let green, let blue, let alpha):
            let color = CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
            context.setFillColor(color)
            context.fill(rect)
        case .image(let image):
            FramingCore.drawAspectFill(image, in: context, rect: rect)
        }
    }
}

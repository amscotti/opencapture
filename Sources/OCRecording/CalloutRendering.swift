import CoreGraphics
import CoreText
import Foundation

/// Premultiplied-ready sRGB color for Studio callout rendering.
public struct CalloutRGBA: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    var cgColor: CGColor {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(
            colorSpace: space,
            components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)])
            ?? CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

public enum CalloutDrawKind: String, Sendable, Equatable {
    case text
    case arrow
    case box
}

/// Resolved render payload for one active Studio callout.
/// Coordinates are normalized `[0, 1]` over the source frame (top-left origin).
/// Pixel metrics (`fontSize`, `strokeWidth`, `cornerRadius`) are already scaled
/// by `proxyScale` when rendering preview proxies.
public struct CalloutDrawItem: Sendable, Equatable {
    public var kind: CalloutDrawKind
    public var opacity: Double
    public var color: CalloutRGBA
    public var text: String
    public var fontSize: Double
    public var strokeWidth: Double
    public var backgroundOpacity: Double
    public var anchorX: Double
    public var anchorY: Double
    public var startX: Double
    public var startY: Double
    public var endX: Double
    public var endY: Double
    public var curved: Bool
    public var cornerRadius: Double

    public init(
        kind: CalloutDrawKind,
        opacity: Double,
        color: CalloutRGBA,
        text: String,
        fontSize: Double,
        strokeWidth: Double,
        backgroundOpacity: Double,
        anchorX: Double,
        anchorY: Double,
        startX: Double,
        startY: Double,
        endX: Double,
        endY: Double,
        curved: Bool,
        cornerRadius: Double
    ) {
        self.kind = kind
        self.opacity = opacity
        self.color = color
        self.text = text
        self.fontSize = fontSize
        self.strokeWidth = strokeWidth
        self.backgroundOpacity = backgroundOpacity
        self.anchorX = anchorX
        self.anchorY = anchorY
        self.startX = startX
        self.startY = startY
        self.endX = endX
        self.endY = endY
        self.curved = curved
        self.cornerRadius = cornerRadius
    }
}

/// Shared CoreGraphics + CoreText renderer for Studio callouts.
/// Lives in `OCRecording` so `OCStudio` keeps `CoreText` out of its
/// declared framework imports (`docs/architecture/imports.json`).
public enum CalloutDrawing {
    /// Renders `items` onto `base` (or a new transparent image when `base`
    /// is nil) in top-left-origin sRGB space. Returns `base` unchanged when
    /// `items` is empty.
    public static func render(
        items: [CalloutDrawItem],
        onto base: CGImage?,
        size: CGSize
    ) -> CGImage? {
        let visible = items.filter { $0.opacity > 0.001 }
        guard !visible.isEmpty else {
            return base
        }
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return base
        }
        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        if let base {
            context.draw(base, in: fullRect)
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(visible, in: context, frameSize: CGSize(width: width, height: height))
        return context.makeImage() ?? base
    }

    /// Draws callouts into a top-left-origin flipped `CGContext`.
    public static func draw(_ items: [CalloutDrawItem], in context: CGContext, frameSize: CGSize) {
        for item in items where item.opacity > 0.001 {
            context.saveGState()
            context.setAlpha(CGFloat(min(max(item.opacity, 0), 1)))
            // Wrap each item in a transparency layer so overlapping fill,
            // stroke, and shadow primitives fade as one cohesive graphic.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            switch item.kind {
            case .box:
                drawBox(item, in: context, frameSize: frameSize)
            case .arrow:
                drawArrow(item, in: context, frameSize: frameSize)
            case .text:
                drawTextPill(item, in: context, frameSize: frameSize)
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    private static func drawBox(_ item: CalloutDrawItem, in context: CGContext, frameSize: CGSize) {
        let startPoint = point(item.startX, item.startY, in: frameSize)
        let endPoint = point(item.endX, item.endY, in: frameSize)
        let rect = CGRect(
            x: min(startPoint.x, endPoint.x), y: min(startPoint.y, endPoint.y),
            width: max(abs(endPoint.x - startPoint.x), 2), height: max(abs(endPoint.y - startPoint.y), 2))
        let radius = CGFloat(min(max(item.cornerRadius, 0), min(rect.width, rect.height) / 2))
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if item.backgroundOpacity > 0.001 {
            let fillColor = CalloutRGBA(
                red: item.color.red, green: item.color.green, blue: item.color.blue,
                alpha: min(max(item.backgroundOpacity, 0), 1))
            context.setFillColor(fillColor.cgColor)
            context.addPath(path)
            context.fillPath()
        }
        let lineWidth = CGFloat(max(item.strokeWidth, 1))
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineJoin(.round)
        context.setShadow(
            offset: CGSize(width: 0, height: max(lineWidth * 0.35, 1)),
            blur: max(lineWidth * 1.4, 3),
            color: CalloutRGBA(red: 0, green: 0, blue: 0, alpha: 0.32).cgColor)
        context.addPath(path)
        context.strokePath()
    }

    private static func drawArrow(_ item: CalloutDrawItem, in context: CGContext, frameSize: CGSize) {
        let start = point(item.startX, item.startY, in: frameSize)
        let end = point(item.endX, item.endY, in: frameSize)
        let deltaX = end.x - start.x
        let deltaY = end.y - start.y
        let length = hypot(deltaX, deltaY)
        guard length > 2 else {
            return
        }
        let lineWidth = CGFloat(max(item.strokeWidth, 1))
        let headLength = max(lineWidth * 3.6, 12)
        let headWidth = max(lineWidth * 2.5, 9)
        let control: CGPoint?
        if item.curved {
            let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            let bend = min(length * 0.22, max(frameSize.width, frameSize.height) * 0.12)
            let normalX = -deltaY / length
            let normalY = deltaX / length
            control = CGPoint(x: mid.x + normalX * bend, y: mid.y + normalY * bend)
        } else {
            control = nil
        }

        let tangentSource = control ?? start
        let tangentX = end.x - tangentSource.x
        let tangentY = end.y - tangentSource.y
        let tangentLength = max(hypot(tangentX, tangentY), 0.001)
        let unitX = tangentX / tangentLength
        let unitY = tangentY / tangentLength
        let perpX = -unitY
        let perpY = unitX
        let shaftEnd = CGPoint(
            x: end.x - unitX * min(headLength * 0.65, length * 0.5),
            y: end.y - unitY * min(headLength * 0.65, length * 0.5))

        context.setShadow(
            offset: CGSize(width: 0, height: max(lineWidth * 0.4, 1.5)),
            blur: max(lineWidth * 1.6, 4),
            color: CalloutRGBA(red: 0, green: 0, blue: 0, alpha: 0.42).cgColor)
        context.setStrokeColor(item.color.cgColor)
        context.setFillColor(item.color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        context.beginPath()
        context.move(to: start)
        if let control {
            context.addQuadCurve(to: shaftEnd, control: control)
        } else {
            context.addLine(to: shaftEnd)
        }
        context.strokePath()

        let base = CGPoint(x: end.x - unitX * headLength, y: end.y - unitY * headLength)
        let wing1 = CGPoint(x: base.x + perpX * (headWidth / 2), y: base.y + perpY * (headWidth / 2))
        let wing2 = CGPoint(x: base.x - perpX * (headWidth / 2), y: base.y - perpY * (headWidth / 2))
        context.beginPath()
        context.move(to: end)
        context.addLine(to: wing1)
        context.addLine(to: wing2)
        context.closePath()
        context.fillPath()
    }

    private static func drawTextPill(_ item: CalloutDrawItem, in context: CGContext, frameSize: CGSize) {
        let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        let fontSize = CGFloat(max(item.fontSize, 8))
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)
        let maxTextWidth = max(frameSize.width * 0.72, fontSize * 4)
        let luminance = 0.2126 * item.color.red + 0.7152 * item.color.green + 0.0722 * item.color.blue
        let useDarkText = item.backgroundOpacity > 0.35 && luminance > 0.62
        let textColor =
            (useDarkText
            ? CalloutRGBA(red: 0.08, green: 0.08, blue: 0.1, alpha: 1)
            : CalloutRGBA(red: 1, green: 1, blue: 1, alpha: 1)).cgColor
        let paragraphStyle: CTParagraphStyle = {
            var alignment = CTTextAlignment.center
            return withUnsafePointer(to: &alignment) { ptr in
                var setting = CTParagraphStyleSetting(
                    spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: ptr)
                return CTParagraphStyleCreate(&setting, 1)
            }
        }()
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraphStyle,
        ]
        let attrString = NSAttributedString(string: trimmed, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString as CFAttributedString)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attrString.length),
            nil,
            CGSize(width: maxTextWidth, height: CGFloat.greatestFiniteMagnitude),
            nil)
        let padX = fontSize * 0.75
        let padY = fontSize * 0.45
        let pillWidth = ceil(suggested.width) + padX * 2
        let pillHeight = ceil(suggested.height) + padY * 2
        let anchor = point(item.anchorX, item.anchorY, in: frameSize)
        let originX = min(max(anchor.x - pillWidth / 2, 6), max(frameSize.width - pillWidth - 6, 6))
        let originY = min(max(anchor.y - pillHeight / 2, 6), max(frameSize.height - pillHeight - 6, 6))
        let pillRect = CGRect(x: originX, y: originY, width: pillWidth, height: pillHeight)
        let radius = CGFloat(min(max(item.cornerRadius, 0), min(pillWidth, pillHeight) / 2))
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        if item.backgroundOpacity > 0.001 {
            let backdrop = CalloutRGBA(
                red: item.color.red, green: item.color.green, blue: item.color.blue,
                alpha: min(max(item.backgroundOpacity, 0), 1))
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: max(fontSize * 0.16, 2)),
                blur: max(fontSize * 0.55, 6),
                color: CalloutRGBA(red: 0, green: 0, blue: 0, alpha: 0.4).cgColor)
            context.setFillColor(backdrop.cgColor)
            context.addPath(pillPath)
            context.fillPath()
            context.restoreGState()

            context.setStrokeColor(
                (useDarkText
                    ? CalloutRGBA(red: 0, green: 0, blue: 0, alpha: 0.16)
                    : CalloutRGBA(red: 1, green: 1, blue: 1, alpha: 0.22)).cgColor)
            context.setLineWidth(max(fontSize * 0.055, 1))
            context.addPath(pillPath)
            context.strokePath()
        }

        // CoreText draws upward in unflipped coordinates; unflip strictly
        // around the text box so glyphs render upright with crisp metrics.
        let textRect = CGRect(x: 0, y: 0, width: ceil(suggested.width), height: ceil(suggested.height))
        let textPath = CGPath(rect: textRect, transform: nil)
        let frame = CTFramesetterCreateFrame(
            framesetter, CFRange(location: 0, length: attrString.length), textPath, nil)
        context.saveGState()
        context.translateBy(x: pillRect.minX + padX, y: pillRect.maxY - padY)
        context.scaleBy(x: 1, y: -1)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    private static func point(_ normX: Double, _ normY: Double, in frameSize: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(normX) * frameSize.width, y: CGFloat(normY) * frameSize.height)
    }
}

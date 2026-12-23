import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// Placed-object drawing for the annotation renderer (text,
/// counters, spotlight, obscure effects, combined images).
extension ObjectDrawer {
    mutating func drawPlaced(_ object: AnnotationObject) {
        switch object {
        case .text(_, let payload):
            drawText(payload)
        case .counter(_, let payload):
            drawCounter(payload)
        case .spotlight(_, let payload):
            applySpotlight(payload)
        case .obscure(_, let payload):
            applyObscure(payload)
        case .image(_, let payload):
            drawImage(payload)
        case .unknown:
            break
        default:
            fatalError("unreachable: draw routes only placed objects here")
        }
    }

    // MARK: Text

    func drawText(_ text: TextObject) {
        let spec = AnnotationDefaults.textSpec(text.style)
        let fontName = AnnotationDefaults.fontName(for: text.style, weight: spec.weight, italic: spec.italic)
        let font = CTFontCreateWithName(fontName as CFString, CGFloat(text.fontSize), nil)
        guard let paint = color(text.color) else {
            return
        }
        let rect = mapping.rect(text.frame.cgRect)
        context.saveGState()
        if text.style == .marker {
            let luminance = 0.2126 * text.color.red + 0.7152 * text.color.green + 0.0722 * text.color.blue
            let backdropColor =
                luminance < 0.35 ? CGColor(gray: 0.96, alpha: 1) : CGColor(gray: 0.1, alpha: 1)
            context.setFillColor(backdropColor)
            let backdrop = CGPath(
                roundedRect: rect.insetBy(dx: -8, dy: -4),
                cornerWidth: 8, cornerHeight: 8, transform: nil)
            context.addPath(backdrop)
            context.fillPath()
        }
        // Raw bitmap contexts are y-up, in which Core Text lays out
        // upright starting at the frame's top: no flip. (The flip in
        // UIKit examples compensates a y-down view context.)
        // Core Text attribute names directly: the engine never
        // imports AppKit, so the conveniences are unavailable.
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): paint,
        ]
        let styled = NSAttributedString(string: text.text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(styled as CFAttributedString)
        let framePath = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), framePath, nil)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    func drawCounter(_ counter: CounterObject) {
        guard let paint = color(counter.color) else {
            return
        }
        let diameter = CGFloat(counter.diameter)
        let center = mapping.point(counter.center.cgPoint)
        let rect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        context.saveGState()
        switch counter.style {
        case .filledCircle:
            context.setFillColor(paint)
            context.fillEllipse(in: rect)
        case .ring:
            context.setStrokeColor(paint)
            context.setLineWidth(max(diameter * 0.1, 2))
            context.strokeEllipse(in: rect.insetBy(dx: diameter * 0.06, dy: diameter * 0.06))
            context.setFillColor(CGColor(gray: 0, alpha: 0.35))
            context.fillEllipse(in: rect)
        case .roundedSquare:
            let path = CGPath(
                roundedRect: rect, cornerWidth: diameter * 0.22, cornerHeight: diameter * 0.22, transform: nil)
            context.addPath(path)
            context.setFillColor(paint)
            context.fillPath()
        }
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, diameter * 0.5, nil)
        let label = NSAttributedString(
            string: String(counter.number),
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            ])
        let line = CTLineCreateWithAttributedString(label)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        let textOrigin = CGPoint(
            x: center.x - bounds.width / 2 - bounds.minX,
            y: center.y - bounds.height / 2 - bounds.minY)
        // Identity text matrix: glyphs are y-up outlines and the
        // bitmap context is y-up, so the number reads upright.
        context.setTextDrawingMode(.fill)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.textPosition = textOrigin
        CTLineDraw(line, context)
        context.restoreGState()
    }

    // MARK: Compositing effects

    mutating func applySpotlight(_ spotlight: SpotlightObject) {
        let canvasRect = CGRect(origin: .zero, size: CGSize(width: context.width, height: context.height))
        let hole = mapping.rect(spotlight.rect.cgRect)
        let dimColor =
            AnnotationColor(red: 0, green: 0, blue: 0, alpha: spotlight.dimAlpha).cgColor(in: space)
            ?? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: CGFloat(spotlight.dimAlpha))
        context.saveGState()
        context.setFillColor(dimColor)
        context.setBlendMode(.normal)
        if hole.isNull || hole.isEmpty {
            context.fill(canvasRect)
        } else {
            let maxCorner = min(hole.width, hole.height) / 2
            let radius = min(max(CGFloat(spotlight.cornerRadius), 0), maxCorner)
            let path = CGMutablePath()
            path.addRect(canvasRect)
            if radius > 0 {
                path.addRoundedRect(in: hole, cornerWidth: radius, cornerHeight: radius)
            } else {
                path.addRect(hole)
            }
            context.addPath(path)
            context.fillPath(using: .evenOdd)
        }
        context.restoreGState()
    }

    mutating func applyObscure(_ obscure: ObscureObject) {
        let canvasBounds = CGRect(origin: .zero, size: CGSize(width: context.width, height: context.height))
        let mask = mapping.rect(obscure.rect.cgRect).intersection(canvasBounds)
        guard !mask.isNull, !mask.isEmpty else {
            return
        }
        switch obscure.effect {
        case .opaqueFill:
            let solid = AnnotationColor(
                red: obscure.fill.red, green: obscure.fill.green, blue: obscure.fill.blue, alpha: 1)
            let fill =
                solid.cgColor(in: space)
                ?? CGColor(srgbRed: solid.red, green: solid.green, blue: solid.blue, alpha: 1)
            context.saveGState()
            context.setFillColor(fill)
            context.setBlendMode(.normal)
            context.fill(mask)
            context.restoreGState()
        case .pixelate, .blur:
            applyFilteredObscure(obscure, mask: mask, canvasBounds: canvasBounds)
        }
    }

    private struct RegionFilterParams {
        var canvasBounds: CGRect
        var pad: CGFloat
        var effect: ObscureEffect
        var intensity: Double
        var forceSoftware: Bool
    }

    private mutating func applyFilteredObscure(
        _ obscure: ObscureObject, mask: CGRect, canvasBounds: CGRect
    ) {
        guard let snapshot = context.makeImage() else {
            return
        }
        let pixelMask = mask.integral.intersection(canvasBounds)
        guard !pixelMask.isNull, !pixelMask.isEmpty else {
            return
        }
        let intensity = max(CGFloat(obscure.intensity), 1)
        let pad = obscure.effect == .blur ? ceil(intensity * 2) : ceil(intensity)
        let useSoftwareOnly = pixelMask.width > 16_384 || pixelMask.height > 16_384
        let params = RegionFilterParams(
            canvasBounds: canvasBounds, pad: pad, effect: obscure.effect,
            intensity: Double(intensity), forceSoftware: useSoftwareOnly)
        context.saveGState()
        context.clip(to: mask)
        if !useSoftwareOnly, let filtered = filteredRegion(snapshot, outputRect: pixelMask, params: params) {
            context.draw(filtered, in: pixelMask)
        } else {
            drawFilteredTiles(snapshot, pixelMask: pixelMask, params: params)
        }
        context.restoreGState()
    }

    private mutating func drawFilteredTiles(
        _ snapshot: CGImage, pixelMask: CGRect, params: RegionFilterParams
    ) {
        var tileParams = params
        tileParams.forceSoftware = true
        let tileLimit: CGFloat = 4096
        var tileY = pixelMask.minY
        while tileY < pixelMask.maxY {
            let tileHeight = min(tileLimit, pixelMask.maxY - tileY)
            var tileX = pixelMask.minX
            while tileX < pixelMask.maxX {
                let tileWidth = min(tileLimit, pixelMask.maxX - tileX)
                let tileRect = CGRect(x: tileX, y: tileY, width: tileWidth, height: tileHeight)
                if let tile = filteredRegion(snapshot, outputRect: tileRect, params: tileParams) {
                    context.draw(tile, in: tileRect)
                }
                tileX += tileLimit
            }
            tileY += tileLimit
        }
    }

    private func filteredRegion(
        _ snapshot: CGImage, outputRect: CGRect, params: RegionFilterParams
    ) -> CGImage? {
        let paddedContextRect = outputRect.insetBy(dx: -params.pad, dy: -params.pad)
            .intersection(params.canvasBounds)
        guard !paddedContextRect.isNull, !paddedContextRect.isEmpty else {
            return nil
        }
        // CGImage.cropping uses top-left pixel coordinates; CGContext is bottom-left.
        let cgCropRect = CGRect(
            x: paddedContextRect.minX,
            y: params.canvasBounds.height - paddedContextRect.maxY,
            width: paddedContextRect.width,
            height: paddedContextRect.height)
        guard let cropped = snapshot.cropping(to: cgCropRect) else {
            return nil
        }
        let translated = CIImage(cgImage: cropped)
            .transformed(by: CGAffineTransform(translationX: paddedContextRect.minX, y: paddedContextRect.minY))
        let clamped = translated.clampedToExtent()
        let filter: CIFilter?
        switch params.effect {
        case .pixelate:
            let pixellate = CIFilter(name: "CIPixellate")
            pixellate?.setValue(clamped, forKey: kCIInputImageKey)
            pixellate?.setValue(max(params.intensity, 1), forKey: kCIInputScaleKey)
            filter = pixellate
        case .blur:
            let blur = CIFilter(name: "CIBoxBlur")
            blur?.setValue(clamped, forKey: kCIInputImageKey)
            blur?.setValue(max(params.intensity, 1), forKey: kCIInputRadiusKey)
            filter = blur
        case .opaqueFill:
            return nil
        }
        guard let output = filter?.outputImage else {
            return nil
        }
        return ObjectDrawer.createCGImage(output, from: outputRect, forceSoftware: params.forceSoftware)
    }

    mutating func drawImage(_ image: ImageObject) {
        guard let asset = assets[image.assetName] else {
            return
        }
        let rect = mapping.rect(image.rect.cgRect)
        let alpha = image.opacity.isFinite ? min(max(image.opacity, 0), 1) : 1
        guard alpha > 0 else {
            return
        }
        context.saveGState()
        if alpha < 1 {
            context.setAlpha(CGFloat(alpha))
        }
        let maxCorner = min(rect.width, rect.height) / 2
        let radius = image.cornerRadius.isFinite ? min(max(CGFloat(image.cornerRadius), 0), maxCorner) : 0
        if radius > 0 {
            let path = CGPath(
                roundedRect: rect,
                cornerWidth: radius,
                cornerHeight: radius, transform: nil)
            context.addPath(path)
            context.clip()
        }
        context.draw(asset, in: rect)
        context.restoreGState()
    }
}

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
            // Marker is white bold text: it needs its dark backdrop.
            context.setFillColor(CGColor(gray: 0.1, alpha: 1))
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
        guard let snapshot = context.makeImage() else {
            return
        }
        let hole = mapping.rect(spotlight.rect.cgRect)
        context.saveGState()
        context.setFillColor(CGColor(gray: 0, alpha: CGFloat(spotlight.dimAlpha)))
        context.fill(
            CGRect(
                origin: .zero,
                size: CGSize(
                    width: context.width, height: context.height)))
        // Punch the rounded hole back to the snapshot: clear, then draw
        // the snapshot clipped to the hole.
        context.saveGState()
        let path = CGPath(
            roundedRect: hole,
            cornerWidth: CGFloat(spotlight.cornerRadius),
            cornerHeight: CGFloat(spotlight.cornerRadius), transform: nil)
        context.addPath(path)
        context.clip()
        context.setBlendMode(.clear)
        context.fill(
            CGRect(
                origin: .zero,
                size: CGSize(
                    width: context.width, height: context.height)))
        context.restoreGState()
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.setBlendMode(.normal)
        context.draw(
            snapshot,
            in: CGRect(
                origin: .zero,
                size: CGSize(
                    width: context.width, height: context.height)))
        context.restoreGState()
        context.restoreGState()
    }

    mutating func applyObscure(_ obscure: ObscureObject) {
        let mask = mapping.rect(obscure.rect.cgRect)
            .intersection(
                CGRect(
                    origin: .zero,
                    size: CGSize(
                        width: context.width, height: context.height)))
        guard !mask.isNull, !mask.isEmpty else {
            return
        }
        switch obscure.effect {
        case .opaqueFill:
            guard var fill = color(obscure.fill) else {
                return
            }
            // Unconditionally solid: force full opacity even if the
            // stored color carries an alpha.
            let opaqueComponents = Array((fill.components ?? [0, 0, 0, 1]).prefix(3)) + [1.0]
            fill =
                CGColor(colorSpace: fill.colorSpace ?? space, components: opaqueComponents)
                ?? CGColor(gray: 0, alpha: 1)
            context.saveGState()
            context.setFillColor(fill)
            context.setBlendMode(.normal)
            context.fill(mask)
            context.restoreGState()
        case .pixelate, .blur:
            guard
                let snapshot = context.makeImage(),
                let filtered = filteredSnapshot(snapshot, effect: obscure.effect, intensity: obscure.intensity)
            else {
                return
            }
            context.saveGState()
            context.clip(to: mask)
            context.draw(
                filtered,
                in: CGRect(
                    origin: .zero,
                    size: CGSize(
                        width: context.width, height: context.height)))
            context.restoreGState()
        }
    }

    private func filteredSnapshot(_ image: CGImage, effect: ObscureEffect, intensity: Double) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filter: CIFilter?
        switch effect {
        case .pixelate:
            let pixellate = CIFilter(name: "CIPixellate")
            pixellate?.setValue(input, forKey: kCIInputImageKey)
            pixellate?.setValue(max(intensity, 1), forKey: kCIInputScaleKey)
            filter = pixellate
        case .blur:
            let blur = CIFilter(name: "CIBoxBlur")
            blur?.setValue(input, forKey: kCIInputImageKey)
            blur?.setValue(max(intensity, 1), forKey: kCIInputRadiusKey)
            filter = blur
        case .opaqueFill:
            return nil
        }
        guard
            let output = filter?.outputImage,
            let rendered = ciContext.createCGImage(output, from: input.extent)
        else {
            return nil
        }
        return rendered
    }

    mutating func drawImage(_ image: ImageObject) {
        guard let asset = assets[image.assetName] else {
            return
        }
        let rect = mapping.rect(image.rect.cgRect)
        context.saveGState()
        if image.cornerRadius > 0 {
            let path = CGPath(
                roundedRect: rect,
                cornerWidth: CGFloat(image.cornerRadius),
                cornerHeight: CGFloat(image.cornerRadius), transform: nil)
            context.addPath(path)
            context.clip()
        }
        context.draw(asset, in: rect)
        context.restoreGState()
    }
}

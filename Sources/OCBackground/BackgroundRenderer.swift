import CoreGraphics
import Foundation

/// Procedural background renderer. Content drawing (shadow, corner
/// clip, composite) shares `FramingCore` with the window framing path
/// so identical inputs produce identical pixels on every surface.
public enum BackgroundRenderer {
    /// Composes `content` onto a canvas under `style`. Custom-image
    /// fills resolve through `assets`; a missing asset falls back to
    /// transparent rather than failing the whole render.
    public static func compose(
        content: CGImage, style: BackgroundStyle,
        assets: (String) -> CGImage? = { _ in nil }
    ) -> CGImage? {
        compose(content: content, style: style, cachedBackground: nil, assets: assets)
    }

    /// Composes `content` onto a canvas under `style`, reusing a
    /// pre-rendered background layer when its pixel dimensions match.
    public static func compose(
        content: CGImage, style: BackgroundStyle,
        cachedBackground: CGImage?,
        assets: (String) -> CGImage? = { _ in nil }
    ) -> CGImage? {
        let contentSize = CGSize(width: content.width, height: content.height)
        let layout = BackgroundLayoutSolver.layout(contentSize: contentSize, style: style)
        let width = Int(layout.canvasSize.width.rounded(.up))
        let height = Int(layout.canvasSize.height.rounded(.up))
        guard width > 0, height > 0 else {
            return nil
        }
        let space = FramingCore.workingColorSpace(for: content)
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: FramingCore.bitsPerComponent(for: content),
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let canvas = CGRect(origin: .zero, size: layout.canvasSize)
        if let cachedBackground, cachedBackground.width == width, cachedBackground.height == height {
            context.draw(cachedBackground, in: canvas)
        } else {
            drawFill(style.fill, in: context, canvas: canvas, space: space, assets: assets)
        }
        let contentRect = CGRect(origin: layout.contentOrigin, size: contentSize)
        // Layout is top-left-origin; the context grows upward.
        let flipped = CGRect(
            x: contentRect.minX, y: layout.canvasSize.height - contentRect.maxY,
            width: contentRect.width, height: contentRect.height)
        FramingCore.drawContent(
            content, in: context, rect: flipped,
            cornerRadius: CGFloat(style.contentCornerRadius),
            shadow: ContentShadow(
                radius: CGFloat(style.shadowRadius), opacity: style.shadowOpacity,
                offsetY: CGFloat(style.shadowOffsetY)))
        return context.makeImage()
    }

    /// Renders only the static background fill layer for a canvas of
    /// `canvasSize` so interactive drags and exports can cache it across
    /// frames. Returns nil for invalid sizes or allocation failure.
    public static func renderBackgroundLayer(
        canvasSize: CGSize,
        style: BackgroundStyle,
        colorSpace: CGColorSpace? = nil,
        bitsPerComponent: Int = 8,
        assets: (String) -> CGImage? = { _ in nil }
    ) -> CGImage? {
        let width = Int(canvasSize.width.rounded(.up))
        let height = Int(canvasSize.height.rounded(.up))
        guard width > 0, height > 0 else {
            return nil
        }
        let space: CGColorSpace
        if let colorSpace, colorSpace.model == .rgb {
            space = colorSpace
        } else {
            space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }
        let resolvedBits = bitsPerComponent == 16 ? 16 : 8
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: resolvedBits,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let canvas = CGRect(origin: .zero, size: canvasSize)
        drawFill(style.fill, in: context, canvas: canvas, space: space, assets: assets)
        return context.makeImage()
    }

    // MARK: - Fills

    static func drawFill(
        _ fill: BackgroundFillSpec, in context: CGContext, canvas: CGRect, space: CGColorSpace,
        assets: (String) -> CGImage?
    ) {
        switch fill {
        case .none:
            context.clear(canvas)
        case .color(let red, let green, let blue, let alpha):
            let color = CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
            context.setFillColor(color)
            context.fill(canvas)
        case .library(let designID):
            guard let design = BackgroundLibrary.design(id: designID) else {
                context.clear(canvas)
                return
            }
            drawSpec(design.spec, in: context, canvas: canvas, space: space)
        case .customImage(let assetName):
            if let image = assets(assetName) {
                FramingCore.drawAspectFill(image, in: context, rect: canvas)
            } else {
                context.clear(canvas)
            }
        }
    }

    static func drawSpec(_ spec: BackgroundSpec, in context: CGContext, canvas: CGRect, space: CGColorSpace) {
        switch spec {
        case .solid(let red, let green, let blue):
            let color = CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
            context.setFillColor(color)
            context.fill(canvas)
        case .linear(let stops, let angleDegrees):
            drawLinear(stops: stops, angleDegrees: angleDegrees, in: context, canvas: canvas, space: space)
        case .radial(let stops, let centerX, let centerY):
            drawRadial(
                stops: stops, center: (x: centerX, y: centerY), in: context, canvas: canvas, space: space)
        case .waves(let base, let crest, let count, let amplitude, let angleDegrees):
            drawWaves(
                shape: WaveShape(
                    base: base, crest: crest, bands: count, amplitude: amplitude, angleDegrees: angleDegrees),
                in: context, canvas: canvas, space: space)
        case .mesh(let corners):
            drawMesh(corners: corners, in: context, canvas: canvas, space: space)
        }
    }

    private static func cgColor(_ rgb: RGB, alpha: Double = 1, space: CGColorSpace) -> CGColor {
        _ = space
        return CGColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
    }

    private static func gradient(stops: [GradientStop], space: CGColorSpace) -> CGGradient? {
        let sorted = stops.sorted { $0.position < $1.position }
        guard sorted.count >= 2 else {
            return nil
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? space
        let colors = sorted.map { cgColor($0.color, space: srgb) } as CFArray
        let locations = sorted.map { CGFloat($0.position) }
        return CGGradient(
            colorsSpace: srgb, colors: colors,
            locations: locations)
    }

    private static func drawLinear(
        stops: [GradientStop], angleDegrees: Double, in context: CGContext, canvas: CGRect, space: CGColorSpace
    ) {
        // Angle 0 points up; 90 points right. Endpoints span the canvas
        // diagonal so every angle covers the corners.
        let radians = CGFloat(angleDegrees) * .pi / 180
        let direction = CGVector(dx: sin(radians), dy: cos(radians))
        let center = CGPoint(x: canvas.midX, y: canvas.midY)
        let half = (abs(canvas.width * direction.dx) + abs(canvas.height * direction.dy)) / 2
        let start = CGPoint(x: center.x - direction.dx * half, y: center.y - direction.dy * half)
        let end = CGPoint(x: center.x + direction.dx * half, y: center.y + direction.dy * half)
        if let gradient = gradient(stops: stops, space: space) {
            context.drawLinearGradient(
                gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        } else if let first = stops.first {
            context.setFillColor(cgColor(first.color, space: space))
            context.fill(canvas)
        }
    }

    private static func drawRadial(
        stops: [GradientStop], center: (x: Double, y: Double),
        in context: CGContext, canvas: CGRect, space: CGColorSpace
    ) {
        let resolved = CGPoint(
            x: canvas.minX + CGFloat(center.x) * canvas.width, y: canvas.minY + CGFloat(center.y) * canvas.height)
        let radius = max(canvas.width, canvas.height)
        if let gradient = gradient(stops: stops, space: space) {
            context.drawRadialGradient(
                gradient, startCenter: resolved, startRadius: 0,
                endCenter: resolved, endRadius: radius,
                options: [.drawsAfterEndLocation])
        } else if let first = stops.first {
            context.setFillColor(cgColor(first.color, space: space))
            context.fill(canvas)
        }
    }

    /// Wave bands bundled so the renderer stays within the parameter
    /// limit.
    fileprivate struct WaveShape: Sendable {
        var base: RGB
        var crest: RGB
        var bands: Int
        var amplitude: Double
        var angleDegrees: Double
    }
}

extension BackgroundRenderer {
    fileprivate static func drawWaves(
        shape: WaveShape, in context: CGContext, canvas: CGRect, space: CGColorSpace
    ) {
        context.setFillColor(cgColor(shape.base, space: space))
        context.fill(canvas)
        guard shape.bands > 0 else {
            return
        }
        // Deterministic sine bands: band i interpolates base→crest by a
        // phase-shifted sine of x, drawn as stacked translucent strips.
        context.saveGState()
        context.translateBy(x: canvas.midX, y: canvas.midY)
        context.rotate(by: CGFloat(shape.angleDegrees) * .pi / 180)
        context.translateBy(x: -canvas.midX, y: -canvas.midY)
        let expanded = canvas.insetBy(dx: -canvas.width, dy: -canvas.height)
        let strips = 48
        for index in 0..<strips {
            let fraction = Double(index) / Double(strips)
            let stripY = expanded.minY + CGFloat(fraction) * expanded.height
            let stripHeight = expanded.height / CGFloat(strips) + 1
            let path = CGMutablePath()
            let steps = 64
            for step in 0...steps {
                let cursorX = expanded.minX + CGFloat(step) / CGFloat(steps) * expanded.width
                let phase = Double(step) / Double(steps) * Double(shape.bands) * 2 * .pi + fraction * .pi
                let offset = sin(phase) * CGFloat(shape.amplitude) * expanded.height
                let point = CGPoint(x: cursorX, y: stripY + offset)
                if step == 0 {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
            }
            // Blend base→crest across the strip index for depth.
            let blend = 0.15 + 0.55 * fraction
            let color = RGB(
                red: shape.base.red + (shape.crest.red - shape.base.red) * blend,
                green: shape.base.green + (shape.crest.green - shape.base.green) * blend,
                blue: shape.base.blue + (shape.crest.blue - shape.base.blue) * blend)
            context.saveGState()
            context.addPath(path)
            context.setStrokeColor(cgColor(color, space: space))
            context.setLineWidth(stripHeight)
            context.strokePath()
            context.restoreGState()
        }
        context.restoreGState()
    }

    fileprivate static func drawMesh(corners: [RGB], in context: CGContext, canvas: CGRect, space: CGColorSpace) {
        // Bilinear blend of four corner colors across a coarse grid.
        // Order: top-left, top-right, bottom-right, bottom-left.
        let palette =
            corners
            + Array(repeating: corners.first ?? RGB(red: 0, green: 0, blue: 0), count: max(4 - corners.count, 0))
        let topLeft = palette[0]
        let topRight = palette[1]
        let bottomRight = palette[2]
        let bottomLeft = palette[3]
        let cells = 24
        let cellWidth = canvas.width / CGFloat(cells)
        let cellHeight = canvas.height / CGFloat(cells)
        for row in 0..<cells {
            for column in 0..<cells {
                let fractionX = (Double(column) + 0.5) / Double(cells)
                let fractionY = (Double(row) + 0.5) / Double(cells)
                let top = RGB(
                    red: topLeft.red + (topRight.red - topLeft.red) * fractionX,
                    green: topLeft.green + (topRight.green - topLeft.green) * fractionX,
                    blue: topLeft.blue + (topRight.blue - topLeft.blue) * fractionX)
                let bottom = RGB(
                    red: bottomLeft.red + (bottomRight.red - bottomLeft.red) * fractionX,
                    green: bottomLeft.green + (bottomRight.green - bottomLeft.green) * fractionX,
                    blue: bottomLeft.blue + (bottomRight.blue - bottomLeft.blue) * fractionX)
                let mixed = RGB(
                    red: top.red + (bottom.red - top.red) * fractionY,
                    green: top.green + (bottom.green - top.green) * fractionY,
                    blue: top.blue + (bottom.blue - top.blue) * fractionY)
                context.setFillColor(cgColor(mixed, space: space))
                context.fill(
                    CGRect(
                        x: canvas.minX + CGFloat(column) * cellWidth,
                        y: canvas.minY + CGFloat(row) * cellHeight,
                        width: cellWidth + 0.5, height: cellHeight + 0.5))
            }
        }
    }
}

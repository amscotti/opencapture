import CoreGraphics
import CoreImage
import CoreText
import Foundation
import OCBackground

/// Deterministic annotation renderer: the same document renders the
/// same pixels for canvas preview, region tiles, and flattened export.
/// No randomness anywhere — pixelate and blur are pure convolutions —
/// so repeated preview/export/reopen cycles are bit-identical and no
/// seed needs persisting.
public enum AnnotationRenderer {
    // MARK: - Entry points

    /// Flattens the document: content extent (crop ∪ objects) over the
    /// expand fill, objects in render order, then the background style.
    public static func render(_ document: AnnotationDocument) -> CGImage? {
        render(document, region: nil)
    }

    /// Renders one canvas-space region (top-left-origin base pixels).
    /// Long images page through region tiles so preview never holds a
    /// 20k-pixel raster; export still renders the full extent.
    public static func render(_ document: AnnotationDocument, region: CGRect?) -> CGImage? {
        let extent = document.contentExtent
        let target = region?.intersection(extent) ?? extent
        guard !target.isNull, target.width >= 1, target.height >= 1 else {
            return nil
        }
        let width = Int(target.width.rounded(.up))
        let height = Int(target.height.rounded(.up))
        guard width > 0, height > 0 else {
            return nil
        }
        let space = AnnotationRaster.workingColorSpace(for: document.baseImage)
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let mapping = CoordinateMapping(extent: target)
        // Expand fill under everything.
        if let fill = document.canvas.expandFill.cgColor(in: space) {
            context.setFillColor(fill)
            context.fill(CGRect(origin: .zero, size: CGSize(width: width, height: height)))
        }
        drawBase(document, mapping: mapping, in: context)
        var drawer = ObjectDrawer(
            context: context, mapping: mapping, space: space,
            assets: document.imageAssets)
        for object in document.renderOrder {
            drawer.draw(object)
        }
        guard let content = context.makeImage() else {
            return nil
        }
        // Region tiles never apply the background: it belongs to the
        // full flattened output only.
        if region != nil {
            return content
        }
        return composeBackground(content: content, document: document)
    }

    /// Content-only render: objects over the base with no background
    /// composition. Callers that must measure the *content* (Auto
    /// Balance) use this so an existing background canvas cannot make
    /// the opaque bounds cover the whole padded canvas.
    public static func renderContent(_ document: AnnotationDocument) -> CGImage? {
        render(document, region: nil, includeBackground: false)
    }

    /// Renders the document, optionally skipping background
    /// composition (full output only; region tiles never compose).
    public static func render(
        _ document: AnnotationDocument, region: CGRect?, includeBackground: Bool
    ) -> CGImage? {
        guard includeBackground else {
            var plain = document
            plain.background = .none
            return render(plain, region: region)
        }
        return render(document, region: region)
    }

    /// Renders the document reusing an optional pre-rendered static
    /// background layer (`BackgroundRenderer.renderBackgroundLayer`).
    public static func render(_ document: AnnotationDocument, cachedBackground: CGImage?) -> CGImage? {
        guard case .styled(let style) = document.background else {
            return render(document, region: nil, includeBackground: false)
        }
        guard let content = renderContent(document) else {
            return nil
        }
        return BackgroundRenderer.compose(
            content: content, style: style, cachedBackground: cachedBackground,
            assets: { document.imageAssets[$0] })
    }

    private static func composeBackground(
        content: CGImage, document: AnnotationDocument
    ) -> CGImage? {
        if case .styled(let style) = document.background {
            return BackgroundRenderer.compose(
                content: content, style: style,
                assets: { document.imageAssets[$0] })
        }
        return content
    }

    /// Draws the base image clipped to the crop rect: the crop cuts
    /// the base, while objects outside it still render (auto-expand).
    private static func drawBase(
        _ document: AnnotationDocument, mapping: CoordinateMapping, in context: CGContext
    ) {
        context.saveGState()
        context.clip(to: mapping.rect(document.canvas.cropRect.cgRect))
        context.draw(
            document.baseImage,
            in: mapping.rect(
                CGRect(
                    origin: .zero,
                    size: CGSize(width: document.baseImage.width, height: document.baseImage.height))))
        context.restoreGState()
    }

    // MARK: - Coordinates

    /// Maps top-left-origin canvas rects/points to a context whose
    /// bitmap covers `extent`.
    struct CoordinateMapping {
        var extent: CGRect

        func point(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x - extent.minX, y: extent.maxY - point.y)
        }

        func rect(_ rect: CGRect) -> CGRect {
            let standard = rect.standardized
            return CGRect(
                x: standard.minX - extent.minX,
                y: extent.maxY - standard.maxY,
                width: standard.width, height: standard.height)
        }
    }
}

// MARK: - Object drawing

struct ObjectDrawer {
    var context: CGContext
    var mapping: AnnotationRenderer.CoordinateMapping
    var space: CGColorSpace
    var assets: [String: CGImage]

    private static let hardwareCIContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let softwareCIContext = CIContext(options: [.useSoftwareRenderer: true])

    static func createCGImage(_ image: CIImage, from extent: CGRect, forceSoftware: Bool) -> CGImage? {
        if !forceSoftware, let rendered = hardwareCIContext.createCGImage(image, from: extent) {
            return rendered
        }
        return softwareCIContext.createCGImage(image, from: extent)
    }

    mutating func draw(_ object: AnnotationObject) {
        switch object {
        case .arrow, .line, .shape, .pencil, .highlighter:
            drawStroke(object)
        case .text, .counter, .spotlight, .obscure, .image, .unknown:
            drawPlaced(object)
        }
    }

    func color(_ color: AnnotationColor) -> CGColor? {
        color.cgColor(in: space)
    }

}

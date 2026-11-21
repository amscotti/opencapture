import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCExport
import OCPlatform
import OCSettings
import OCText
import Observation

/// Bounds cache access, canvas sampling, and project
/// bookkeeping for the editor model.
extension EditorModel {
    /// Cached bounds for the current source revision, for highlighter
    /// snapping. Never blocks on recognition.
    func cachedBounds() async -> [TextBound] {
        await textBounds.cachedBounds(for: document.sourceRevision)?.bounds ?? []
    }

    /// Runs detection for the current source revision and awaits it.
    /// The highlighter path reads the cache; this primes it.
    public func primeTextBounds() async {
        let revision = document.sourceRevision
        lastBoundsRevision = revision
        await textBounds.prune(keeping: revision)
        _ = await textBounds.bounds(for: document.baseImage, sourceRevision: revision)
    }

    // MARK: - Canvas geometry and sampling

    /// Background layout solving the full canvas size and content origin
    /// inside it (`.zero` when `document.background == .none`).
    public var backgroundLayout: BackgroundLayout {
        let extent = document.contentExtent
        let contentSize = CGSize(
            width: max(extent.width.rounded(.up), 0),
            height: max(extent.height.rounded(.up), 0))
        if case .styled(let style) = document.background {
            return BackgroundLayoutSolver.layout(contentSize: contentSize, style: style)
        }
        return BackgroundLayout(canvasSize: contentSize, contentOrigin: .zero)
    }

    /// Shared view geometry aligning the rendered raster (including any
    /// background padding and proxy scale) with annotation canvas coordinates.
    public func canvasGeometry(fullImage: CGImage) -> CanvasGeometry {
        let layout = backgroundLayout
        let scale = proxyPolicy.scale * zoom
        let imageOrigin = CGPoint(
            x: layout.contentOrigin.x * scale,
            y: layout.contentOrigin.y * scale)
        return CanvasGeometry(
            extent: document.contentExtent,
            imageSize: CGSize(width: fullImage.width, height: fullImage.height),
            proxyScale: proxyPolicy.scale,
            zoom: zoom,
            imageOrigin: imageOrigin)
    }

    /// Samples the rendered pixel under a canvas point (eyedropper on
    /// the canvas — no permission needed).
    public func sampleCanvas(at point: CGPoint) -> AnnotationColor? {
        guard let renderedImage else {
            return nil
        }
        let extent = document.contentExtent
        let origin = backgroundLayout.contentOrigin
        let column = Int((origin.x + (point.x - extent.minX)).rounded())
        let row = Int((origin.y + (point.y - extent.minY)).rounded())
        guard
            column >= 0, row >= 0, column < renderedImage.width, row < renderedImage.height,
            let data = renderedImage.dataProvider?.data as Data?,
            renderedImage.bitsPerComponent == 8, renderedImage.bitsPerPixel == 32,
            let layout = BitmapByteLayout.rgba32(
                alphaInfo: renderedImage.alphaInfo, bitmapInfo: renderedImage.bitmapInfo)
        else {
            return nil
        }
        let bytesPerRow = renderedImage.bytesPerRow
        // Memory row 0 is the top row for these contexts.
        let offset = row * bytesPerRow + column * 4
        guard offset >= 0, offset + 3 < data.count else {
            return nil
        }
        let isPremultiplied: Bool
        switch renderedImage.alphaInfo {
        case .premultipliedFirst, .premultipliedLast:
            isPremultiplied = true
        default:
            isPremultiplied = false
        }
        return data.withUnsafeBytes { raw -> AnnotationColor? in
            guard let base = raw.baseAddress else {
                return nil
            }
            let address = base.advanced(by: offset)
            let rawRed = address.advanced(by: layout.red).load(as: UInt8.self)
            let rawGreen = address.advanced(by: layout.green).load(as: UInt8.self)
            let rawBlue = address.advanced(by: layout.blue).load(as: UInt8.self)
            let rawAlpha = layout.alpha.map { address.advanced(by: $0).load(as: UInt8.self) } ?? 255
            guard rawAlpha > 0 else {
                return nil
            }
            let alpha = Double(rawAlpha) / 255.0
            let scale = isPremultiplied ? (1.0 / alpha) : 1.0
            return AnnotationColor(
                red: min(Double(rawRed) / 255.0 * scale, 1.0),
                green: min(Double(rawGreen) / 255.0 * scale, 1.0),
                blue: min(Double(rawBlue) / 255.0 * scale, 1.0),
                alpha: alpha)
        }
    }

    // MARK: - Project bookkeeping

    /// Registers an asset without an undo step. Callers follow with
    /// the command that references it (its revision bump covers the
    /// render); orphaned assets on undo are harmless.
    func registerAsset(name: String, image: CGImage) {
        project.document.imageAssets[name] = image
    }

    public func markSaved(sourceURL: URL?) {
        project.document.markSaved()
        project.sourceURL = sourceURL
        renderedRevision = .max
        render()
    }

    public func replaceProject(_ project: LoadedProject) {
        self.project = project
        stack.clear()
        undoManager?.removeAllActions()
        selection.removeAll()
        editingTextID = nil
        draftTextID = nil
        cropSession = nil
        lastBoundsRevision = 0
        invalidateRenderCache()
        render()
        refreshTextBoundsIfNeeded()
    }
}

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

    // MARK: - Canvas sampling

    /// Samples the rendered pixel under a canvas point (eyedropper on
    /// the canvas — no permission needed).
    public func sampleCanvas(at point: CGPoint) -> AnnotationColor? {
        guard let renderedImage else {
            return nil
        }
        let extent = document.contentExtent
        let column = Int((point.x - extent.minX).rounded())
        let row = Int((point.y - extent.minY).rounded())
        guard
            column >= 0, row >= 0, column < renderedImage.width, row < renderedImage.height,
            let data = renderedImage.dataProvider?.data as Data?,
            renderedImage.bitsPerComponent == 8, renderedImage.bitsPerPixel == 32
        else {
            return nil
        }
        let bytesPerRow = renderedImage.bytesPerRow
        // Memory row 0 is the top row for these contexts.
        let offset = row * bytesPerRow + column * 4
        guard offset + 3 < data.count else {
            return nil
        }
        let alphaFirst: Bool
        switch renderedImage.alphaInfo {
        case .premultipliedFirst, .first, .noneSkipFirst:
            alphaFirst = true
        default:
            alphaFirst = false
        }
        return data.withUnsafeBytes { raw -> AnnotationColor? in
            guard let base = raw.baseAddress else {
                return nil
            }
            let address = base.advanced(by: offset)
            let red: UInt8
            let green: UInt8
            let blue: UInt8
            let alpha: UInt8
            if alphaFirst {
                alpha = address.load(as: UInt8.self)
                red = address.advanced(by: 1).load(as: UInt8.self)
                green = address.advanced(by: 2).load(as: UInt8.self)
                blue = address.advanced(by: 3).load(as: UInt8.self)
            } else {
                red = address.load(as: UInt8.self)
                green = address.advanced(by: 1).load(as: UInt8.self)
                blue = address.advanced(by: 2).load(as: UInt8.self)
                alpha = address.advanced(by: 3).load(as: UInt8.self)
            }
            return AnnotationColor(
                red: Double(red) / 255, green: Double(green) / 255,
                blue: Double(blue) / 255, alpha: Double(alpha) / 255)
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
        selection.removeAll()
        editingTextID = nil
        cropSession = nil
        renderedRevision = .max
        render()
    }
}

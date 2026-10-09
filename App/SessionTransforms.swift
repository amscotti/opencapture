import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCExport
import OCSettings
import OCUIOverlay

/// Card annotate and transform flows for the live session (QAO-02,
/// QAO-04). Annotate hands the card's pixels to the editor; transforms
/// reorient the card's in-memory image and re-stage its file, exactly
/// like Retina-to-1x replacement — nothing writes back to disk until
/// the user saves.
extension SessionController {
    // MARK: - Annotate

    func annotate(item: QAOItem?) {
        guard let item else {
            return
        }
        onAnnotateItem?(item)
    }

    func annotateLastCapture() {
        guard let item = newestCaptureItem else {
            AlertPresenter.show(OCError(code: .noRecentCapture))
            return
        }
        onAnnotateItem?(item)
    }

    // MARK: - Transforms

    func applyTransform(_ action: QAOAction, item: QAOItem?) async throws {
        guard let item else {
            return
        }
        let orientation: ObjectTransforms.Orientation
        switch action {
        case .rotateLeft:
            orientation = .rotate90CCW
        case .rotateRight:
            orientation = .rotate90CW
        case .flipHorizontal:
            orientation = .flipHorizontal
        case .flipVertical:
            orientation = .flipVertical
        default:
            return
        }
        guard let reoriented = AnnotationRaster.reorient(try item.resolvedImage(), orientation) else {
            throw OCError(code: .captureFailed, recovery: .retry)
        }
        let snapshot = await settings.current()
        let format = item.prepared.encoded.format
        let quality = format == .jpeg ? snapshot.jpegQuality : snapshot.heicQuality
        let prepared = try await pipeline.prepareFile(
            image: reoriented, filename: item.filename,
            format: format, quality: quality)
        release(item: item)
        qaoModel.replaceImage(
            id: item.id, fullImage: reoriented, thumbnail: makeThumbnail(reoriented),
            prepared: prepared, scale: item.scale)
        // No toast: the card visibly changes, and nothing is saved yet.
    }
}

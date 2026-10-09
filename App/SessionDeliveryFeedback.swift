import CoreGraphics
import Foundation
import OCCore
import OCDesign
import OCExport
import OCSettings
import OCUIOverlay

extension SessionController {
    /// Temporary-file failure keeps encoded bytes and pixels available
    /// for Copy, Annotate and a later Save retry.
    func prepareCaptureOutput(
        image: CGImage, filename: String, format: ExportImageFormat, quality: Double
    ) async throws -> (PreparedImage, OCError?) {
        let encoded = try await Task.detached(priority: .userInitiated) {
            try ImageEncoder.encode(image, format: format, quality: quality)
        }.value
        do {
            return (try await pipeline.stageImage(encoded: encoded, filename: filename), nil)
        } catch let error as OCError {
            return (PreparedImage(encoded: encoded, filename: filename), error)
        } catch {
            return (
                PreparedImage(encoded: encoded, filename: filename),
                OCError(code: .fileStageFailed, recovery: .chooseDifferentLocation)
            )
        }
    }

    /// Present before secondary actions so a failed output never hides
    /// the completed capture. Feedback reflects completed side effects.
    func completeCaptureDelivery(
        presentation: QAOPresentation, plan: OutputPlan, copySucceeded: Bool, outputError: OCError?
    ) async {
        presentQAO(presentation)
        let output = presentation.output
        if plan.pin {
            await pinImage(output.image, name: presentation.filename)
        }
        if plan.openEditor, let newest = newestCaptureItem {
            onAnnotateItem?(newest)
        }
        await recordCapture(
            output: output, encodedData: presentation.prepared.encoded.data, filename: presentation.filename,
            savedURL: presentation.savedURL, snapshot: presentation.snapshot)
        if presentation.snapshot.soundsEnabled {
            sound.playCaptureSound()
        }
        if let outputError {
            let presented = ErrorPresentation.present(outputError)
            toastNearQAO("\(presented.title) \(presented.message)", style: .warning)
        } else if presentation.savedURL != nil {
            toastNearQAO(OCOverlayStrings.saved)
        } else if plan.copyImage, copySucceeded {
            toastNearQAO(OCOverlayStrings.copied)
        }
        await coordinator.clearFrozen()
    }
}

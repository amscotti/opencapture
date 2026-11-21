import AppKit
import Foundation
import OCCore
import OCRecording
import OCSettings
import OCUIRecording

/// Camera-monitor mapping for the live recording run: converts the
/// on-screen bubble's frame into the export decision's normalized
/// rect (REC-06). Lives in its own file to keep the actions file
/// within the length rule.
extension SessionController {
    /// The on-screen camera monitor moved or resized: the export
    /// placement follows it (REC-06 position/size). The decision
    /// updates immediately; journaling is debounced so a drag does not
    /// spam the event stream.
    func cameraMonitorFrameChanged(_ frame: NSRect, run: RecordingRun?) {
        guard let run, run.selection.cameraEnabled, !run.cameraDecision.fullscreen,
            let target = run.targetFrameAppKit,
            target.width > 0, target.height > 0,
            let bubbleModel = run.bubbleModel
        else {
            return
        }
        // Normalized monitor rect inside the recorded target.
        let aspect = CameraBubbleLayout.aspectRatio(for: run.cameraDecision.shape)
        let width = min(max(bubbleModel.size / target.width, 0.05), 0.9)
        let height = min(width * (Double(target.width) / Double(target.height)) / aspect, 0.9)
        let centerX = (frame.midX - target.minX) / target.width
        let centerYAppKit = (frame.midY - target.minY) / target.height
        // NormalizedRect is top-left origin; AppKit y grows upward.
        let centerY = 1 - centerYAppKit
        let margin = CameraBubbleLayout.marginFraction
        let originX = min(max(centerX - width / 2, margin), max(1 - margin - width, margin))
        let originY = min(max(centerY - height / 2, margin), max(1 - margin - height, margin))
        run.cameraDecision.rect = NormalizedRect(
            x: originX, y: originY, width: width, height: max(height, 0.01))
        run.cameraDecisionGeneration += 1
        let generation = run.cameraDecisionGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard let current = self.recordingRun, current === run,
                current.cameraDecisionGeneration == generation
            else {
                return
            }
            await current.service.recordCameraDecision(current.cameraDecision)
        }
    }

    static func cameraOutputSize(
        geometry: OutputGeometry, windowFrameQuartz: CGRect?, scale: Double
    ) -> (width: Int, height: Int) {
        if geometry.sourceWidth > 0, geometry.sourceHeight > 0 {
            return (geometry.sourceWidth, geometry.sourceHeight)
        }
        if let frame = windowFrameQuartz {
            return (
                max(Int((frame.width * scale).rounded()), 16),
                max(Int((frame.height * scale).rounded()), 16)
            )
        }
        return (1920, 1080)
    }
}

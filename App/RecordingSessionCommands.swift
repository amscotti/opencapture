import Foundation

/// Menu/hotkey entry points for HUD actions that were pointer-only:
/// discard and the camera toggles. Each toasts when idle and
/// otherwise runs the same path as its HUD button.
extension SessionController {
    /// Menu/hotkey discard: toasts when idle, else runs the
    /// confirmed HUD discard path.
    func discardRecordingCommand() {
        guard phase == .recording, recordingRun != nil else {
            toastNearQAO(OCAppStrings.recordingNotRecording, style: .warning)
            return
        }
        discardRecording()
    }

    /// Menu/hotkey camera toggle: toasts when idle; a run without a
    /// camera has nothing to toggle.
    func toggleRecordingCameraCommand() {
        guard phase == .recording, recordingRun != nil else {
            toastNearQAO(OCAppStrings.recordingNotRecording, style: .warning)
            return
        }
        toggleRecordingCamera()
    }

    /// Menu/hotkey camera-fullscreen toggle: toasts when idle; a run
    /// without a camera has nothing to toggle.
    func toggleRecordingCameraFullscreenCommand() {
        guard phase == .recording, recordingRun != nil else {
            toastNearQAO(OCAppStrings.recordingNotRecording, style: .warning)
            return
        }
        toggleRecordingCameraFullscreen()
    }
}

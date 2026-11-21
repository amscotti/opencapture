import AppKit
import OCCore

/// Command wiring for the composition root: handler registration and
/// dispatch with busy/unavailable feedback. Lives outside the delegate
/// so both files stay under the body-length rule.
extension AppDelegate {
    func registerCommandHandlers() {
        registerAppHandlers()
        registerCaptureHandlers()
        registerRecordingHandlers()
        registerTextHandlers()
        registerOverlayHandlers()
        registerWorkflowHandlers()
    }

    private func registerAppHandlers() {
        commands.on(.about) { _ in
            NSApplication.shared.orderFrontStandardAboutPanel(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        commands.on(.openSettings) { [weak self] _ in
            self?.openSettings()
        }
        commands.on(.showSettingsHotkey) { [weak self] _ in
            self?.openSettings()
        }
        commands.on(.showOnboarding) { [weak self] _ in
            self?.showOnboarding()
        }
        commands.on(.quit) { _ in
            NSApplication.shared.terminate(nil)
        }
    }

    private func registerCaptureHandlers() {
        commands.on(.captureArea) { [weak self] _ in
            Task { [weak self] in await self?.session.startCapture(kind: .area) }
        }
        commands.on(.captureWindow) { [weak self] _ in
            Task { [weak self] in await self?.session.startCapture(kind: .window) }
        }
        commands.on(.captureDisplay) { [weak self] _ in
            Task { [weak self] in await self?.session.startCapture(kind: .display) }
        }
        commands.on(.captureScroll) { [weak self] _ in
            Task { [weak self] in await self?.session.startCapture(kind: .scroll) }
        }
        commands.on(.captureAllInOne) { [weak self] _ in
            Task { [weak self] in await self?.session.startAllInOne() }
        }
        commands.on(.captureRetake) { [weak self] _ in
            Task { [weak self] in await self?.session.retakeLastArea() }
        }
        commands.on(.captureAndCopy) { [weak self] _ in
            // Area capture whose confirmation copies (WF-02): the
            // selection overlay runs in the normal area mode and the
            // copy override travels with the confirm.
            Task { [weak self] in await self?.session.startCaptureAndCopy() }
        }
    }

    private func registerRecordingHandlers() {
        commands.on(.recordArea) { [weak self] _ in
            Task { [weak self] in await self?.session.startRecording(mode: .record) }
        }
        commands.on(.recordWindow) { [weak self] _ in
            Task { [weak self] in await self?.session.startRecording(mode: .window) }
        }
        commands.on(.recordDisplay) { [weak self] _ in
            Task { [weak self] in await self?.session.startRecording(mode: .display) }
        }
        commands.on(.recordStop) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.stopRecordingCommand() }
        }
        commands.on(.recordPauseResume) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.pauseResumeRecordingCommand() }
        }
        commands.on(.recordRestart) { [weak self] _ in
            Task { [weak self] in await self?.session.restartRecordingCommand() }
        }
        commands.on(.recordMuteMic) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.toggleRecordingMicMute() }
        }
        commands.on(.recordDiscard) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.discardRecordingCommand() }
        }
        commands.on(.recordToggleCamera) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.toggleRecordingCameraCommand() }
        }
        commands.on(.recordCameraFullscreen) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.toggleRecordingCameraFullscreenCommand() }
        }
    }

    private func registerTextHandlers() {
        commands.on(.textCapture) { [weak self] _ in
            Task { [weak self] in await self?.session.startTextCapture() }
        }
        commands.on(.textFromFile) { [weak self] _ in
            Task { [weak self] in await self?.session.textFromFile() }
        }
        commands.on(.textFromClipboard) { [weak self] _ in
            Task { [weak self] in await self?.session.textFromClipboard() }
        }
    }

    private func registerOverlayHandlers() {
        commands.on(.focusOverlays) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.focusOverlays() }
        }
        commands.on(.restoreLastClosed) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.restoreLastClosed() }
        }
        commands.on(.annotateLastCapture) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.annotateLastCapture() }
        }
        commands.on(.openFile) { [weak self] _ in
            Task { @MainActor [weak self] in self?.editorDocuments.openFilePicker() }
        }
    }

    private func registerWorkflowHandlers() {
        commands.on(.showHistory) { [weak self] _ in
            Task { @MainActor [weak self] in self?.showHistory() }
        }
        commands.on(.hideOverlays) { [weak self] _ in
            Task { [weak self] in await self?.session.toggleOverlaysHidden() }
        }
        commands.on(.pinsShowAll) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.pinManager?.showAll() }
        }
        commands.on(.pinsHideAll) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.pinManager?.hideAll() }
        }
        commands.on(.pinsCloseAll) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.pinManager?.closeAll() }
        }
        commands.on(.pinsUnlockAll) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.pinManager?.unlockAll() }
        }
        commands.on(.pinLastCapture) { [weak self] _ in
            Task { @MainActor [weak self] in self?.session.pinLastCapture() }
        }
    }

    /// Dispatches one command with a fresh busy verdict. Busy and
    /// unavailable outcomes surface feedback instead of failing silently.
    func dispatchCommand(_ action: ActionID, source: CommandSource) {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            commands.isBusy = session.isBusy
            switch commands.dispatch(CommandRequest(action: action, source: source)) {
            case .performed:
                break
            case .unavailable(let reason):
                OCLog.app.error(
                    "command unavailable: \(action.rawValue, privacy: .public) \(reason ?? "", privacy: .public)")
            case .busy:
                session.noteBusy()
            }
        }
    }

    func shouldTerminateApplication(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if hasBlockingDirtyWindows(in: sender) {
            return .terminateCancel
        }
        if session.recordingRun != nil || session.phase == .recording {
            awaitRecordingFinalizationAndReply()
            return .terminateLater
        }
        return .terminateNow
    }

    private func hasBlockingDirtyWindows(in app: NSApplication) -> Bool {
        for window in app.windows where window.isVisible {
            guard let delegate = window.delegate,
                delegate.responds(to: #selector(NSWindowDelegate.windowShouldClose(_:)))
            else {
                continue
            }
            if window.isDocumentEdited {
                window.makeKeyAndOrderFront(nil)
                app.activate(ignoringOtherApps: true)
            }
            if delegate.windowShouldClose?(window) == false {
                window.makeKeyAndOrderFront(nil)
                app.activate(ignoringOtherApps: true)
                return true
            }
        }
        return false
    }

    private func awaitRecordingFinalizationAndReply() {
        guard terminationTask == nil else {
            return
        }
        if let run = session.recordingRun, !run.isFinalizing {
            session.finalizeRecording()
        }
        terminationTask = Task { @MainActor [weak self] in
            while let self, self.session.recordingRun != nil || self.session.phase == .recording {
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.terminationTask = nil
            NSApplication.shared.reply(toApplicationShouldTerminate: true)
        }
    }
}

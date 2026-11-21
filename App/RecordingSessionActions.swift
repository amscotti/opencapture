import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCDesign
import OCExport
import OCHistory
import OCPlatform
import OCRecording
import OCSettings
import OCUIOverlay
import OCUIRecording

/// Recording countdown, service callbacks, HUD actions, and
/// stop/discard/teardown for the live session.
extension SessionController {
    // MARK: - Countdown and callbacks

    func showRecordingCountdown(seconds: Int) {
        guard seconds > 0 else {
            return
        }
        let model = RecordingCountdownModel()
        model.onTick = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, await self.snapshotSoundsEnabled() else {
                    return
                }
                self.sound.playTickSound()
            }
        }
        model.onCancel = { [weak self] in
            Task { @MainActor [weak self] in self?.cancelRecordingCountdown() }
        }
        let panel = FloatingPanelController<RecordingCountdownView>()
        recordingCountdownPanel = panel
        panel.onClose = { [weak self] in
            Task { @MainActor [weak self] in self?.cancelRecordingCountdown() }
        }
        panel.show(
            content: RecordingCountdownView(model: model),
            size: NSSize(width: 260, height: 250),
            title: OCAppStrings.recordingCountdownTitle)
        recordingCountdownModel = model
    }

    private func snapshotSoundsEnabled() async -> Bool {
        await settings.current().soundsEnabled
    }

    func noteCountdownTick(_ remaining: Int, soundsEnabled: Bool) {
        guard let run = recordingRun else {
            return
        }
        if !run.countdownStarted {
            run.countdownStarted = true
            recordingCountdownModel?.start(seconds: remaining)
            if soundsEnabled {
                sound.playTickSound()
            }
            return
        }
        recordingCountdownModel?.tick()
    }

    private func cancelRecordingCountdown() {
        guard let run = recordingRun else {
            dismissRecordingCountdown()
            return
        }
        dismissRecordingCountdown()
        Task {
            await run.service.discard()
            await teardownRecording(expected: run)
        }
    }

    func dismissRecordingCountdown() {
        recordingCountdownPanel?.onClose = nil
        recordingCountdownPanel?.dismiss()
        recordingCountdownPanel = nil
        recordingCountdownModel = nil
    }

    func noteMicLevel(_ level: Float) {
        recordingRun?.micLevel = level
    }

    func noteSystemLevel(_ level: Float) {
        recordingRun?.systemLevel = level
    }

    func noteMicSilent(_ silent: Bool) {
        guard silent, let run = recordingRun, !run.micSilentNoted else {
            return
        }
        run.micSilentNoted = true
        toastNearQAO(OCAppStrings.recordingMicSilent, style: .warning)
    }

    func noteChord(_ chord: String) {
        guard let run = recordingRun else {
            return
        }
        run.chordGeneration += 1
        let generation = run.chordGeneration
        run.hudModel.showChord(chord)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let run = self?.recordingRun, run.chordGeneration == generation else {
                return
            }
            run.hudModel.showChord(nil)
        }
    }

    func noteServicePhase(_ phase: RecordingPhase) async {
        guard let run = recordingRun else {
            return
        }
        switch phase {
        case .idle:
            break
        case .countdown:
            run.hudModel.setPhase(.countdown)
        case .recording:
            dismissRecordingCountdown()
            run.hudModel.setPhase(.recording)
            if run.selection.cameraEnabled {
                await run.service.recordCameraDecision(run.cameraDecision)
            }
            startRecordingTimer(run: run)
            sound.playCaptureSound()
        case .paused:
            run.hudModel.setPhase(.paused)
        case .finalizing:
            run.hudModel.setPhase(.finalizing)
        }
    }

    // MARK: - Timer and actions

    private func startRecordingTimer(run: RecordingRun) {
        run.timer?.invalidate()
        run.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.tickRecording(run: run) }
        }
    }

    private func tickRecording(run: RecordingRun) async {
        guard recordingRun === run else {
            return
        }
        if let fatal = await run.service.fatalError {
            abortRecording(with: fatal, expected: run)
            return
        }
        let elapsed = await run.service.elapsedOutputTime()
        run.hudModel.tick(elapsedSeconds: elapsed)
        onRecordingElapsed?(elapsed)
        run.hudModel.pushLevels(
            mic: Double(run.micLevel), system: Double(run.systemLevel),
            at: ProcessInfo.processInfo.systemUptime)
        switch await run.service.phase {
        case .recording:
            run.hudModel.setPhase(.recording)
        case .paused:
            run.hudModel.setPhase(.paused)
        case .countdown, .finalizing, .idle:
            break
        }
    }

    func pauseRecording() {
        guard let run = recordingRun else {
            return
        }
        Task {
            await run.service.pause()
            run.hudModel.setPhase(.paused)
        }
    }

    func resumeRecording() {
        guard let run = recordingRun else {
            return
        }
        Task {
            await run.service.resume()
            run.hudModel.setPhase(.recording)
        }
    }

    /// Menu/hotkey stop: no-ops with a toast when idle.
    func stopRecordingCommand() {
        guard phase == .recording, recordingRun != nil else {
            toastNearQAO(OCAppStrings.recordingNotRecording, style: .warning)
            return
        }
        finalizeRecording()
    }

    /// Menu/hotkey pause/resume: toggles the live run, toasts when idle.
    func pauseResumeRecordingCommand() {
        guard let run = recordingRun, phase == .recording else {
            toastNearQAO(OCAppStrings.recordingNotRecording, style: .warning)
            return
        }
        Task {
            switch await run.service.phase {
            case .recording:
                await run.service.pause()
                run.hudModel.setPhase(.paused)
            case .paused:
                await run.service.resume()
                run.hudModel.setPhase(.recording)
            case .idle, .countdown, .finalizing:
                break
            }
        }
    }

    func toggleRecordingMicMute() {
        guard let run = recordingRun else {
            return
        }
        Task {
            let muted = !(await run.service.isMicMuted)
            await run.service.setMicMuted(muted)
            run.hudModel.setMicMuted(muted)
        }
    }

    func toggleRecordingCamera() {
        guard let run = recordingRun, run.selection.cameraEnabled else {
            return
        }
        run.cameraDecision.visible.toggle()
        let decision = run.cameraDecision
        run.hudModel.setCamera(visible: decision.visible, fullscreen: decision.fullscreen)
        if decision.visible {
            run.bubble?.show()
        } else {
            run.bubble?.hide()
        }
        Task {
            await run.service.recordCameraDecision(decision)
        }
    }

    func toggleRecordingCameraFullscreen() {
        guard let run = recordingRun, run.selection.cameraEnabled else {
            return
        }
        run.cameraDecision.fullscreen.toggle()
        if run.cameraDecision.fullscreen {
            run.savedCameraRect = run.cameraDecision.rect
            run.cameraDecision.rect = CameraBubbleLayout.fullscreenRect(
                outputWidth: run.cameraOutputWidth, outputHeight: run.cameraOutputHeight,
                cameraAspect: 16 / 9)
        } else {
            run.cameraDecision.rect =
                run.savedCameraRect
                ?? CameraBubbleLayout.rect(
                    outputWidth: run.cameraOutputWidth, outputHeight: run.cameraOutputHeight,
                    cameraAspect: CameraBubbleLayout.aspectRatio(for: run.cameraDecision.shape),
                    position: run.selection.cameraPosition)
            run.savedCameraRect = nil
        }
        let decision = run.cameraDecision
        run.hudModel.setCamera(visible: decision.visible, fullscreen: decision.fullscreen)
        Task {
            await run.service.recordCameraDecision(decision)
        }
    }

    // MARK: - Stop, discard, teardown

    /// Stops the live run and delivers the finished recording.
    func finalizeRecording() {
        guard let run = recordingRun, phase == .recording, !run.isFinalizing else {
            return
        }
        run.isFinalizing = true
        run.hudModel.setPhase(.finalizing)
        run.hudModel.setFinalizeProgress(0)
        run.timer?.invalidate()
        run.timer = nil
        Task {
            let servicePhase = await run.service.phase
            guard recordingRun === run else { return }
            let isStarting: Bool =
                switch servicePhase {
                case .idle, .countdown: true
                default: false
                }
            if isStarting {
                run.isFinalizing = false
                await run.service.discard()
                await teardownRecording(expected: run)
                return
            }
            do {
                let finished = try await run.service.stop(progress: { [weak self] value in
                    Task { @MainActor [weak self] in
                        guard let self, self.recordingRun === run else { return }
                        run.hudModel.setFinalizeProgress(value)
                    }
                })
                guard recordingRun === run else { return }
                await deliverRecording(finished, selection: run.selection)
            } catch let ocError as OCError {
                if ocError.code == .recordingCancelled {
                    await teardownRecording(expected: run)
                } else {
                    abortRecording(with: ocError, expected: run, finalizationEnded: true)
                }
            } catch {
                abortRecording(
                    with: OCError(code: .recordingFinalizeFailed, recovery: .retry), expected: run,
                    finalizationEnded: true)
            }
        }
    }

    /// Discards the live run after confirmation. Staged work never
    /// reaches final destinations; the retained bundle (if any) is
    /// removed with the run.
    func discardRecording() {
        guard let run = recordingRun, phase == .recording, !run.isFinalizing else {
            return
        }
        guard confirmDiscardRecording() else {
            return
        }
        run.hudModel.setDiscarding(true)
        Task {
            await run.service.discard()
            await teardownRecording(expected: run)
        }
    }

    /// Restarts the live run after confirmation: discards staged work,
    /// then begins a new run with the same setup (no second trip
    /// through target selection). Nothing records until the new run's
    /// own countdown/consent completes.
    func restartRecordingCommand() async {
        guard phase == .recording, let run = recordingRun, !run.isFinalizing else {
            toastNearQAO(OCAppStrings.recordingNotRecording, style: .warning)
            return
        }
        guard confirmDiscardRecording() else {
            return
        }
        let selection = run.selection
        run.hudModel.setDiscarding(true)
        await run.service.discard()
        await teardownRecording(expected: run)
        await beginRecordingRun(selection: selection)
    }

    /// Shared discard confirmation: stopping early throws away the
    /// recording, whether the next step is idle or a fresh run.
    private func confirmDiscardRecording() -> Bool {
        let alert = NSAlert()
        alert.messageText = OCAppStrings.recordingDiscardTitle
        alert.informativeText = OCAppStrings.recordingDiscardMessage
        alert.alertStyle = .warning
        alert.addButton(withTitle: OCAppStrings.recordingDiscardConfirm)
        alert.addButton(withTitle: OCAppStrings.cancel)
        NSApplication.shared.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

}

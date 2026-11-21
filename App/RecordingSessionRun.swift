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

/// Recording run construction for the live session: permission
/// verification, input/source resolution, service wiring, and
/// the environment lease.
extension SessionController {
    // MARK: - Run

    func beginRecordingRun(selection: RecordingSetupSelection) async {
        guard recordingRun == nil else { return }
        phase = .capturing
        let snapshot = await settings.current()
        guard phase == .capturing, recordingRun == nil else { return }
        guard await verifyRecordingPermissions(selection: selection) else {
            return
        }
        guard phase == .capturing, recordingRun == nil else { return }
        guard let inputs = resolveRecordingInputs(selection: selection, snapshot: snapshot) else {
            return
        }
        guard let sources = makeRecordingSources(selection: selection, inputs: inputs) else {
            inputs.hud.hide()
            inputs.bubble?.hide()
            abortRecording(with: OCError(code: .recordingTargetGone))
            return
        }
        let paths = OCPaths.default()
        let runID = UUID()
        let service = RecordingService(
            config: inputs.config, geometry: inputs.geometry,
            countdownSeconds: selection.clampedCountdown,
            screen: sources.screen,
            systemAudio: inputs.config.systemAudio ? sources.screen.systemAudio : nil,
            mic: sources.mic, camera: sources.camera,
            events: selection.needsInputMonitoring ? sources.bridge : nil,
            stagingRoot: paths.recordingsTemp, retainedRoot: paths.sources,
            callbacks: recordingCallbacks(soundsEnabled: snapshot.soundsEnabled, runID: runID))
        let run = RecordingRun(
            service: service, hud: inputs.hud, hudModel: inputs.hudModel,
            bubble: inputs.bubble, bubbleModel: inputs.bubbleModel, applier: sources.applier,
            selection: selection, cameraDecision: sources.decision,
            cameraOutputWidth: sources.cameraOutputWidth,
            cameraOutputHeight: sources.cameraOutputHeight,
            targetFrameAppKit: inputs.targetFrameAppKit, id: runID)
        recordingRun = run
        wireHUD(run: run)
        phase = .recording
        // Remember the confirmed capture devices so the next setup
        // starts where this one did (Settings promises device memory).
        rememberConfirmedSetup(selection: selection, target: inputs.target)
        // Environment lease before the countdown: the display stays
        // awake and the Focus engages while counting down.
        await startRecordingService(run: run) {
            await self.acquireRecordingLease(selection: selection, applier: sources.applier)
        }
    }

    /// The stop/discard/restart commands are live during the lease and
    /// countdown awaits; a superseded run's failure must never touch
    /// the session state a newer run now owns.
    func handleRecordingStartFailure(run: RecordingRun, error: Error) {
        guard recordingRun === run else {
            return
        }
        let ocError: OCError
        if let typed = error as? OCError {
            ocError = typed
        } else if error is CancellationError {
            ocError = OCError(code: .recordingCancelled)
        } else {
            ocError = OCError(code: .recordingFailed, recovery: .retry)
        }
        abortRecording(with: ocError, expected: run)
    }

    /// Persists the confirmed mic/camera choice (enabled sources only);
    /// turning a source off keeps the last known device.
    private func rememberConfirmedSetup(selection: RecordingSetupSelection, target: RecordingTarget) {
        var area: StoredArea?
        if case .area(let rect, let displayID) = target,
            let display = snapshots.first(where: { $0.displayID == displayID })
        {
            area = StoredArea(rectAppKit: rect, displayID: displayID, displayFrame: display.frame)
        }
        let rememberedArea = area
        Task {
            try? await settings.update { snapshot in
                if selection.micEnabled { snapshot.recording.micDeviceUID = selection.micUID }
                if selection.cameraEnabled { snapshot.recording.cameraDeviceUID = selection.cameraUID }
                if snapshot.recording.rememberLastArea, let rememberedArea {
                    snapshot.recording.lastRecordingArea = rememberedArea
                }
            }
        }
    }

    /// Verifies capture permissions: screen first (may prompt), then
    /// mic/camera when enabled. Denials abort before anything
    /// starts.
    private func verifyRecordingPermissions(selection: RecordingSetupSelection) async -> Bool {
        guard await permissions.verifyCaptureAccess() else {
            abortRecording(with: OCError(code: .recordingPermissionDenied, recovery: .openSettings))
            return false
        }
        if selection.micEnabled {
            let mic = await permissions.request(.microphone)
            guard mic.status(.microphone) == .granted else {
                abortRecording(with: OCError(code: .recordingPermissionDenied, recovery: .openSettings))
                return false
            }
        }
        if selection.cameraEnabled {
            let camera = await permissions.request(.camera)
            guard camera.status(.camera) == .granted else {
                abortRecording(with: OCError(code: .recordingPermissionDenied, recovery: .openSettings))
                return false
            }
        }
        return true
    }

    /// Resolves the target, geometry, and engine config, showing the
    /// HUD first so its window joins the exclusion list. Nil aborts
    /// with `recordingTargetGone` (no HUD is showing yet).
    private func resolveRecordingInputs(
        selection: RecordingSetupSelection, snapshot: OCSettingsSnapshot
    ) -> RecordingRunInputs? {
        guard
            let target = RecordingRunBuilder.target(
                for: selection.target,
                area: pendingRecordingArea,
                snapshots: snapshots)
        else {
            abortRecording(with: OCError(code: .recordingTargetGone))
            return nil
        }
        let mainHeight = coordinator.mainHeight
        let geometry = RecordingRunBuilder.geometry(
            target: target,
            windowFrameQuartz: pendingRecordingWindowFrame,
            snapshots: snapshots,
            mainHeightPoints: mainHeight)
        let targetFrameAppKit = Self.targetFrame(
            target: target, windowFrameQuartz: pendingRecordingWindowFrame,
            snapshots: snapshots, mainHeight: mainHeight)
        // The HUD shows first so its window joins the exclusion
        // list: controls never appear in the output.
        let hudModel = RecordingHUDModel()
        hudModel.showsMicMeter = selection.micEnabled
        hudModel.showsSystemMeter = selection.systemAudioEnabled && !selection.gifFlavor
        hudModel.setPhase(.countdown)
        let hud = RecordingHUDController()
        hud.show(
            model: hudModel, position: selection.hudPosition,
            within: Self.screen(containing: targetFrameAppKit)?.visibleFrame)
        let (bubble, bubbleModel) = makeBubble(selection: selection, targetFrame: targetFrameAppKit)
        var excluding = overlayWindowIDs()
        if let hudWindow = hud.windowNumber {
            excluding.append(hudWindow)
        }
        if let bubbleWindow = bubble?.windowNumber {
            excluding.append(bubbleWindow)
        }
        if selection.excludeDesktopIcons {
            excluding += DesktopWindowLocator.locate(
                in: LiveWindowInfoProvider().currentWindows())
        }
        let config = RecordingRunBuilder.config(
            selection: selection, target: target,
            retention: RecordingRunBuilder.RetentionPolicy(
                history: snapshot.historyRetention,
                editableSources: snapshot.recording.retainEditableSources),
            retinaDownscale: snapshot.recording.retinaDownscale,
            excludingWindowIDs: excluding)
        return RecordingRunInputs(
            target: target, geometry: geometry, mainHeight: mainHeight,
            config: config, excluding: excluding, hud: hud, hudModel: hudModel,
            bubble: bubble, bubbleModel: bubbleModel, targetFrameAppKit: targetFrameAppKit)
    }

    /// The recorded target in AppKit screen points, for mapping the
    /// camera monitor's live frame into output space.
    static func targetFrame(
        target: RecordingTarget, windowFrameQuartz: CGRect?, snapshots: [DisplaySnapshot],
        mainHeight: CGFloat
    ) -> CGRect? {
        switch target {
        case .area(let rect, _):
            return rect
        case .window:
            guard let quartz = windowFrameQuartz else {
                return nil
            }
            return OCGeometry.quartzToAppKit(quartz, mainHeightPoints: mainHeight)
        case .display(let displayID):
            return snapshots.first { $0.displayID == displayID }?.frame
        }
    }

    /// Shows the camera bubble with the HUD so its window joins
    /// the exclusion list too: the monitor never appears in the
    /// output. It renders a placeholder until tap previews land.
    private func makeBubble(selection: RecordingSetupSelection, targetFrame: CGRect?) -> (
        CameraBubbleController?, CameraBubbleModel?
    ) {
        guard selection.cameraEnabled else {
            return (nil, nil)
        }
        let model = CameraBubbleModel(
            shape: selection.cameraShape, mirrored: selection.cameraMirrored)
        let controller = CameraBubbleController()
        controller.show(
            model: model, within: Self.screen(containing: targetFrame)?.visibleFrame,
            position: selection.cameraPosition)
        return (controller, model)
    }

    /// The display that should host recording chrome (HUD, camera
    /// monitor): the one containing the recorded target, falling back
    /// to the main display.
    private static func screen(containing frame: CGRect?) -> NSScreen? {
        guard let frame else {
            return NSScreen.main
        }
        return NSScreen.screens.filter { $0.frame.intersects(frame) }.max {
            let left = $0.frame.intersection(frame)
            let right = $1.frame.intersection(frame)
            return left.width * left.height < right.width * right.height
        } ?? NSScreen.main
    }

    /// Builds live sources for resolved inputs. Nil means the stream
    /// request failed (the caller hides the HUD and aborts).
    private func makeRecordingSources(
        selection: RecordingSetupSelection, inputs: RecordingRunInputs
    ) -> RecordingRunSources? {
        guard
            let request = RecordingRunBuilder.streamRequest(
                target: inputs.target, preset: inputs.config.preset,
                retinaDownscale: inputs.config.retinaDownscale,
                windowFrameQuartz: pendingRecordingWindowFrame,
                environment: StreamRequestEnvironment(
                    snapshots: snapshots, mainHeightPoints: inputs.mainHeight,
                    capturesAudio: inputs.config.systemAudio,
                    excludingWindowIDs: inputs.excluding))
        else {
            return nil
        }
        let screen = LiveScreenRecorder(request: request)
        let mic =
            inputs.config.mic == nil ? nil : LiveMicRecorder(deviceUID: inputs.config.mic?.deviceUID)
        let camera: (any CameraSource)? = {
            guard inputs.config.camera != nil else {
                return nil
            }
            let live = LiveCameraRecorder(deviceUID: inputs.config.camera?.deviceUID)
            // The tap feeds the on-screen bubble without touching the
            // frames the service records.
            guard let bubbleModel = inputs.bubbleModel else {
                return live
            }
            let tap = CameraPreviewTap(wrapping: live)
            tap.onPreview = { image in
                Task { @MainActor [weak bubbleModel] in
                    bubbleModel?.setFrame(image)
                }
            }
            return tap
        }()
        let bridge = RecordingInputBridge()
        let applier = LiveEnvironmentApplier(
            focusBridge: FocusBridge(
                enterShortcutName: selection.focusShortcutName,
                exitShortcutName: selection.focusExitShortcutName))
        let cameraOutput = Self.cameraOutputSize(
            geometry: inputs.geometry, windowFrameQuartz: pendingRecordingWindowFrame,
            scale: inputs.geometry.pixelsPerPoint)
        let decision = CameraEditDecision(
            shape: selection.cameraShape,
            rect: CameraBubbleLayout.rect(
                outputWidth: cameraOutput.width, outputHeight: cameraOutput.height,
                cameraAspect: CameraBubbleLayout.aspectRatio(for: selection.cameraShape),
                position: selection.cameraPosition),
            mirrored: selection.cameraMirrored)
        return RecordingRunSources(
            screen: screen, mic: mic, camera: camera, bridge: bridge, applier: applier,
            cameraOutputWidth: cameraOutput.width, cameraOutputHeight: cameraOutput.height,
            decision: decision)
    }

    /// Acquires the environment lease (display sleep, dimming,
    /// Focus) for the run.
    private func acquireRecordingLease(
        selection: RecordingSetupSelection, applier: LiveEnvironmentApplier
    ) async -> EnvironmentLease? {
        var clauses: [EnvironmentClause] = []
        if selection.preventDisplaySleep {
            clauses.append(.preventDisplaySleep)
        }
        if selection.disableDimming {
            clauses.append(.disableDimming)
        }
        if selection.focusShortcutName != nil {
            clauses.append(.focusBridge)
        }
        return await EnvironmentLease.acquire(clauses, using: applier)
    }

    private func recordingCallbacks(soundsEnabled: Bool, runID: UUID) -> RecordingCallbacks {
        RecordingCallbacks(
            onCountdownTick: { [weak self] remaining in
                Task { @MainActor [weak self] in
                    guard let self, self.recordingRun?.id == runID else { return }
                    self.noteCountdownTick(remaining, soundsEnabled: soundsEnabled)
                }
            },
            onMicLevel: { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.recordingRun?.id == runID else { return }
                    self.noteMicLevel(level)
                }
            },
            onSystemLevel: { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.recordingRun?.id == runID else { return }
                    self.noteSystemLevel(level)
                }
            },
            onMicSilent: { [weak self] silent in
                Task { @MainActor [weak self] in
                    guard let self, self.recordingRun?.id == runID else { return }
                    self.noteMicSilent(silent)
                }
            },
            onKeyChord: { [weak self] chord in
                Task { @MainActor [weak self] in
                    guard let self, self.recordingRun?.id == runID else { return }
                    self.noteChord(chord)
                }
            },
            onPhase: { [weak self] phase in
                Task { @MainActor [weak self] in
                    guard let self, let run = self.recordingRun, run.id == runID,
                        !run.isFinalizing || phase == .finalizing || phase == .idle
                    else { return }
                    await self.noteServicePhase(phase)
                }
            },
            onStreamStopped: { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let run = self.recordingRun, run.id == runID else { return }
                    let presented = ErrorPresentation.present(OCError(code: .recordingTargetGone))
                    self.toastNearQAO("\(presented.title) \(presented.message)", style: .warning)
                    if !run.isFinalizing {
                        self.finalizeRecording()
                    }
                }
            })
    }

    private func wireHUD(run: RecordingRun) {
        let model = run.hudModel
        model.onPause = { [weak self] in self?.pauseRecording() }
        model.onResume = { [weak self] in self?.resumeRecording() }
        model.onStop = { [weak self] in self?.finalizeRecording() }
        model.onDiscard = { [weak self] in self?.discardRecording() }
        model.onToggleMicMute = { [weak self] in self?.toggleRecordingMicMute() }
        model.onToggleCamera = { [weak self] in self?.toggleRecordingCamera() }
        model.onToggleCameraFullscreen = { [weak self] in self?.toggleRecordingCameraFullscreen() }
        model.setCamera(visible: run.selection.cameraEnabled, fullscreen: false)
        run.bubbleModel?.onToggleFullscreen = { [weak self] in self?.toggleRecordingCameraFullscreen() }
        run.bubble?.onFrameChange = { [weak self, weak run] frame in
            self?.cameraMonitorFrameChanged(frame, run: run)
        }
    }
}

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

/// Live recording run state: the engine service, HUD, environment
/// lease, tick timer, and the decisions the HUD mutates. Owned by
/// the session controller for exactly one run (setup Start to
/// delivery/discard), then released.
@MainActor
final class RecordingRun {
    let id: UUID
    let service: RecordingService
    let hud: RecordingHUDController
    let hudModel: RecordingHUDModel
    let bubble: CameraBubbleController?
    let bubbleModel: CameraBubbleModel?
    let applier: LiveEnvironmentApplier
    var lease: EnvironmentLease?
    var timer: Timer?
    var selection: RecordingSetupSelection
    var cameraDecision: CameraEditDecision
    var savedCameraRect: NormalizedRect?
    var cameraOutputWidth: Int
    var cameraOutputHeight: Int
    /// The recorded target in screen points (camera monitor mapping).
    var targetFrameAppKit: CGRect?
    /// Generation counter that debounces camera-decision journaling
    /// while the monitor bubble is dragged.
    var cameraDecisionGeneration = 0
    var micSilentNoted = false
    var countdownStarted = false
    var chordGeneration = 0
    var micLevel: Float = 0
    var systemLevel: Float = 0
    /// Latches when a stop begins finalizing. The session phase stays
    /// `.recording` through delivery, so menu/hotkey stop, discard,
    /// and restart must re-check this flag: a second `service.stop()`
    /// throws at `.finalizing` and the abort path would discard the
    /// recording that the first stop is already delivering.
    var isFinalizing = false

    init(
        service: RecordingService,
        hud: RecordingHUDController,
        hudModel: RecordingHUDModel,
        bubble: CameraBubbleController? = nil,
        bubbleModel: CameraBubbleModel? = nil,
        applier: LiveEnvironmentApplier,
        selection: RecordingSetupSelection,
        cameraDecision: CameraEditDecision,
        cameraOutputWidth: Int,
        cameraOutputHeight: Int,
        targetFrameAppKit: CGRect? = nil, id: UUID = UUID()
    ) {
        self.service = service
        self.hud = hud
        self.hudModel = hudModel
        self.bubble = bubble
        self.bubbleModel = bubbleModel
        self.applier = applier
        self.selection = selection
        self.cameraDecision = cameraDecision
        self.cameraOutputWidth = cameraOutputWidth
        self.cameraOutputHeight = cameraOutputHeight
        self.targetFrameAppKit = targetFrameAppKit
        self.id = id
    }
}

/// Recording entry and setup for the live session. Run
/// construction lives in RecordingSessionRun, countdown/actions in
/// RecordingSessionActions, delivery in RecordingSessionDelivery.
extension SessionController {
    // MARK: - Entry

    /// Starts the recording flow through target selection. The
    /// overlay confirms area/window/display targets (record mode
    /// drags areas and clicks windows); the confirmation routes to
    /// recording setup.
    func startRecording(mode: OverlayMode = .record, gif: Bool = false, fromAIO: Bool = false) async {
        guard !isBusy else {
            toastNearQAO(ErrorPresentation.present(OCError(code: .sessionBusy)).title, style: .warning)
            return
        }
        aioSession = fromAIO
        pendingRecordingGIF = gif
        phase = .selecting(kind: .record)
        await runSelection(mode: mode)
    }

    /// Local URL `record` command: opens setup with the requested
    /// mode and flavor prefilled. Setup stays the consent surface:
    /// nothing records without an explicit Start.
    func urlRecord(mode: URLCommand.CaptureMode?, gif: Bool) async {
        let overlayMode: OverlayMode =
            switch mode {
            case .area: .record
            case .window: .window
            case .display: .display
            case nil: .record
            }
        await startRecording(mode: overlayMode, gif: gif)
    }

    // MARK: - Setup

    /// Routes an overlay confirmation in record mode to setup.
    func openRecordingSetup(result: SelectionResult) async {
        stageRecordingPending(result: result)
        guard
            let resolved = RecordingRunBuilder.resolveTarget(result, snapshots: snapshots)
        else {
            await cancelled()
            return
        }
        phase = .recordingSetup
        let snapshot = await settings.current()
        let permissions = RecordingRunBuilder.permissions(await permissions.refresh())
        let model = RecordingSetupModel(
            selection: setupSelection(choice: resolved.choice, snapshot: snapshot),
            permissions: permissions,
            microphones: RecordingRunBuilder.deviceOptions(MediaDevices.audioInputs()),
            cameras: RecordingRunBuilder.deviceOptions(MediaDevices.cameras()),
            freeBytes: freeBytesOnVolume())
        model.onProbeSelection = { [weak self, weak model] in
            guard let self, let model else {
                return
            }
            self.probeRecordingCapability(model: model)
        }
        showRecordingSetupPanel(model: model)
        probeRecordingCapability(model: model)
    }

    /// Stages the confirmed target for setup and the later run.
    private func stageRecordingPending(result: SelectionResult) {
        pendingRecordingArea = nil
        pendingRecordingWindow = nil
        pendingRecordingWindowFrame = nil
        switch result {
        case .area(let rect):
            pendingRecordingArea = rect
        case .window(let window):
            pendingRecordingWindow = window
            pendingRecordingWindowFrame = window.frameQuartzPoints
        case .display:
            break
        }
    }

    /// Builds the setup selection from prefs plus the confirmed
    /// target (display targets resolve their live name).
    private func setupSelection(
        choice: RecordingTargetChoice, snapshot: OCSettingsSnapshot
    ) -> RecordingSetupSelection {
        var selection = RecordingSetupSelection(prefs: snapshot.recording, target: choice)
        selection.gifFlavor = pendingRecordingGIF
        if case .display(let index, _) = choice {
            selection.target = .display(
                index: index,
                name: RecordingRunBuilder.displayName(index: index, snapshots: snapshots))
        }
        return selection
    }

    /// Shows the setup form in a floating panel.
    private func showRecordingSetupPanel(model: RecordingSetupModel) {
        let panel = FloatingPanelController<RecordingSetupView>()
        recordingSetupPanel = panel
        panel.onClose = { [weak self] in
            Task { @MainActor [weak self] in self?.cancelRecordingSetup() }
        }
        panel.show(
            content: RecordingSetupView(
                model: model,
                displayNames: RecordingRunBuilder.displayNames(snapshots: snapshots),
                onStart: { [weak self] in self?.setupStart(model: model) },
                onCancel: { [weak self] in self?.cancelRecordingSetup() }),
            size: NSSize(width: 540, height: 700),
            title: OCAppStrings.recordingSetupTitle)
    }

    /// Probes preset/codec capability while the user reads the form;
    /// the warnings update when the verdict lands.
    private func probeRecordingCapability(model: RecordingSetupModel) {
        let probe = model.beginCapabilityProbe()
        Task { [weak self, weak model] in
            let capability = await RecordingRunBuilder.capability(
                preset: probe.preset, codec: probe.codec)
            guard let self, self.phase == .recordingSetup else {
                return
            }
            model?.completeCapabilityProbe(probe, verdict: capability)
        }
    }

    private func setupStart(model: RecordingSetupModel) {
        guard phase == .recordingSetup, model.canStart else {
            return
        }
        let selection = model.selection
        pendingRecordingGIF = false
        dismissRecordingSetup()
        phase = .capturing
        Task {
            await beginRecordingRun(selection: selection)
        }
    }

    func cancelRecordingSetup() {
        guard phase == .recordingSetup else {
            return
        }
        pendingRecordingGIF = false
        dismissRecordingSetup()
        Task {
            await coordinator.reset()
        }
        phase = .idle
    }

    private func dismissRecordingSetup() {
        recordingSetupPanel?.dismiss()
        recordingSetupPanel = nil
    }

    private func freeBytesOnVolume() -> Int64? {
        let values = try? FileManager.default.attributesOfFileSystem(
            forPath: NSHomeDirectory())
        if let free = values?[.systemFreeSize] as? Int {
            return Int64(free)
        }
        return nil
    }
}

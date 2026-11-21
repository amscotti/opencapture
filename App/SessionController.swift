import AppKit
import CoreGraphics
import Foundation
import OCCapture
import OCCore
import OCDesign
import OCExport
import OCHistory
import OCPlatform
import OCRecording
import OCSettings
import OCUIOverlay
import OCUIRecording

/// Live capture session owner (App composition root): idle → selecting
/// → capturing → naming/output → idle. One live session owns the
/// overlay and capture path; conflicting commands report busy while
/// independent cards and documents stay usable.
@MainActor
final class SessionController {
    enum Phase: Equatable {
        case idle
        case selecting(kind: CaptureKind)
        case selectingText
        case capturing
        case recordingSetup
        case recording
    }

    // Internal for the delivery extension in SessionDelivery.swift.
    let settings: SettingsStore
    let pipeline: ExportPipeline
    let clipboard = ClipboardService()
    let finder = FinderService()
    let sound = SoundService()
    let displays: any DisplayProvider

    let qaoModel = QAOModel()
    lazy var qaoController = QAOController(
        model: qaoModel,
        onAction: { [weak self] action, item in self?.handleQAO(action: action, item: item) },
        dragURL: { [weak self] item in self?.dragSnapshotFile(for: item) })
    let naming = NamingDialogController()
    /// Rename dialogs, each on its own controller so a rename can
    /// never resolve the pending ask-for-name result of an in-flight
    /// capture as a cancel.
    var activeRenames: [NamingDialogController] = []
    let toast = ToastWindowController()

    var snapshots: [DisplaySnapshot] = []
    var frontAppName = ""
    var dragFiles: [UUID: URL] = [:]

    /// Opens a card's image in the annotation editor. Injected by the
    /// composition root, which owns the document controller.
    var onAnnotateItem: ((QAOItem) -> Void)?
    /// Opens a history/pin image in the annotation editor.
    var onAnnotateHistoryImage: ((CGImage, String) -> Void)?
    /// Opens a history project working copy in the editor.
    var onOpenHistoryProject: ((URL) -> Void)?
    /// Studio open handlers (history projects, bundles, movies).
    var studioOpen: StudioOpenHandlers?
    /// Reports live recording elapsed seconds (nil when no run is
    /// active) so the menu bar can show the timer.
    var onRecordingElapsed: ((Double?) -> Void)?
    /// Durable history store, injected by the composition root.
    var historyStore: HistoryStore?
    /// Pin fleet, injected by the composition root.
    var pinManager: PinManager?

    /// The newest card, for Annotate Last Capture.
    var newestCaptureItem: QAOItem? {
        qaoModel.items.first
    }

    let permissions: PermissionService
    let coordinator: CaptureCoordinator
    var phase: Phase = .idle
    var selection: SelectionOverlayController?
    /// True while the live session was launched from All-In-One, so
    /// confirms remember the entry mode. Consumed on confirm.
    var aioSession = false
    var pendingFormatOverride: ExportImageFormat?
    var pendingFramingOverride: WindowFramingPrefs?
    /// One-shot copy override for capture-and-copy (WF-02): consumed
    /// at delivery, cleared on cancel/abort so later captures follow
    /// the configured rules again.
    var pendingCopyOverride = false
    var scrollSetupPanel: FloatingPanelController<ScrollSetupView>?
    var scrollProgressPanel: FloatingPanelController<ScrollProgressView>?
    var scrollStopRequested = false
    var countdownPanel: FloatingPanelController<CountdownView>?
    var textResultPanel: FloatingPanelController<TextResultView>?
    var recordingSetupPanel: FloatingPanelController<RecordingSetupView>?
    var recordingCountdownPanel: FloatingPanelController<RecordingCountdownView>?
    var recordingRun: RecordingRun?
    var pendingRecordingGIF = false
    var pendingRecordingArea: CGRect?
    var pendingRecordingWindow: ShareableWindow?
    var pendingRecordingWindowFrame: CGRect?
    var recordingCountdownModel: RecordingCountdownModel?
    var trimPanel: FloatingPanelController<TrimView>?
    var trimModel: TrimPanelModel?
    var trimCancelBox: TrimCancelBox?

    var isBusy: Bool {
        if case .idle = phase {
            return false
        }
        return true
    }

    init(
        settings: SettingsStore,
        permissions: PermissionService,
        capture: CaptureService = CaptureService(gateway: LiveSCKGateway()),
        files: JournaledFileStore,
        displays: any DisplayProvider = NSScreenDisplayProvider()
    ) {
        self.settings = settings
        self.permissions = permissions
        coordinator = CaptureCoordinator(capture: capture)
        pipeline = ExportPipeline(files: files)
        self.displays = displays
        qaoModel.onAction = { [weak self] action, item in self?.handleQAO(action: action, item: item) }
        qaoModel.onRelease = { [weak self] item in self?.release(item: item) }
        qaoModel.onError = { [weak self] error in
            self?.toastNearQAO(ErrorPresentation.present(error).message, style: .error)
        }
    }

    // MARK: - Entry

    func startCapture(kind: CaptureKind, fromAIO: Bool = false) async {
        guard !isBusy else {
            toastNearQAO(ErrorPresentation.present(OCError(code: .sessionBusy)).title, style: .warning)
            return
        }
        aioSession = fromAIO
        phase = .selecting(kind: kind)
        await runSelection(mode: OverlayMode(captureKind: kind))
    }

    /// Capture-and-copy (WF-02): an area selection whose confirmation
    /// copies regardless of the configured after-capture rules.
    func startCaptureAndCopy() async {
        guard !isBusy else {
            toastNearQAO(ErrorPresentation.present(OCError(code: .sessionBusy)).title, style: .warning)
            return
        }
        aioSession = false
        pendingCopyOverride = true
        phase = .selecting(kind: .area)
        await runSelection(mode: .area)
    }

    /// Pins the newest capture card to the screen (WF-02).
    func pinLastCapture() {
        guard let item = newestCaptureItem else {
            AlertPresenter.show(OCError(code: .noRecentCapture))
            return
        }
        pinItem(item)
    }

    func focusOverlays() {
        qaoController.focus()
    }

    func restoreLastClosed() {
        let hadTransient = qaoModel.lastClosed != nil
        qaoModel.restoreLastClosed()
        Task {
            // No transient card survived: fall back to the newest
            // history entry, presented as a card.
            if !hadTransient, let history = historyStore,
                let latest = await history.latest(), latest.kind.isAvailable,
                latest.kind != .project
            {
                await historyRestore(entry: latest)
            }
            await refreshQAO()
        }
    }

    /// Reports a busy dispatch (the command center declined to run a
    /// conflicting command while this session is live).
    func noteBusy() {
        toastNearQAO(ErrorPresentation.present(OCError(code: .sessionBusy)).title, style: .warning)
    }

    // MARK: - Selection

    func fetchWindows(required: Bool) async throws -> [ShareableWindow] {
        do {
            return try await coordinator.fetchWindows()
        } catch {
            if required {
                throw error
            }
            OCLog.capture.error("window list unavailable; continuing without snap targets")
            return []
        }
    }

    func presentOverlay(
        mode: OverlayMode, windows: [ShareableWindow], frozenBadge: Bool, dimOpacity: Double,
        recordingPrefs: RecordingPrefs? = nil
    ) async {
        var frames: [UInt32: CGImage] = [:]
        for snapshot in snapshots {
            if let image = await coordinator.frozenImage(for: snapshot.displayID) {
                frames[snapshot.displayID] = image
            }
        }
        let model = SelectionModel(
            displays: snapshots, windows: windows, mainHeightPoints: coordinator.mainHeight,
            frozenFrames: frames,
            freezeBadgeVisible: frozenBadge && !(phase == .selecting(kind: .record) && !aioSession))
        model.overlayDimOpacity = dimOpacity
        model.mode = mode
        if mode == .record, let prefs = recordingPrefs,
            let area = prefs.rememberedArea(displays: snapshots.map { ($0.displayID, $0.frame) })
        {
            model.setSelection(area)
            model.refineAfterRelease = true
        }
        model.onConfirm = { [weak self, weak model] result, controlHeld in
            let shiftHeld = model?.shiftHeldAtConfirm ?? false
            // A mid-selection switch to the record chip records; the
            // confirm-time mode travels with the result.
            let mode = model?.mode ?? mode
            Task { [weak self] in
                await self?.confirmed(
                    result: result, controlHeld: controlHeld, shiftHeld: shiftHeld, mode: mode)
            }
        }
        model.onCancel = { [weak self] in
            Task { [weak self] in await self?.cancelled() }
        }
        let controller = SelectionOverlayController(model: model)
        selection = controller
        controller.show()
    }

    func captureOptions(snapshot: OCSettingsSnapshot) -> CaptureOptions {
        CaptureOptions(
            cursor: snapshot.includeCursor ? .include : .exclude,
            cursorStamp: snapshot.includeCursor ? coordinator.cursorStamp() : nil,
            retina: snapshot.retinaMode == .native ? .native : .scaled1x,
            color: snapshot.colorPolicy == .preserve ? .preserve : .convertToSRGB)
    }

    func cancelled() async {
        dismissSelection()
        await coordinator.reset()
        resetPendingSessionOverrides()
        phase = .idle
    }

    func abort(with error: OCError) {
        dismissSelection()
        Task {
            await coordinator.reset()
        }
        resetPendingSessionOverrides()
        phase = .idle
        AlertPresenter.show(error)
    }

    private func resetPendingSessionOverrides() {
        // Pending one-shot capture/recording overrides belong to the
        // cancelled/aborted session; later captures must never inherit them.
        pendingRecordingGIF = false
        pendingRecordingArea = nil
        pendingRecordingWindow = nil
        pendingRecordingWindowFrame = nil
        pendingCopyOverride = false
        pendingFormatOverride = nil
        pendingFramingOverride = nil
        aioSession = false
    }

    func dismissSelection() {
        selection?.dismiss()
        selection = nil
    }

    func overlayWindowIDs() -> [UInt32] {
        var ids = selection?.windowNumbers ?? []
        if let qao = qaoController.windowNumber {
            ids.append(qao)
        }
        if let toastWindow = toast.windowNumber {
            ids.append(toastWindow)
        }
        return ids
    }
}

extension SessionController {
    /// Execute-time exclusions: overlay windows plus, for
    /// area/display grabs with desktop exclusion enabled,
    /// best-effort desktop-window filtering. This is the supported
    /// capture-only clutter mechanism: output filtering, never a
    /// desktop mutation (no supported hiding mechanism exists).
    func excludingWindowIDs(for kind: CaptureKind, snapshot: OCSettingsSnapshot) -> [UInt32] {
        var excluding = overlayWindowIDs()
        guard snapshot.excludeDesktopIcons else {
            return excluding
        }
        switch kind {
        case .area, .display:
            excluding += DesktopWindowLocator.locate(
                in: LiveWindowInfoProvider().currentWindows())
        case .window, .scroll, .record:
            break
        }
        return excluding
    }

    /// Freeze-time exclusions: frozen frames double as the capture
    /// source for area/display modes, so desktop exclusion applies
    /// there exactly as at execute time (what is framed is what is
    /// captured). Scroll/text/record modes capture live regions and
    /// never filter, so their backdrops stay unfiltered too.
    func freezeExcludingIDs(snapshot: OCSettingsSnapshot, mode: OverlayMode) -> [UInt32] {
        var excluding = overlayWindowIDs()
        guard snapshot.excludeDesktopIcons else {
            return excluding
        }
        switch mode {
        case .area, .display:
            excluding += DesktopWindowLocator.locate(
                in: LiveWindowInfoProvider().currentWindows())
        case .window, .scroll, .text, .record:
            break
        }
        return excluding
    }
}

import AppKit
import CoreGraphics
import Foundation
import OCCore
import OCDesign
import OCPlatform
import OCSettings
import OCUIOverlay

/// Last All-In-One entry mode, persisted like toolbar chrome (view
/// state, not a documented setting): only the remember toggle is.
enum AIOLastMode {
    private static let key = "OCAIOLastMode"

    static func load() -> AIODefaultMode? {
        guard let raw = UserDefaults.standard.string(forKey: key) else {
            return nil
        }
        return AIODefaultMode(rawValue: raw)
    }

    static func save(_ mode: AIODefaultMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: key)
    }
}

/// Maps capture kinds to overlay modes at the composition root.
extension OverlayMode {
    init(captureKind: CaptureKind) {
        switch captureKind {
        case .area: self = .area
        case .window: self = .window
        case .display: self = .display
        case .scroll: self = .scroll
        case .record: self = .record
        }
    }
}

extension AIODefaultMode {
    init(captureKind: CaptureKind) {
        switch captureKind {
        case .area: self = .area
        case .window: self = .window
        case .display: self = .display
        case .scroll: self = .scroll
        case .record: self = .record
        }
    }
}

/// All-In-One entry, retake, self-timer countdown, environment
/// leases, and active-preset resolution for the live session.
extension SessionController {
    func startAllInOne() async {
        let snapshot = await settings.current()
        let entry: AIODefaultMode
        if snapshot.aioRememberSelection, let saved = AIOLastMode.load() {
            entry = saved
        } else {
            entry = snapshot.aioDefaultMode
        }
        switch entry {
        case .area:
            await startCapture(kind: .area, fromAIO: true)
        case .window:
            await startCapture(kind: .window, fromAIO: true)
        case .display:
            await startCapture(kind: .display, fromAIO: true)
        case .scroll:
            await startCapture(kind: .scroll, fromAIO: true)
        case .text:
            await startTextCapture(fromAIO: true)
        case .record:
            await startRecording(fromAIO: true)
        }
    }

    /// Re-fires the last confirmed region without showing the
    /// overlay. The stored area must still be valid for the current
    /// display set; anything else reports no-stored-area instead of
    /// capturing the wrong screen.
    func retakeLastArea() async {
        guard !isBusy else {
            noteBusy()
            return
        }
        aioSession = false
        phase = .capturing
        guard let (area, snapshot) = await resolveRetakeArea() else {
            return
        }
        // The retake fires instantly: Shift is sampled at command
        // time instead of at a confirm that never appears.
        resolvePreset(snapshot, skipping: NSEvent.modifierFlags.contains(.shift))
        defer {
            pendingFormatOverride = nil
            pendingFramingOverride = nil
        }
        do {
            guard await runCountdownIfNeeded(snapshot: snapshot) else {
                await coordinator.reset()
                phase = .idle
                return
            }
            let output = try await withEnvironment(snapshot: snapshot) {
                try await coordinator.execute(
                    result: .area(rectAppKit: area.rectAppKit),
                    inputs: CaptureCoordinator.Inputs(
                        options: captureOptions(snapshot: snapshot),
                        framing: pendingFramingOverride ?? snapshot.windowFraming,
                        cropNotch: snapshot.cropNotchOnFullscreen,
                        freezeEnabled: false,
                        excludingWindowIDs: excludingWindowIDs(for: .area, snapshot: snapshot)))
            }
            try await nameAndDeliver(
                output: output, copyRequested: false,
                formatOverride: pendingFormatOverride)
            pendingFormatOverride = nil
            pendingFramingOverride = nil
        } catch let ocError as OCError {
            abort(with: ocError)
            return
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
            return
        } catch {
            abort(with: OCError(code: .captureFailed, recovery: .retry))
            return
        }
        phase = .idle
    }

    /// Validates the stored area against the live display set and
    /// begins the coordinator. Alerts and idles on any failure.
    private func resolveRetakeArea() async -> (StoredArea, OCSettingsSnapshot)? {
        let snapshot = await settings.current()
        let live = displays.currentSnapshots()
        guard let area = snapshot.lastCaptureArea,
            area.isValid(now: live.map { (id: $0.displayID, frame: $0.frame) })
        else {
            phase = .idle
            AlertPresenter.show(OCError(code: .noStoredArea))
            return nil
        }
        guard await permissions.verifyCaptureAccess() else {
            phase = .idle
            AlertPresenter.show(OCError(code: .capturePermissionDenied, recovery: .openSettings))
            return nil
        }
        snapshots = live
        guard let main = snapshots.first(where: { $0.isMain }) ?? snapshots.first else {
            phase = .idle
            AlertPresenter.show(OCError(code: .displayUnavailable))
            return nil
        }
        coordinator.begin(snapshots: snapshots, mainHeight: main.frame.height)
        frontAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        return (area, snapshot)
    }

    func startTextCapture(fromAIO: Bool = false) async {
        guard !isBusy else {
            toastNearQAO(ErrorPresentation.present(OCError(code: .sessionBusy)).title, style: .warning)
            return
        }
        aioSession = fromAIO
        phase = .selectingText
        await runSelection(mode: .text)
    }

    /// Shared selection path: permission, snapshots, freeze, overlay.
    /// The caller sets `phase` first so confirms route correctly.
    func runSelection(mode: OverlayMode) async {
        guard await permissions.verifyCaptureAccess() else {
            phase = .idle
            AlertPresenter.show(OCError(code: .capturePermissionDenied, recovery: .openSettings))
            return
        }
        snapshots = displays.currentSnapshots()
        guard let main = snapshots.first(where: { $0.isMain }) ?? snapshots.first else {
            phase = .idle
            AlertPresenter.show(OCError(code: .displayUnavailable))
            return
        }
        coordinator.begin(snapshots: snapshots, mainHeight: main.frame.height)
        frontAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        let snapshot = await settings.current()
        // Store display frames even for a window entry: switching to an
        // area/display chip must have the same frozen source available.
        // Window output itself remains live and never shows a frozen badge.
        let freeze = snapshot.freezeScreen
        do {
            if freeze {
                try await coordinator.freeze(
                    excluding: freezeExcludingIDs(snapshot: snapshot, mode: mode))
            }
            let windows = try await fetchWindows(required: mode == .window)
            await presentOverlay(
                mode: mode, windows: windows, frozenBadge: freeze,
                dimOpacity: snapshot.overlayDimOpacity, recordingPrefs: snapshot.recording)
        } catch let ocError as OCError {
            abort(with: ocError)
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
        } catch {
            abort(with: OCError(code: .captureFailed, recovery: .retry))
        }
    }

    /// Resolves the active capture preset, if any, into delivery
    /// overrides consumed later in the flow. A held Shift skips the
    /// preset for one shot (sampled at confirm for selections, at
    /// command time for the instant retake).
    func resolvePreset(_ snapshot: OCSettingsSnapshot, skipping: Bool) {
        pendingFormatOverride = nil
        pendingFramingOverride = nil
        guard !skipping,
            let name = snapshot.activeCapturePresetName,
            let envelope = snapshot.capturePresets.first(where: { $0.name == name }),
            let payload = CapturePresetPayload.decode(envelope)
        else {
            return
        }
        pendingFormatOverride = ExportImageFormat(capturePresetFormat: payload.format)
        pendingFramingOverride = payload.framing
    }

    /// Runs the shutter countdown when a delay is in force. Returns
    /// false when the user cancelled (the caller resets and idles).
    /// Each displayed second ticks audibly when sounds are enabled,
    /// matching the capture sound's preference.
    func runCountdownIfNeeded(snapshot: OCSettingsSnapshot) async -> Bool {
        let delay = snapshot.selfTimerSeconds
        guard delay > 0 else {
            return true
        }
        let model = CountdownModel()
        model.start(seconds: delay)
        let panel = FloatingPanelController<CountdownView>()
        countdownPanel = panel
        panel.onClose = {
            Task { @MainActor [weak model] in model?.cancel() }
        }
        panel.show(
            content: CountdownView(model: model),
            size: NSSize(width: 260, height: 250),
            title: OCAppStrings.countdownTitle)
        if snapshot.soundsEnabled {
            sound.playTickSound()
        }
        while !model.isFinished && !model.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            model.tick()
            if snapshot.soundsEnabled, model.isRunning {
                sound.playTickSound()
            }
        }
        panel.dismiss()
        countdownPanel = nil
        return model.isFinished
    }

    /// Runs capture work under the requested environment clauses.
    /// No mutation clause is acquired: desktop-wide hiding has no
    /// supported mechanism (D-06), so clutter control is capture-only
    /// window exclusion applied through the execute exclusion list.
    /// The lease seam stays for future approved clauses.
    func withEnvironment<T>(
        snapshot: OCSettingsSnapshot, run: () async throws -> T
    ) async throws -> T {
        _ = snapshot
        return try await run()
    }

    func noteDegradedClauses(_ lease: EnvironmentLease) {
        for (_, status) in lease.degradedClauses {
            switch status {
            case .applied:
                continue
            case .degraded(let reason), .unsupported(let reason):
                OCLog.capture.error(
                    "environment clause degraded: \(reason, privacy: .public)")
                toastNearQAO(OCAppStrings.environmentDegraded, style: .warning)
            }
        }
    }

    func saveAIOModeIfNeeded(_ mode: AIODefaultMode) {
        guard aioSession else {
            return
        }
        aioSession = false
        AIOLastMode.save(mode)
    }

    /// Remembers a confirmed region for retake, bound to the display
    /// under its center. Regions centered on no known display are not
    /// stored: a retake must never fire at a stale location.
    func storeArea(_ rect: CGRect) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard let display = snapshots.first(where: { $0.frame.contains(center) }) else {
            return
        }
        let area = StoredArea(
            rectAppKit: rect, displayID: display.displayID, displayFrame: display.frame)
        Task {
            try? await settings.update { $0.lastCaptureArea = area }
        }
    }
}

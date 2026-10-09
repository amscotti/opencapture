import Foundation
import OCCore
import OCSettings
import OCUIOverlay

/// Confirm-time routing and still-image execution for the live session.
extension SessionController {
    func confirmed(result: SelectionResult, controlHeld: Bool, shiftHeld: Bool, mode: OverlayMode) async {
        let recordingEntry = phase == .selecting(kind: .record) && !aioSession
        switch phase {
        case .selecting, .selectingText:
            break
        default:
            // A queued duplicate confirm belongs to an already resolved
            // overlay and must not reset the next live operation.
            return
        }
        phase = .capturing
        dismissSelection()
        // Dispatch the confirm-time chip, not the original entry command.
        if mode == .text {
            guard case .area(let rect) = result else {
                await cancelled()
                return
            }
            saveAIOModeIfNeeded(.text)
            await runTextCapture(region: rect, snapshot: await settings.current())
            return
        }
        if mode == .record || (recordingEntry && mode != .scroll) {
            saveAIOModeIfNeeded(.record)
            await openRecordingSetup(result: result)
            return
        }
        guard let kind = mode.screenshotKind else {
            return
        }
        saveAIOModeIfNeeded(AIODefaultMode(captureKind: kind))
        let snapshot = await settings.current()
        resolvePreset(snapshot, skipping: shiftHeld)
        if kind == .scroll, case .area(let rect) = result {
            runScrollCapture(region: rect, snapshot: snapshot)
            return
        }
        if kind == .area, case .area(let rect) = result { storeArea(rect) }
        await captureConfirmed(kind: kind, result: result, controlHeld: controlHeld)
    }

    /// Countdown, desktop exclusion, environment lease, execute, deliver.
    private func captureConfirmed(kind: CaptureKind, result: SelectionResult, controlHeld: Bool) async {
        phase = .capturing
        do {
            let snapshot = await settings.current()
            let timerElapsed = snapshot.selfTimerSeconds > 0
            guard await runCountdownIfNeeded(snapshot: snapshot) else {
                await coordinator.reset()
                phase = .idle
                pendingCopyOverride = false
                pendingFormatOverride = nil
                pendingFramingOverride = nil
                return
            }
            let excluding = excludingWindowIDs(for: kind, snapshot: snapshot)
            // Timed captures use the expired timer's screen, not the
            // selection-time frame. Window output is always live.
            if timerElapsed, snapshot.freezeScreen, kind != .window {
                try await coordinator.freeze(excluding: excluding)
            }
            let output = try await withEnvironment(snapshot: snapshot) {
                try await coordinator.execute(
                    result: result,
                    inputs: CaptureCoordinator.Inputs(
                        options: captureOptions(snapshot: snapshot),
                        framing: pendingFramingOverride ?? snapshot.windowFraming,
                        cropNotch: snapshot.cropNotchOnFullscreen,
                        freezeEnabled: snapshot.freezeScreen,
                        excludingWindowIDs: excluding))
            }
            try await nameAndDeliver(
                output: output,
                copyRequested: controlHeld || pendingCopyOverride,
                formatOverride: pendingFormatOverride)
            pendingCopyOverride = false
            pendingFormatOverride = nil
            pendingFramingOverride = nil
        } catch let error as OCError {
            abort(with: error)
            pendingCopyOverride = false
        } catch is CancellationError {
            abort(with: OCError(code: .captureCancelled))
            pendingCopyOverride = false
        } catch {
            abort(with: OCError(code: .captureFailed, recovery: .retry))
            pendingCopyOverride = false
        }
        phase = .idle
    }
}

extension OverlayMode {
    fileprivate var screenshotKind: CaptureKind? {
        switch self {
        case .area: .area
        case .window: .window
        case .display: .display
        case .scroll: .scroll
        case .text, .record: nil
        }
    }
}

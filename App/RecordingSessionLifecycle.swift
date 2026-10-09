import Foundation
import OCCore
import OCPlatform

extension SessionController {
    /// Acquiring environment state can suspend. A stopped or superseded
    /// run must release that lease without ever starting sources (REC-10).
    func startRecordingService(
        run: RecordingRun, acquiring acquireLease: @MainActor () async -> EnvironmentLease?
    ) async {
        guard recordingRun === run else { return }
        let lease = await acquireLease()
        guard recordingRun === run, !run.isFinalizing else {
            if let lease { await releaseRecordingLease(lease, for: run) }
            await run.service.discard()
            return
        }
        run.lease = lease
        if let lease { noteDegradedClauses(lease) }
        showRecordingCountdown(seconds: run.selection.clampedCountdown)
        do {
            try await run.service.start()
            if recordingRun !== run { await run.service.discard() }
        } catch {
            handleRecordingStartFailure(run: run, error: error)
        }
    }

    func abortRecording(
        with error: OCError, expected run: RecordingRun? = nil, finalizationEnded: Bool = false
    ) {
        let target = run ?? recordingRun
        guard recordingRun === target, !(target?.isFinalizing ?? false) || finalizationEnded else { return }
        Task {
            guard recordingRun === target else { return }
            if let target, !target.isFinalizing { await target.service.discard() }
            guard recordingRun === target else { return }
            await teardownRecording(expected: target)
            if error.code != .recordingCancelled { AlertPresenter.show(error) }
        }
    }

    func teardownRecording(expected target: RecordingRun? = nil) async {
        if let target, recordingRun !== target { return }
        let run = recordingRun
        recordingRun = nil
        run?.timer?.invalidate()
        run?.timer = nil
        run?.hud.hide()
        run?.bubble?.hide()
        dismissRecordingCountdown()
        onRecordingElapsed?(nil)
        if let run, let lease = run.lease { await releaseRecordingLease(lease, for: run) }
        guard recordingRun == nil else { return }
        await coordinator.reset()
        if recordingRun == nil { phase = .idle }
    }

    private func releaseRecordingLease(_ lease: EnvironmentLease, for run: RecordingRun) async {
        do {
            try await lease.release(using: run.applier)
        } catch {
            OCLog.capture.error("environment release failed: \(String(describing: error), privacy: .public)")
        }
    }
}

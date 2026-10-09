import Foundation
import OCCore

extension RecordingService {
    /// Sources are one-shot and pumps attach before a platform startup can
    /// emit media. Re-check ownership after each suspension (REC-01/10).
    func startSources() async throws {
        guard !sourcesConsumed else {
            throw OCError(code: .recordingFailed, details: ["stage": "sources-one-shot"])
        }
        sourcesConsumed = true
        if let live = screen as? LiveScreenRecorder {
            live.onUnexpectedStop = { [weak self] reason in
                guard let self else { return }
                Task { await self.noteUnexpectedStop(reason: reason) }
            }
        }
        spawnPumps()
        try await screen.start()
        try checkStartingRun()
        try await mic?.start()
        try checkStartingRun()
        try await camera?.start()
        try checkStartingRun()
        try await events?.start()
        try checkStartingRun()
    }

    private func checkStartingRun() throws {
        guard !Task.isCancelled, machine.phase == .recording || machine.phase == .paused else {
            throw OCError(code: .recordingCancelled, details: ["stage": "superseded-start"])
        }
    }
}

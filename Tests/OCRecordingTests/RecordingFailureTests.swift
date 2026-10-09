import AVFoundation
import Foundation
import TestSupport
import Testing

@testable import OCCore
@testable import OCExport
@testable import OCRecording

/// Failure-path regressions: mid-run failures must preserve staged
/// bytes, finalization must never wedge, and one-shot sources must
/// fail loudly instead of silently recording nothing.
extension RecordingServiceTests {
    private func waitForIdle(_ service: RecordingService) async {
        for _ in 0..<250 {
            if await service.phase == .idle {
                return
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
    }

    @Test func midRunFailureQuarantinesInsteadOfDeleting() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            harness.screen.emit(count: 15, firstHost: now, step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(400))
            await harness.service.fail(OCError(code: .recordingFailed, details: ["stage": "test"]))
            await waitForIdle(harness.service)
            #expect(await harness.service.phase == .idle)
            #expect(await harness.service.fatalError != nil)
            #expect(harness.screen.stopCount > 0, "REC-01: a failed run must release the live source")
            #expect(await harness.service.tasks.isEmpty)
            // The staged bytes survive on disk for manual recovery.
            let quarantine = harness.stagingRoot.appendingPathComponent("quarantine", isDirectory: true)
            let rescued =
                (try? FileManager.default.contentsOfDirectory(
                    at: quarantine, includingPropertiesForKeys: nil)) ?? []
            #expect(!rescued.isEmpty)
        }
    }

    @Test func failureDuringFinalizationNeverDestroysTheTake() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            harness.screen.emit(count: 30, firstHost: now, step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(400))
            let stopTask = Task { try await harness.service.stop() }
            // Land a failure while the stop is in flight: it must not
            // quarantine or reset under the running finalization.
            for _ in 0..<250 {
                if case .finalizing = await harness.service.phase {
                    break
                }
                try? await Task.sleep(for: .milliseconds(4))
            }
            await harness.service.fail(OCError(code: .recordingFailed, details: ["stage": "test"]))
            let finished = try await stopTask.value
            #expect(finished.info.durationSeconds > 0)
            #expect(await harness.service.phase == .idle)
        }
    }

    @Test func restartAfterASpentRunThrowsInsteadOfRecordingNothing() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            harness.screen.emit(count: 5, firstHost: now, step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(300))
            do {
                try await harness.service.restart()
                Issue.record("restart on one-shot sources must throw")
            } catch let error as OCError {
                #expect(error.details["stage"] == "sources-one-shot")
            }
            #expect(
                await harness.service.phase == .recording,
                "An unsupported engine restart must not discard the current take")
            await harness.service.discard()
        }
    }

    @Test func failedQuarantineMovePreservesTheOriginalStagingForReconciliation() async throws {
        try await EncoderGate.run {
            let harness = makeHarness(config: RecordingConfig(target: .display(displayID: 1)))
            defer { cleanup(harness) }
            try await harness.service.start()
            harness.screen.emit(count: 10, firstHost: RecordingClock.now(), step: 1 / 30)
            try await Task.sleep(for: .milliseconds(400))
            let staged = try #require(await harness.service.stagingDir)
            // A file where quarantine's directory belongs forces a real
            // filesystem failure without permissions or a special volume.
            try Data("blocked".utf8).write(to: harness.stagingRoot.appendingPathComponent("quarantine"))
            await harness.service.fail(OCError(code: .recordingFailed))
            await waitForIdle(harness.service)
            #expect(FileManager.default.fileExists(atPath: staged.path))
            #expect(
                FileManager.default.fileExists(
                    atPath: staged.appendingPathComponent(SourceBundleLayout.screenTrack).path))
            await harness.service.discard()
            #expect(FileManager.default.fileExists(atPath: staged.path), "Cleanup must not delete deferred recovery")
        }
    }

    @Test func discardCannotRaceAnInFlightStop() async throws {
        try await EncoderGate.run {
            let harness = makeHarness(config: RecordingConfig(target: .display(displayID: 1)))
            defer { cleanup(harness) }
            try await harness.service.start()
            harness.screen.emit(count: 30, firstHost: RecordingClock.now(), step: 1 / 30)
            try await Task.sleep(for: .milliseconds(400))
            let stop = Task { try await harness.service.stop() }
            for _ in 0..<250 {
                if await harness.service.phase == .finalizing { break }
                try await Task.sleep(for: .milliseconds(4))
            }
            #expect(await harness.service.phase == .finalizing)
            await harness.service.discard()
            let finished = try await stop.value
            #expect(finished.info.durationSeconds > 0)
            #expect(FileManager.default.fileExists(atPath: finished.flattenedStagedURL.path))
        }
    }
}

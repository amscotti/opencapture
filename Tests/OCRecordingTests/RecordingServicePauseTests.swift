import Foundation
import TestSupport
import Testing

@testable import OCCore
@testable import OCRecording

extension RecordingServiceTests {
    @Test func pauseRemovesThePausedVideoBatchAndPreservesActiveTime() async throws {
        try await EncoderGate.run {
            let harness = makeHarness(config: RecordingConfig(target: .display(displayID: 1)), withEvents: true)
            defer { cleanup(harness) }
            try await harness.service.start()
            let firstBatchHost = RecordingClock.now()
            harness.screen.emit(count: 10, firstHost: firstBatchHost, step: 1 / 30)
            try await Task.sleep(for: .milliseconds(600))
            await harness.service.pause()
            #expect(await harness.service.phase == .paused)
            let pausedHost = RecordingClock.now()
            harness.screen.emit(count: 10, firstHost: pausedHost + 0.05, step: 1 / 30)
            harness.events?.emit(
                ObservedInputEvent(hostTime: pausedHost + 0.1, kind: .click(button: 1, clickCount: 1), x: 10, y: 10))
            try await Task.sleep(for: .milliseconds(500))
            await harness.service.resume()
            let resumedHost = RecordingClock.now()
            harness.screen.emit(count: 10, firstHost: resumedHost, step: 1 / 30)
            try await Task.sleep(for: .milliseconds(300))
            let finalSampleHost = resumedHost + 9.0 / 30.0
            let timebase = await harness.service.timebase
            let expectedOutput = timebase.outputTime(for: finalSampleHost)
            let finished = try await harness.service.stop()
            // Observe the real interval: active wait jitter under parallel
            // load is not evidence of a pause-retiming failure (REC-10).
            #expect(timebase.pauses.count == 1)
            #expect(timebase.pausedDuration(before: finalSampleHost) >= 0.45)
            #expect(abs(finished.duration - expectedOutput) < 1.0 / 30.0)
            let expectedMedia = expectedOutput - timebase.outputTime(for: firstBatchHost) + 1.0 / 30.0
            #expect(abs(finished.info.durationSeconds - expectedMedia) < 0.1)
            #expect(finished.pauseCount == 1)
            let bundle = try #require(finished.bundleURL)
            let journal = try SourceBundleReader.loadJournal(bundleURL: bundle)
            #expect(!journal.events.contains { $0.kind == .click })
        }
    }
}

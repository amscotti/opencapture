import CoreGraphics
import CoreMedia
import Foundation
import TestSupport
import Testing

@testable import OCCore
@testable import OCExport
@testable import OCRecording

/// End-to-end service tests over scripted fakes: real writers,
/// real containers, real export. Wall-clock waits are bounded and
/// assertions use margins, so loaded CI machines stay green.
/// Serialized: concurrent hardware-encoder sessions starve each
/// other (VT resource errors, pump overruns, timing drift).
@Suite(.serialized) struct RecordingServiceTests {
    struct Harness {
        let service: RecordingService
        let screen: RecordingFakes.Screen
        let mic: RecordingFakes.Audio?
        let camera: RecordingFakes.Camera?
        let events: RecordingFakes.Events?
        var systemContinuation: AsyncStream<AudioFrame>.Continuation?
        let stagingRoot: URL
        let retainedRoot: URL
        let tempRoot: URL
    }

    func makeHarness(
        config: RecordingConfig,
        geometry: OutputGeometry = OutputGeometry(
            sourceWidth: 320, sourceHeight: 240,
            desktopOriginX: 0, desktopOriginY: 0, pixelsPerPoint: 1),
        withMic: Bool = false,
        withSystem: Bool = false,
        withCamera: Bool = false,
        withEvents: Bool = false,
        callbacks: RecordingCallbacks = RecordingCallbacks()
    ) -> Harness {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-service-\(UUID().uuidString)", isDirectory: true)
        let stagingRoot = tempRoot.appendingPathComponent("staging", isDirectory: true)
        let retainedRoot = tempRoot.appendingPathComponent("retained", isDirectory: true)
        let screen = RecordingFakes.Screen()
        let mic = withMic ? RecordingFakes.Audio() : nil
        let camera = withCamera ? RecordingFakes.Camera() : nil
        let events = withEvents ? RecordingFakes.Events() : nil
        var systemContinuation: AsyncStream<AudioFrame>.Continuation?
        let systemStream: AsyncStream<AudioFrame>? =
            withSystem
            ? AsyncStream { systemContinuation = $0 } : nil
        let service = RecordingService(
            config: config, geometry: geometry, countdownSeconds: 0,
            screen: screen, systemAudio: systemStream, mic: mic,
            camera: camera, events: events,
            stagingRoot: stagingRoot, retainedRoot: retainedRoot,
            callbacks: callbacks)
        return Harness(
            service: service, screen: screen, mic: mic, camera: camera,
            events: events, systemContinuation: systemContinuation,
            stagingRoot: stagingRoot, retainedRoot: retainedRoot, tempRoot: tempRoot)
    }

    func cleanup(_ harness: Harness) {
        try? FileManager.default.removeItem(at: harness.tempRoot)
    }

    @Test func fullSessionProducesBundleAndFlattenedMP4() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(
                target: .display(displayID: 1), mic: MicSourceConfig(),
                systemAudio: true, camera: CameraSourceConfig(),
                keys: KeyCaptureConfig(mode: .modifiersOnly))
            let harness = makeHarness(
                config: config, withMic: true, withSystem: true, withCamera: true, withEvents: true)
            defer { cleanup(harness) }
            try await harness.service.start()
            #expect(await harness.service.phase == .recording)
            let now = RecordingClock.now()
            harness.screen.emit(count: 30, firstHost: now, step: 1 / 30)
            harness.mic?.emit(count: 30, firstHost: now)
            emitSystem(harness, count: 30, firstHost: now)
            harness.camera?.emit(count: 15, firstHost: now, step: 1 / 15)
            harness.events?.emit(
                ObservedInputEvent(hostTime: now + 0.1, kind: .cursorMove, x: 40, y: 50))
            harness.events?.emit(
                ObservedInputEvent(hostTime: now + 0.2, kind: .click(button: 1, clickCount: 1), x: 60, y: 70))
            harness.events?.emit(
                ObservedInputEvent(hostTime: now + 0.3, kind: .key(label: "⌘", isShortcut: true)))
            try? await Task.sleep(for: .milliseconds(600))
            harness.systemContinuation?.finish()
            let finished = try await harness.service.stop()
            #expect(await harness.service.phase == .idle)

            // Flattened output plays with measured facts.
            #expect(FileManager.default.fileExists(atPath: finished.flattenedStagedURL.path))
            #expect(finished.info.pixelWidth == 320)
            #expect(finished.info.pixelHeight == 240)
            #expect(finished.info.durationSeconds > 0.3)
            #expect(finished.info.hasMicAudio)
            #expect(finished.info.hasSystemAudio)
            #expect(finished.info.hasCameraTrack)
            // At most one backpressure drop: a >100ms machine hiccup
            // anywhere in 30 frames legitimately costs one frame (the
            // engine drops rather than lagging unboundedly).
            // Sustained inability to keep up still fails loudly.
            #expect(finished.droppedVideo <= 1)

            // Retained bundle: separate clean tracks plus the journal.
            guard let bundle = finished.bundleURL else {
                Issue.record("expected a retained bundle")
                return
            }
            try verifyRetainedBundle(bundle)
            await verifyCursorFreeScreen(bundle: bundle)
        }
    }

    /// Verifies the retained bundle claims every recorded track and
    /// journals cursor, click, and key events.
    private func verifyRetainedBundle(_ bundle: URL) throws {
        let manifest = try SourceBundleReader.loadManifest(bundleURL: bundle)
        #expect(manifest.hasMicTrack)
        #expect(manifest.hasSystemTrack)
        #expect(manifest.hasCameraTrack)
        let journal = try SourceBundleReader.loadJournal(bundleURL: bundle)
        #expect(journal.events.contains { $0.kind == .cursor })
        #expect(journal.events.contains { $0.kind == .click })
        #expect(journal.events.contains { $0.kind == .key })
    }

    /// Verifies the retained screen track has no baked cursor: decode
    /// a frame where the journal places the cursor and confirm the
    /// tip pixel is still background (lossy tolerance).
    private func verifyCursorFreeScreen(bundle: URL) async {
        let screenURL = bundle.appendingPathComponent(SourceBundleLayout.screenTrack)
        guard let frame = await MovieProbe.thumbnail(url: screenURL, at: 0.15) else {
            Issue.record("expected a decodable screen frame")
            return
        }
        let tip = PixelSampler.sample(frame, x: 40, y: 50)
        #expect(tip != nil)
        // Background is a red ramp (index*40 % 256, 120, 200):
        // never near-white. A baked cursor would read ~white.
        #expect((tip?.brightness ?? 1) < 0.92)
    }

    @Test func micMuteOmitsRetainedSamplesAndRecordsSpan() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(
                target: .display(displayID: 1), mic: MicSourceConfig(), systemAudio: false)
            let harness = makeHarness(config: config, withMic: true)
            defer { cleanup(harness) }
            try await harness.service.start()
            var now = RecordingClock.now()
            harness.mic?.emit(count: 20, firstHost: now)
            harness.screen.emit(count: 15, firstHost: now, step: 1 / 30)
            // Sleeps clear the ~0.47s batches (see
            // the video pause regression): the second batch
            // must start after the first ends in output time, and the
            // mute span must cover the whole second batch.
            try? await Task.sleep(for: .milliseconds(800))
            await harness.service.setMicMuted(true)
            #expect(await harness.service.isMicMuted)
            now = RecordingClock.now()
            // Muted buffers are dropped from the retained track.
            harness.mic?.emit(count: 20, firstHost: now, value: 0.9)
            harness.screen.emit(count: 15, firstHost: now, step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(800))
            await harness.service.setMicMuted(false)
            let finished = try await harness.service.stop()
            guard let bundle = finished.bundleURL else {
                Issue.record("expected a retained bundle")
                return
            }
            let journal = try SourceBundleReader.loadJournal(bundleURL: bundle)
            let spans = journal.events.filter { $0.kind == .micMute }
            #expect(spans.count == 1)
            #expect((spans.first?.muteEnd ?? 0) > (spans.first?.outputTime ?? 1))
            // The retained mic track is shorter than the output: muted
            // time left no samples to amplify later.
            let micURL = bundle.appendingPathComponent(SourceBundleLayout.micTrack(segment: 0))
            let micDuration = try await MovieProbe.probeAudio(url: micURL)
            #expect(micDuration < finished.duration)
            #expect(finished.info.hasMicAudio)
        }
    }

    @Test func eventsOutsideRecordingNeverReachTheJournal() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(
                target: .display(displayID: 1), keys: KeyCaptureConfig(mode: .allKeys))
            let harness = makeHarness(config: config, withEvents: true)
            defer { cleanup(harness) }
            // Countdown emits nothing (sources start after it); pause
            // drops everything. Emit during a pause here: the clock
            // reads after the pause lands so every stamped sample is
            // inside it (a pre-pause stamp could precede the pause and
            // race the post-resume batch in output time).
            try await harness.service.start()
            await harness.service.pause()
            let now = RecordingClock.now()
            harness.screen.emit(count: 5, firstHost: now, step: 1 / 30)
            harness.events?.emit(
                ObservedInputEvent(hostTime: now + 0.05, kind: .key(label: "A", isShortcut: false)))
            try? await Task.sleep(for: .milliseconds(200))
            await harness.service.resume()
            let later = RecordingClock.now()
            harness.screen.emit(count: 5, firstHost: later, step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(200))
            let finished = try await harness.service.stop()
            guard let bundle = finished.bundleURL else {
                Issue.record("expected a retained bundle")
                return
            }
            let journal = try SourceBundleReader.loadJournal(bundleURL: bundle)
            #expect(!journal.events.contains { $0.kind == .key })
        }
    }

    @Test func discardLeavesNoOutputBehind() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            harness.screen.emit(count: 10, firstHost: RecordingClock.now(), step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(300))
            await harness.service.discard()
            #expect(await harness.service.phase == .idle)
            let staging = (try? FileManager.default.contentsOfDirectory(atPath: harness.stagingRoot.path)) ?? []
            #expect(staging.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: harness.retainedRoot.path))
        }
    }

    @Test func emptyRecordingCancelsCleanly() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            do {
                _ = try await harness.service.stop()
                Issue.record("expected recordingCancelled for an empty recording")
            } catch let error as OCError {
                #expect(error.code == .recordingCancelled)
            }
            let staging = (try? FileManager.default.contentsOfDirectory(atPath: harness.stagingRoot.path)) ?? []
            #expect(staging.isEmpty)
        }
    }

    // MARK: - Helpers

    func emitSystem(_ harness: Harness, count: Int, firstHost: Double) {
        for index in 0..<count {
            let pts = CMTime(
                seconds: firstHost + Double(index) * 1024 / 48_000, preferredTimescale: 48_000)
            guard
                let buffer = TestAudioBuffers.pcm(
                    frames: 1024, rate: 48_000, channels: 2, pts: pts, value: 0.3)
            else {
                continue
            }
            harness.systemContinuation?.yield(
                AudioFrame(
                    sampleBuffer: buffer,
                    hostTime: firstHost + Double(index) * 1024 / 48_000,
                    sampleRate: 48_000, channels: 2))
        }
    }
}

import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import TestSupport
import Testing

@testable import OCCore
@testable import OCExport
@testable import OCRecording

/// Export-path service tests (same serialized suite): GIF flavor,
/// decision recomposition, stop-cancel, camera decisions, and the
/// system-audio meter.
extension RecordingServiceTests {
    @Test func delayedFirstVideoFrameKeepsClickEffectsAlignedWithThePicture() async throws {
        try await EncoderGate.run {
            let clicks = ClickVisualizationStyle(red: 1, green: 1, blue: 1, diameter: 40, filled: true, animate: false)
            let harness = makeHarness(
                config: RecordingConfig(target: .display(displayID: 1), clicks: clicks), withEvents: true)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            harness.screen.emit(count: 30, firstHost: now + 0.5, step: 1 / 30)
            harness.events?.emit(
                ObservedInputEvent(
                    hostTime: now + 0.7, kind: .click(button: 1, clickCount: 1), x: 50, y: 50))
            try await Task.sleep(for: .milliseconds(600))
            let finished = try await harness.service.stop()
            let bundle = try #require(finished.bundleURL)
            let withEffects = harness.tempRoot.appendingPathComponent("aligned-effects.mp4")
            let clean = harness.tempRoot.appendingPathComponent("clean-effects.mp4")
            try await FlattenedExporter.export(
                bundleURL: bundle, decisions: FlattenedDecisions(cursor: .hide, clicks: clicks), outputURL: withEffects)
            try await FlattenedExporter.export(
                bundleURL: bundle, decisions: FlattenedDecisions(cursor: .hide, clicks: nil), outputURL: clean)
            let first = try #require(await MovieProbe.thumbnail(url: withEffects, at: 0.3, maxEdge: 320))
            let second = try #require(await MovieProbe.thumbnail(url: clean, at: 0.3, maxEdge: 320))
            #expect(
                PixelSampler.differingPixelCount(first, second) > 100,
                "REC-07: a click 0.2s after the first screen frame must not appear at the session's later absolute time"
            )
        }
    }

    @Test func gifFlavorProducesTimedAnimation() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(
                target: .display(displayID: 1), flavor: .gif, gifSlider: 1,
                retainSources: false)
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            harness.screen.emit(count: 30, firstHost: RecordingClock.now(), step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(600))
            let finished = try await harness.service.stop()
            #expect(finished.bundleURL == nil)
            let decoded = try GIFDecoder.decode(url: finished.flattenedStagedURL)
            #expect(decoded.frames.count >= 20)
            #expect(decoded.duration > 0.3)
            #expect(decoded.width == 320)
        }
    }

    @Test func gifFlavorBakesJournalOverlays() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(
                target: .display(displayID: 1), cursor: .show,
                flavor: .gif, gifSlider: 1, retainSources: false)
            let harness = makeHarness(config: config, withEvents: true)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            harness.screen.emit(count: 30, firstHost: now, step: 1 / 30)
            harness.events?.emit(
                ObservedInputEvent(hostTime: now + 0.1, kind: .cursorMove, x: 60, y: 70))
            try? await Task.sleep(for: .milliseconds(600))
            let finished = try await harness.service.stop()
            let decoded = try GIFDecoder.decode(url: finished.flattenedStagedURL)
            guard decoded.frames.count > 6 else {
                Issue.record("expected GIF frames")
                return
            }
            // A frame after the cursor sample: inside the arrow blade
            // reads near-white (the source ramp is dark red); without
            // overlays it would not.
            let frame = decoded.frames[5].image
            let tip = PixelSampler.sample(frame, x: 61, y: 75)
            #expect((tip?.brightness ?? 0) > 0.7)
        }
    }

    @Test func recompositionChangesOutputWithoutNewRecording() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(
                target: .display(displayID: 1), camera: CameraSourceConfig(),
                keys: KeyCaptureConfig(mode: .modifiersOnly))
            let harness = makeHarness(config: config, withCamera: true, withEvents: true)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            harness.screen.emit(count: 30, firstHost: now, step: 1 / 30)
            harness.camera?.emit(count: 15, firstHost: now, step: 1 / 15)
            harness.events?.emit(
                ObservedInputEvent(hostTime: now + 0.1, kind: .cursorMove, x: 100, y: 100))
            harness.events?.emit(
                ObservedInputEvent(hostTime: now + 0.2, kind: .click(button: 1, clickCount: 1), x: 150, y: 120))
            try? await Task.sleep(for: .milliseconds(600))
            let finished = try await harness.service.stop()
            guard let bundle = finished.bundleURL else {
                Issue.record("expected a retained bundle")
                return
            }
            // Same bundle, three decision sets: cursor placement, camera
            // geometry, and gains all change without recapturing.
            let base = FlattenedDecisions(camera: CameraEditDecision())
            let noCursor = FlattenedDecisions(cursor: .hide, camera: CameraEditDecision())
            let movedCamera = FlattenedDecisions(
                camera: CameraEditDecision(
                    shape: .rectangle,
                    rect: NormalizedRect(x: 0.05, y: 0.05, width: 0.3, height: 0.3),
                    mirrored: false))
            let dir = harness.tempRoot.appendingPathComponent("recomp", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let urlA = dir.appendingPathComponent("a.mp4")
            let urlB = dir.appendingPathComponent("b.mp4")
            let urlC = dir.appendingPathComponent("c.mp4")
            try await FlattenedExporter.export(bundleURL: bundle, decisions: base, outputURL: urlA)
            try await FlattenedExporter.export(bundleURL: bundle, decisions: noCursor, outputURL: urlB)
            try await FlattenedExporter.export(bundleURL: bundle, decisions: movedCamera, outputURL: urlC)
            for url in [urlA, urlB, urlC] {
                let info = try await MovieProbe.probe(url: url)
                #expect(abs(info.durationSeconds - finished.info.durationSeconds) < 0.15)
            }
            // Pixel proof: cursor pixels exist in A but not B; the camera
            // bubble sits in different corners in A and C.
            let time = min(0.25, finished.info.durationSeconds / 2)
            let frameA = await MovieProbe.thumbnail(url: urlA, at: time, maxEdge: 320)
            let frameB = await MovieProbe.thumbnail(url: urlB, at: time, maxEdge: 320)
            let frameC = await MovieProbe.thumbnail(url: urlC, at: time, maxEdge: 320)
            guard let frameA, let frameB, let frameC else {
                Issue.record("recomposition thumbnails failed")
                return
            }
            #expect(PixelSampler.differingPixelCount(frameA, frameB) > 100)
            #expect(PixelSampler.differingPixelCount(frameA, frameC) > 100)
        }
    }

    @Test func stopCancelReleasesStages() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            harness.screen.emit(count: 10, firstHost: RecordingClock.now(), step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(300))
            do {
                _ = try await harness.service.stop(isCancelled: { true })
                Issue.record("expected recordingCancelled")
            } catch let error as OCError {
                #expect(error.code == .recordingCancelled)
            }
        }
    }

    @Test func cameraDecisionLandsInTheJournal() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            let decision = CameraEditDecision(
                shape: .square,
                rect: NormalizedRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3),
                mirrored: false, fullscreen: true)
            await harness.service.recordCameraDecision(decision)
            harness.screen.emit(count: 10, firstHost: RecordingClock.now(), step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(300))
            let finished = try await harness.service.stop()
            guard let bundle = finished.bundleURL else {
                Issue.record("expected a retained bundle")
                return
            }
            let journal = try SourceBundleReader.loadJournal(bundleURL: bundle)
            let cameras = journal.events.filter { $0.kind == .camera }
            #expect(cameras.count == 1)
            #expect(cameras.first?.camera == decision)
        }
    }

    @Test func cameraDecisionNoopsWhenIdle() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            // Never started: the decision vanishes without a journal.
            await harness.service.recordCameraDecision(CameraEditDecision())
            try await harness.service.start()
            harness.screen.emit(count: 10, firstHost: RecordingClock.now(), step: 1 / 30)
            try? await Task.sleep(for: .milliseconds(300))
            let finished = try await harness.service.stop()
            guard let bundle = finished.bundleURL else {
                Issue.record("expected a retained bundle")
                return
            }
            let journal = try SourceBundleReader.loadJournal(bundleURL: bundle)
            #expect(!journal.events.contains { $0.kind == .camera })
        }
    }

    @Test func systemAudioReportsLevels() async throws {
        try await EncoderGate.run {
            let levels = LevelCollector()
            let config = RecordingConfig(target: .display(displayID: 1), systemAudio: true)
            let harness = makeHarness(
                config: config, withSystem: true,
                callbacks: RecordingCallbacks(
                    onSystemLevel: { level in Task { await levels.append(level) } }))
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            harness.screen.emit(count: 10, firstHost: now, step: 1 / 30)
            emitSystem(harness, count: 10, firstHost: now)
            try? await Task.sleep(for: .milliseconds(500))
            harness.systemContinuation?.finish()
            _ = try await harness.service.stop()
            let peaks = await levels.peaks
            #expect(!peaks.isEmpty)
            #expect(peaks.contains { $0 > 0.1 })
        }
    }
}

/// Sendable level collector for callback assertions.
private actor LevelCollector {
    var peaks: [Float] = []

    func append(_ level: Float) {
        peaks.append(level)
    }
}

extension RecordingServiceTests {
    /// Decodes the exported audio track and returns the output time of
    /// the first sample above the silence threshold.
    private func firstAudibleSample(url: URL, scratch: URL) async throws -> Double? {
        let asset = AVURLAsset(url: url)
        guard (try await asset.loadTracks(withMediaType: .audio)).first != nil else {
            return nil
        }
        let session = try #require(
            AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough))
        let extracted = scratch.appendingPathComponent("audio-scan.m4a")
        try? FileManager.default.removeItem(at: extracted)
        session.outputURL = extracted
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else {
            return nil
        }
        let file = try AVAudioFile(forReading: extracted)
        let format = file.processingFormat
        let chunk = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096))
        var framesSeen = 0.0
        while true {
            try file.read(into: chunk)
            let count = Int(chunk.frameLength)
            guard count > 0, let channel = chunk.floatChannelData?[0] else {
                break
            }
            for index in 0..<count where abs(channel[index]) > 0.05 {
                return (framesSeen + Double(index)) / format.sampleRate
            }
            framesSeen += Double(count)
        }
        return nil
    }

    @Test func flattenedExportAlignsAudioWithTheFirstVideoFrame() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(target: .display(displayID: 1))
            let harness = makeHarness(config: config, withMic: true)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            // Screen's first frame lands 0.5s after the epoch (live
            // capture latency); mic begins later at 0.8s.
            harness.screen.emit(count: 30, firstHost: now + 0.5, step: 1 / 30)
            harness.mic?.emit(count: 60, firstHost: now + 0.8)
            try? await Task.sleep(for: .milliseconds(800))
            let finished = try await harness.service.stop()
            guard let bundle = finished.bundleURL else {
                Issue.record("expected a retained bundle")
                return
            }
            let url = harness.tempRoot.appendingPathComponent("sync-check.mp4")
            try await FlattenedExporter.export(
                bundleURL: bundle, decisions: FlattenedDecisions(camera: CameraEditDecision()),
                outputURL: url)
            // The video track starts at zero: the capture-latency prefix
            // before the first frame is not baked in as leading video.
            let asset = AVURLAsset(url: url)
            let videoTrack = try await asset.loadTracks(withMediaType: .video).first
            let videoRange = try await videoTrack?.load(.timeRange)
            #expect((videoRange?.start.seconds ?? -1) < 0.05)
            // Mic content begins at absolute 0.8s and the shared origin is
            // the first video frame at 0.5s, so the first audible sample
            // must sit at ~0.3s — not ~0.8s as with an unsynced mix.
            let audible = try await firstAudibleSample(url: url, scratch: harness.tempRoot)
            let first = try #require(audible, "expected audible audio in the export")
            #expect(abs(first - 0.3) < 0.12)
        }
    }

    @Test func onKeyChordRespectsModeAndPause() async throws {
        let actorChords = ChordCollector()
        let config = RecordingConfig(
            target: .display(displayID: 1),
            keys: KeyCaptureConfig(mode: .modifiersOnly, theme: .light),
            retainSources: false)
        let harness = makeHarness(
            config: config, withEvents: true,
            callbacks: RecordingCallbacks(onKeyChord: { label in
                Task { await actorChords.append(label) }
            }))
        defer { cleanup(harness) }
        try await harness.service.start()
        let startHost = RecordingClock.now()
        harness.events?.emit(ObservedInputEvent(hostTime: startHost + 0.05, kind: .key(label: "a", isShortcut: false)))
        harness.events?.emit(ObservedInputEvent(hostTime: startHost + 0.10, kind: .key(label: "⌘S", isShortcut: true)))
        try? await Task.sleep(for: .milliseconds(100))
        await harness.service.pause()
        harness.events?.emit(
            ObservedInputEvent(hostTime: RecordingClock.now() + 0.02, kind: .key(label: "⌘P", isShortcut: true)))
        try? await Task.sleep(for: .milliseconds(100))
        await harness.service.discard()
        let recorded = await actorChords.labels
        #expect(recorded == ["⌘S"])
    }

    @Test func discardCancelsCountdownQuickly() async throws {
        let harness = makeHarness(config: RecordingConfig(target: .display(displayID: 1), retainSources: false))
        defer { cleanup(harness) }
        let service = RecordingService(
            config: RecordingConfig(target: .display(displayID: 1), retainSources: false),
            geometry: OutputGeometry(
                sourceWidth: 320, sourceHeight: 240, desktopOriginX: 0, desktopOriginY: 0, pixelsPerPoint: 1),
            countdownSeconds: 10,
            screen: harness.screen,
            stagingRoot: harness.stagingRoot,
            retainedRoot: harness.retainedRoot)
        let startTask = Task {
            try await service.start()
        }
        try? await Task.sleep(for: .milliseconds(80))
        let discardBegin = RecordingClock.now()
        await service.discard()
        let elapsed = RecordingClock.now() - discardBegin
        _ = try? await startTask.value
        #expect(elapsed < 1.0)
        #expect(await service.phase == .idle)
    }

    @Test func gifExportIncludesFrameZeroAndTrailingDuration() async throws {
        try await EncoderGate.run {
            let config = RecordingConfig(
                target: .display(displayID: 1), flavor: .gif, gifSlider: 0, retainSources: false)
            let harness = makeHarness(config: config)
            defer { cleanup(harness) }
            try await harness.service.start()
            let now = RecordingClock.now()
            // With gifSlider = 0 (frameInterval = 6), emitting 6 frames (indices 0..5)
            // must still include frame 0 rather than discarding all frames or skipping frame 0.
            harness.screen.emit(count: 6, firstHost: now, step: 0.1)
            try? await Task.sleep(for: .milliseconds(400))
            let finished = try await harness.service.stop()
            let decoded = try GIFDecoder.decode(url: finished.flattenedStagedURL)
            #expect(decoded.frames.count == 1)
            #expect(decoded.duration >= 0.4)
        }
    }
}

private actor ChordCollector {
    var labels: [String] = []

    func append(_ label: String) {
        labels.append(label)
    }
}

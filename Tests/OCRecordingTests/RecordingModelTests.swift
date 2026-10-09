import Foundation
import Testing

@testable import OCCore
@testable import OCRecording

@Suite struct EventJournalTests {
    @Test func appendSpillsOldestHalfPastMemoryLimit() {
        var journal = EventJournal(memoryLimit: 4)
        var spilled: [JournalEvent]?
        for index in 0..<5 {
            spilled = journal.append(JournalEvent(kind: .cursor, outputTime: Double(index)))
        }
        #expect(spilled?.count == 2)
        #expect(journal.spilledCount == 2)
    }

    @Test func queriesSelectByTimeAndKind() {
        var journal = EventJournal()
        _ = journal.append(JournalEvent(kind: .cursor, outputTime: 1, x: 10, y: 20))
        _ = journal.append(JournalEvent(kind: .cursor, outputTime: 3, x: 30, y: 40))
        _ = journal.append(JournalEvent(kind: .click, outputTime: 2.9, x: 5, y: 5))
        _ = journal.append(JournalEvent(kind: .click, outputTime: 1.0, x: 6, y: 6))
        _ = journal.append(JournalEvent(kind: .key, outputTime: 2.95, keyLabel: "A", keyIsShortcut: false))
        _ = journal.append(
            JournalEvent(kind: .micMute, outputTime: 2, muteEnd: 2.5))

        #expect(journal.cursor(at: 2)?.x == 10)
        #expect(journal.cursor(at: 3)?.x == 30)
        #expect(journal.clicks(before: 3, window: 0.3).count == 1)
        #expect(journal.keys(before: 3, window: 2) == ["A"])
        #expect(journal.isMicMuted(at: 2.2))
        #expect(!journal.isMicMuted(at: 2.6))
        #expect(journal.camera(at: 9) == nil)
    }

    @Test func cameraDecisionsResolveLatest() {
        var journal = EventJournal()
        let first = CameraEditDecision(shape: .circle, mirrored: true)
        let second = CameraEditDecision(shape: .square, mirrored: false)
        _ = journal.append(JournalEvent(kind: .camera, outputTime: 1, camera: first))
        _ = journal.append(JournalEvent(kind: .camera, outputTime: 5, camera: second))
        #expect(journal.camera(at: 4) == first)
        #expect(journal.camera(at: 5) == second)
    }

    @Test func documentRoundTripsWithVersionTolerance() throws {
        let document = EventJournalDocument(events: [
            JournalEvent(kind: .key, outputTime: 1, keyLabel: "⌘", keyIsShortcut: true)
        ])
        let data = try JSONEncoder().encode(document)
        let restored = try JSONDecoder().decode(EventJournalDocument.self, from: data)
        #expect(restored.version == EventJournalDocument.currentVersion)
        #expect(restored.events == document.events)

        let legacy = try JSONDecoder().decode(
            EventJournalDocument.self, from: Data(#"{"events":[]}"#.utf8))
        #expect(legacy.version == EventJournalDocument.currentVersion)
    }

    @Test func journalRebuildsFromDocumentInOrder() {
        let document = EventJournalDocument(events: [
            JournalEvent(kind: .cursor, outputTime: 2),
            JournalEvent(kind: .cursor, outputTime: 1),
        ])
        let journal = EventJournal(document: document)
        #expect(journal.cursor(at: 3)?.outputTime == 1)
    }
}

@Suite struct SourceBundleTests {
    @Test func manifestRoundTrips() throws {
        let manifest = SourceBundleManifest(
            target: .display(displayID: 7), preset: .smooth1080p60, codec: .h264,
            outputWidth: 1920, outputHeight: 1080, frameRate: .fps60,
            outputDuration: 12.5, hasMicTrack: true, micSegments: ["mic.m4a"],
            micSegmentStarts: [0], hasSystemTrack: true, systemStartOutput: 0,
            hasCameraTrack: false, droppedVideoFrames: 1, idleVideoFrames: 9)
        let data = try JSONEncoder().encode(manifest)
        let restored = try JSONDecoder().decode(SourceBundleManifest.self, from: data)
        #expect(restored == manifest)
    }

    @Test func readerRejectsAbsoluteTrackPaths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = SourceBundleManifest(
            target: .display(displayID: 1), preset: .balanced1080p30, codec: .h264,
            outputWidth: 64, outputHeight: 64, frameRate: .fps30, outputDuration: 1,
            hasMicTrack: true, micSegments: ["/etc/passwd"])
        try JSONEncoder().encode(manifest).write(
            to: root.appendingPathComponent(SourceBundleLayout.manifestFilename))
        do {
            _ = try SourceBundleReader.loadManifest(bundleURL: root)
            Issue.record("expected projectCorrupt for an absolute track path")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
    }

    @Test func readerRejectsFutureVersionsAndMissingManifests() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            _ = try SourceBundleReader.loadManifest(bundleURL: root)
            Issue.record("expected projectCorrupt for a missing manifest")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
        let future = SourceBundleManifest(
            version: SourceBundleLayout.manifestVersion + 1,
            target: .display(displayID: 1), preset: .balanced1080p30, codec: .h264,
            outputWidth: 64, outputHeight: 64, frameRate: .fps30, outputDuration: 1)
        try JSONEncoder().encode(future).write(
            to: root.appendingPathComponent(SourceBundleLayout.manifestFilename))
        do {
            _ = try SourceBundleReader.loadManifest(bundleURL: root)
            Issue.record("expected projectUnsupportedVersion")
        } catch let error as OCError {
            #expect(error.code == .projectUnsupportedVersion)
        }
    }

    @Test func missingJournalDecodesEmpty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try SourceBundleReader.loadJournal(bundleURL: root)
        #expect(journal.events.isEmpty)
    }

    @Test func trackStatusReportsPresence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1, 2, 3]).write(to: root.appendingPathComponent(SourceBundleLayout.screenTrack))
        let manifest = SourceBundleManifest(
            target: .display(displayID: 1), preset: .balanced1080p30, codec: .h264,
            outputWidth: 64, outputHeight: 64, frameRate: .fps30, outputDuration: 1,
            hasMicTrack: true, micSegments: ["mic.m4a"])
        let statuses = SourceBundleReader.trackStatus(bundleURL: root, manifest: manifest)
        #expect(statuses.first { $0.name == SourceBundleLayout.screenTrack }?.exists == true)
        #expect(statuses.first { $0.name == "mic.m4a" }?.exists == false)
    }

    @Test func micTrackNamesSegmentCorrectly() {
        #expect(SourceBundleLayout.micTrack(segment: 0) == "mic.m4a")
        #expect(SourceBundleLayout.micTrack(segment: 2) == "mic-2.m4a")
    }
}

@Suite struct BoundedQueueTests {
    @Test func overflowDropsOldestAndCounts() async {
        let queue = BoundedFrameQueue<Int>(capacity: 2)
        await queue.push(1)
        await queue.push(2)
        await queue.push(3)
        #expect(await queue.dropped == 1)
        #expect(await queue.pushed == 3)
        #expect(await queue.pop() == 2)
        #expect(await queue.pop() == 3)
        #expect(await queue.pop() == nil)
        #expect(await queue.isEmpty)
    }
}

@Suite struct RecordingConfigTests {
    @Test func errorMapperKeepsPermissionAndCancellationStable() {
        let cancelled = RecordingErrorMapper.map(CancellationError(), stage: "x")
        #expect(cancelled.code == .recordingCancelled)
        let denied = RecordingErrorMapper.map(
            NSError(domain: "sc", code: -3801), stage: "screen-start")
        #expect(denied.code == .recordingPermissionDenied)
        #expect(denied.recovery == .openSettings)
        let other = RecordingErrorMapper.map(NSError(domain: "sc", code: -1), stage: "y")
        #expect(other.code == .recordingFailed)
        let passthrough = RecordingErrorMapper.map(
            OCError(code: .recordingTargetGone), stage: "z")
        #expect(passthrough.code == .recordingTargetGone)
    }

    @Test func gifQualityMapPinsBothEndpoints() {
        let low = GIFQualityMap.map(0)
        #expect(low.scale == 0.25)
        #expect(low.frameInterval == 6)
        let high = GIFQualityMap.map(1)
        #expect(high.scale == 1)
        #expect(high.frameInterval == 1)
        let clamped = GIFQualityMap.map(9)
        #expect(clamped.frameInterval == 1)
    }

    @Test func movieInfoAudioSummaryTokens() {
        #expect(MovieInfo(durationSeconds: 1, byteCount: 1, pixelWidth: 1, pixelHeight: 1).audioSummary == "silent")
        #expect(
            MovieInfo(
                durationSeconds: 1, byteCount: 1, pixelWidth: 1, pixelHeight: 1,
                hasMicAudio: true
            ).audioSummary == "mic")
        #expect(
            MovieInfo(
                durationSeconds: 1, byteCount: 1, pixelWidth: 1, pixelHeight: 1,
                hasMicAudio: true, hasSystemAudio: true
            ).audioSummary == "mic+system")
    }

    @Test func qualityPresetCapsAndProofs() {
        #expect(RecordingQualityPreset.smooth1080p60.frameRate == .fps60)
        #expect(RecordingQualityPreset.crisp4k30.heightCap == 2160)
        #expect(RecordingQualityPreset.crisp4k30.needsCapabilityProof)
        #expect(!RecordingQualityPreset.balanced1080p30.needsCapabilityProof)
    }
}

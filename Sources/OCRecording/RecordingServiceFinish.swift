import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Finish third of `RecordingService`: input-event journaling
/// with spill/recovery, and the stop-time journal/manifest/
/// export/cleanup path.
extension RecordingService {
    // MARK: - Events

    func handleObserved(_ observed: ObservedInputEvent) {
        guard machine.isRecording, !timebase.isPausedSample(hostTime: observed.hostTime) else {
            return
        }
        let output = timebase.outputTime(for: observed.hostTime)
        switch observed.kind {
        case .cursorMove:
            guard
                let desktopX = observed.x, let desktopY = observed.y,
                let mapped = geometry.mapToOutput(
                    desktopX: desktopX, desktopY: desktopY, factor: outputFactor)
            else {
                return
            }
            appendJournal(
                JournalEvent(
                    kind: .cursor, outputTime: output,
                    x: mapped.x, y: mapped.y, cursorVisible: observed.cursorVisible,
                    appearanceID: JournalAppearanceIDs.stock,
                    hotspotX: 0, hotspotY: 0))
        case .click(let button, let count):
            guard config.clicks != nil else {
                return
            }
            guard
                let desktopX = observed.x, let desktopY = observed.y,
                let mapped = geometry.mapToOutput(
                    desktopX: desktopX, desktopY: desktopY, factor: outputFactor)
            else {
                return
            }
            appendJournal(
                JournalEvent(
                    kind: .click, outputTime: output, x: mapped.x, y: mapped.y,
                    button: button, clickCount: count))
        case .key(let label, let isShortcut):
            guard let keys = config.keys else {
                return
            }
            // Modifiers-only display (the default) drops bare typing
            // so typed text can never reach the journal; full-keys
            // display is an explicit opt-in.
            if keys.mode == .modifiersOnly, !isShortcut {
                return
            }
            appendJournal(
                JournalEvent(
                    kind: .key, outputTime: output,
                    keyLabel: label, keyIsShortcut: isShortcut))
            callbacks.onKeyChord?(label)
        }
    }

    func appendMuteSpan(from startHost: Double, to endHost: Double) {
        let start = timebase.outputTime(for: startHost)
        let end = timebase.outputTime(for: endHost)
        guard end > start else {
            return
        }
        appendJournal(JournalEvent(kind: .micMute, outputTime: start, muteEnd: end))
    }

    func appendJournal(_ event: JournalEvent) {
        if let spilled = journal.append(event) {
            spillWriter?.append(spilled: spilled)
        }
    }

    // MARK: - Stop helpers

    func stopSources() async {
        await screen.stop()
        await mic?.stop()
        await camera?.stop()
        await events?.stop()
    }

    func drainAll() async {
        // Pumps exit when their streams finish; drains exit when all
        // pumps are done and queues are empty. Bound the wait so a
        // wedged source cannot hang stop forever.
        for _ in 0..<500 {
            let videoEmpty = await videoQueue?.isEmpty ?? true
            let micEmpty = await micQueue?.isEmpty ?? true
            let systemEmpty = await systemQueue?.isEmpty ?? true
            let cameraEmpty = await cameraQueue?.isEmpty ?? true
            if allPumpsDone, videoEmpty, micEmpty, systemEmpty, cameraEmpty {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func finishWriters() async throws {
        await settleWriterSegments()
        do {
            _ = try await screenWriter?.finish()
            _ = try await micWriter?.finish()
            _ = try await systemWriter?.finish()
            _ = try await cameraWriter?.finish()
        } catch {
            throw RecordingErrorMapper.map(error, stage: "writer-finish")
        }
        screenWriter = nil
        micWriter = nil
        systemWriter = nil
        cameraWriter = nil
    }

    func cancelWriters() async {
        await settleWriterSegments()
        screenWriter?.cancel()
        micWriter?.cancel()
        systemWriter?.cancel()
        cameraWriter?.cancel()
        screenWriter = nil
        micWriter = nil
        systemWriter = nil
        cameraWriter = nil
    }

    func writeJournalAndManifest(staging: URL) async throws -> SourceBundleManifest {
        let spilled = spillWriter?.finish() ?? []
        let document = EventJournalDocument(
            events: (spilled + journal.events).sorted { $0.outputTime < $1.outputTime })
        spillWriter = nil
        do {
            try JSONEncoder().encode(document).write(
                to: staging.appendingPathComponent(SourceBundleLayout.journalFilename))
        } catch {
            throw OCError(code: .recordingFinalizeFailed, details: ["reason": "journal-write"])
        }
        let manifest = SourceBundleManifest(
            target: config.target, preset: config.preset, codec: config.codec,
            outputWidth: outputWidth, outputHeight: outputHeight,
            frameRate: config.frameRate, outputDuration: lastOutputTime,
            hasMicTrack: !micSegments.isEmpty, micSegments: micSegments,
            micSegmentStarts: micSegmentStarts,
            hasSystemTrack: systemFramesWritten, systemStartOutput: systemStartOutput,
            screenStartOutput: screenStartOutput,
            hasCameraTrack: cameraFramesWritten,
            stockCursor: true, cursorMode: config.cursor, presenterOverlay: presenterOverlay,
            journalSpilledEvents: journal.spilledCount,
            droppedVideoFrames: await queueDropped(videoQueue) + backpressureDropped,
            droppedAudioBuffers: await queueDropped(micQueue) + queueDropped(systemQueue)
                + backpressureDroppedAudio,
            droppedCameraFrames: await queueDropped(cameraQueue),
            idleVideoFrames: idleCount)
        do {
            try JSONEncoder().encode(manifest).write(
                to: staging.appendingPathComponent(SourceBundleLayout.manifestFilename))
        } catch {
            throw OCError(code: .recordingFinalizeFailed, details: ["reason": "manifest-write"])
        }
        return manifest
    }

    func commitRetainedBundle(staging: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: retainedRoot, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        let base = "recording-\(formatter.string(from: Date()))"
        var destination = retainedRoot.appendingPathComponent(
            "\(base).\(SourceBundleLayout.bundleExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = retainedRoot.appendingPathComponent(
                "\(base)-\(counter).\(SourceBundleLayout.bundleExtension)")
            counter += 1
        }
        // The in-progress marker stays until the whole stop succeeds
        // and cleanupStaging removes the directory: removing it before
        // the (large) bundle copy left a window where a kill stranded a
        // verified bundle that no recovery pass would claim.
        try await RecordingFinalizer.commitBundle(staged: staging, destination: destination)
        return destination
    }

    func renderFlattened(
        staging: URL, output: URL,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        // Both flavors render post-stop from the retained bundle so
        // overlays (cursor, clicks, keys, camera) always match the
        // journal.
        let decisions = FlattenedDecisions(
            cursor: config.cursor, cursorScale: 1,
            clicks: config.clicks, keysVisible: config.keys != nil,
            keyTheme: config.keys?.theme ?? .dark,
            camera: config.camera == nil ? nil : CameraEditDecision(),
            micGain: 1, systemGain: 1, monoMix: config.mic?.mono ?? false)
        if config.flavor == .gif {
            try await FlattenedExporter.exportGIF(
                bundleURL: staging, decisions: decisions, slider: config.gifSlider,
                outputURL: output,
                progress: { value in progress?(0.12 + 0.88 * value) },
                isCancelled: isCancelled)
            progress?(1)
            return
        }
        try await FlattenedExporter.export(
            bundleURL: staging, decisions: decisions, outputURL: output,
            progress: { value in progress?(0.12 + 0.88 * value) },
            isCancelled: isCancelled)
        progress?(1)
    }

    // MARK: - Failure and cleanup

    func fail(_ error: OCError) {
        guard fatal == nil else {
            return
        }
        fatal = error
        // A failure that lands while finalizing belongs to the running
        // stop(): it observes `fatal` and unwinds with quarantine, so a
        // concurrent teardown can never delete a take out from under it.
        guard machine.phase != .finalizing else {
            return
        }
        failureRecovery = Task {
            cancelTasks()
            await stopSources()
            await finishAvailableWritersForRecovery()
            await quarantineStaging(reason: "recording-failed")
            machine.resetToIdle()
            callbacks.onPhase?(machine.phase)
        }
    }

    func settleWriterSegments() async {
        let pending = pendingWriterFinishes
        pendingWriterFinishes.removeAll()
        for finish in pending { await finish.value }
    }

    func queueDropped(_ queue: BoundedFrameQueue<VideoFrame>?) async -> Int {
        await queue?.dropped ?? 0
    }

    func queueDropped(_ queue: BoundedFrameQueue<AudioFrame>?) async -> Int {
        await queue?.dropped ?? 0
    }

    func discardWork() async {
        cancelTasks()
        await stopSources()
        await cancelWriters()
        await cleanupStaging()
    }

    func cleanupStaging() async {
        spillWriter = nil
        if let staging = stagingDir {
            try? FileManager.default.removeItem(at: staging)
        }
        stagingDir = nil
    }

    func quarantineStaging(reason: String) async {
        spillWriter = nil
        guard let staging = stagingDir else {
            return
        }
        let quarantine = stagingRoot.appendingPathComponent("quarantine", isDirectory: true)
        let target = quarantine.appendingPathComponent("\(UUID().uuidString)-\(staging.lastPathComponent)")
        do {
            try FileManager.default.createDirectory(at: quarantine, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: staging, to: target)
        } catch {
            // A failed move is not permission to delete the take. Detach
            // it from this run and let next-launch reconciliation retry.
            OCLog.recording.error("recording quarantine deferred: \(reason, privacy: .public)")
        }
        stagingDir = nil
    }

    func resetRunState() {
        videoQueue = nil
        micQueue = nil
        systemQueue = nil
        cameraQueue = nil
        screenWriter = nil
        micWriter = nil
        systemWriter = nil
        cameraWriter = nil
        outputWidth = 0
        outputHeight = 0
        outputFactor = 1
        scaler = nil
        cameraSize = (0, 0)
        micSegments = []
        micSegmentStarts = []
        systemStartOutput = 0
        screenStartOutput = 0
        systemFramesWritten = false
        cameraFramesWritten = false
        micSegmentIndex = 0
        micRate = 0
        micChannels = 0
        micMuted = false
        micSilentSince = nil
        micSilentReported = false
        lastOutputTime = 0
        screenFramesWritten = 0
        pausedDropped = 0
        backpressureDropped = 0
        backpressureDroppedAudio = 0
        closedMuteSpans = []
        unexpectedStopReason = nil
        idleCount = 0
        pumpsDone = 0
        pumpsTotal = 0
        journal = EventJournal()
        fatal = nil
    }
}

/// Stock cursor appearance IDs (S1 gap: appearance capture is
/// unverified, so the journal references the stock rendering).
public enum JournalAppearanceIDs {
    public static let stock = "stock-arrow"
}

/// Incrementally spilled journal batches: JSON lines appended during
/// the recording so memory stays bounded on long sessions.
struct JournalSpillWriter {
    private let url: URL
    private var handle: FileHandle?

    init(directory: URL) throws {
        url = directory.appendingPathComponent("journal-spill.jsonl")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    mutating func append(spilled: [JournalEvent]) {
        guard let handle else {
            return
        }
        for event in spilled {
            if let data = try? JSONEncoder().encode(event) {
                try? handle.write(contentsOf: data)
                try? handle.write(contentsOf: Data([0x0A]))
            }
        }
    }

    mutating func finish() -> [JournalEvent] {
        try? handle?.close()
        handle = nil
        guard let data = try? Data(contentsOf: url) else {
            return []
        }
        try? FileManager.default.removeItem(at: url)
        var events: [JournalEvent] = []
        for line in data.split(separator: 0x0A) {
            if let event = try? JSONDecoder().decode(JournalEvent.self, from: Data(line)) {
                events.append(event)
            }
        }
        return events
    }
}

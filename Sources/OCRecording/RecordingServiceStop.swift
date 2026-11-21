import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Stop path of `RecordingService`: source shutdown, staged bundle
/// finalization with playability verification, optional bundle
/// retention, flattened render, and the finished-recording report.
extension RecordingService {
    // MARK: - Stop

    public func stop(
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws -> FinishedRecording {
        if let fatal {
            await failureRecovery?.value
            throw fatal
        }
        try machine.beginFinalizing()
        callbacks.onPhase?(machine.phase)
        do {
            return try await finalizeStopping(progress: progress, isCancelled: isCancelled)
        } catch {
            // Whatever the stage, never leave the machine wedged in
            // `.finalizing`: quarantine the staged bytes (committed
            // retained bundles stay committed) and return to idle.
            await quarantineStaging(reason: "stop-aborted")
            machine.resetToIdle()
            callbacks.onPhase?(machine.phase)
            throw error
        }
    }

    private func finalizeStopping(
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws -> FinishedRecording {
        await shutdownSources(progress: progress)
        progress?(0.08)
        let (staging, manifest) = try await finishStaging(isCancelled: isCancelled)
        progress?(0.12)
        if isCancelled?() == true {
            await cleanupStaging()
            machine.resetToIdle()
            throw OCError(code: .recordingCancelled, details: ["stage": "verify"])
        }
        logTruncationIfAny()
        let flattenedStaged = try await renderFlattenedOutput(
            staging: staging, progress: progress, isCancelled: isCancelled)
        let info: MovieInfo
        do {
            info = try await probeFlattened(url: flattenedStaged, manifest: manifest)
        } catch {
            try? FileManager.default.removeItem(at: flattenedStaged)
            throw error
        }
        var bundleURL: URL?
        if config.retainSources {
            do {
                bundleURL = try await commitRetainedBundle(staging: staging)
            } catch {
                try? FileManager.default.removeItem(at: flattenedStaged)
                throw error
            }
        }
        await cleanupStaging()
        try machine.finish()
        callbacks.onPhase?(machine.phase)
        let finished = await makeFinishedRecording(
            bundleURL: bundleURL, flattenedStaged: flattenedStaged, info: info)
        resetRunState()
        return finished
    }

    /// A stop that follows an unexpected platform stream stop is a
    /// truncation recovery, not a clean finish: the flatten still runs
    /// over what was captured, but the reason surfaces.
    private func logTruncationIfAny() {
        if let unexpectedStopReason {
            OCLog.recording.error(
                "recording truncated by stream stop: \(unexpectedStopReason, privacy: .public)")
        }
    }

    /// Renders the flattened output beside staging; a cancelled or
    /// failed flatten releases staging and the machine slot (committed
    /// retained bundles stay committed).
    private func renderFlattenedOutput(
        staging: URL, progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws -> URL {
        let flattenedName = config.flavor == .gif ? "flattened.gif" : "flattened.mp4"
        let flattenedStaged = stagingRoot.appendingPathComponent(
            "\(UUID().uuidString).\(flattenedName)")
        do {
            try await renderFlattened(
                staging: staging, output: flattenedStaged, progress: progress, isCancelled: isCancelled)
        } catch {
            await cleanupStaging()
            machine.resetToIdle()
            throw error
        }
        return flattenedStaged
    }

    private func makeFinishedRecording(
        bundleURL: URL?, flattenedStaged: URL, info: MovieInfo
    ) async -> FinishedRecording {
        FinishedRecording(
            bundleURL: bundleURL, flattenedStagedURL: flattenedStaged, info: info,
            flavor: config.flavor, duration: lastOutputTime,
            droppedVideo: await queueDropped(videoQueue) + backpressureDropped,
            droppedAudio: await queueDropped(micQueue) + queueDropped(systemQueue)
                + backpressureDroppedAudio,
            droppedCamera: await queueDropped(cameraQueue),
            idleVideo: idleCount, pauseCount: machine.pauseCount)
    }

    /// Flushes a trailing mute span, then stops sources, drains
    /// queues, and cancels pump tasks.
    func shutdownSources(progress: (@Sendable (Double) -> Void)?) async {
        if micMuted {
            closedMuteSpans.append((muteStartHost, RecordingClock.now()))
            appendMuteSpan(from: muteStartHost, to: RecordingClock.now())
            micMuted = false
        }
        progress?(0.02)
        await stopSources()
        await drainAll()
        cancelTasks()
    }

    /// Finishes writers, writes the journal/manifest, and verifies
    /// staged playability. Empty recordings and failures quarantine
    /// (never commit) and reset to idle.
    func finishStaging(
        isCancelled: (@Sendable () -> Bool)?
    ) async throws -> (staging: URL, manifest: SourceBundleManifest) {
        guard let staging = stagingDir else {
            throw OCError(code: .internalInvariant, details: ["stage": "stop-without-staging"])
        }
        guard screenFramesWritten > 0, outputWidth > 0 else {
            await cleanupStaging()
            machine.resetToIdle()
            throw OCError(code: .recordingCancelled, details: ["stage": "empty-recording"])
        }
        if isCancelled?() == true {
            await cancelWriters()
            await cleanupStaging()
            machine.resetToIdle()
            throw OCError(code: .recordingCancelled, details: ["stage": "stop"])
        }
        do {
            try await finishWriters()
        } catch {
            await quarantineStaging(reason: "writer-finish")
            machine.resetToIdle()
            throw error
        }
        let manifest = try await writeJournalAndManifest(staging: staging)
        let report = await RecordingFinalizer.verify(bundleURL: staging)
        guard report.playable else {
            await quarantineStaging(reason: report.issues.joined(separator: ","))
            machine.resetToIdle()
            throw OCError(
                code: .recordingFinalizeFailed,
                details: ["issues": report.issues.joined(separator: ",")])
        }
        return (staging, manifest)
    }

    /// Measures the flattened file. Source-contribution flags come
    /// from the retained bundle (which tracks actually recorded
    /// frames), not from configuration alone.
    func probeFlattened(url: URL, manifest: SourceBundleManifest) async throws -> MovieInfo {
        if config.flavor == .gif {
            let metrics = try GIFStreamMetadata.probe(url: url)
            return MovieInfo(
                durationSeconds: metrics.duration, byteCount: metrics.byteCount,
                pixelWidth: metrics.width, pixelHeight: metrics.height)
        }
        var probed = try await MovieProbe.probe(url: url)
        probed.hasMicAudio = manifest.hasMicTrack
        probed.hasSystemAudio = manifest.hasSystemTrack
        probed.hasCameraTrack = manifest.hasCameraTrack
        return probed
    }
}

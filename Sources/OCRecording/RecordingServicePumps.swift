import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Pump/drain/handle third of `RecordingService`: bounded-queue
/// pumps per source, drains, pause mapping, and the frame handlers
/// (video/audio/camera dispatch with mute accounting).
extension RecordingService {
    // MARK: - Setup

    func checkDisk() throws {
        try? FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let values = try? FileManager.default.attributesOfFileSystem(
            forPath: stagingRoot.path)
        let free = (values?[.systemFreeSize] as? Int) ?? 0
        if free > 0, free < config.limits.minimumFreeBytes {
            throw OCError(code: .recordingFailed, details: ["reason": "disk-full"])
        }
    }

    func makeStaging() throws -> URL {
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let staging = stagingRoot.appendingPathComponent("\(UUID().uuidString).staging", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let marker = staging.appendingPathComponent(SourceBundleLayout.inProgressMarker)
            let payload = ["startedAt": ISO8601DateFormatter().string(from: Date())]
            try JSONEncoder().encode(payload).write(to: marker)
            return staging
        } catch {
            throw OCError(
                code: .recordingFailed, recovery: .retry,
                details: ["stage": "staging", "underlying": String(describing: error)])
        }
    }

    func spawnPumps() {
        pumpsTotal =
            1 + (mic == nil ? 0 : 1) + (systemAudioStream == nil ? 0 : 1)
            + (camera == nil ? 0 : 1) + (events == nil ? 0 : 1)
        pumpsDone = 0
        tasks.append(Task { await self.pumpScreen() })
        tasks.append(Task { await self.drainVideo() })
        if mic != nil {
            tasks.append(Task { await self.pumpMic() })
            tasks.append(Task { await self.drainMic() })
            tasks.append(Task { await self.watchMicFormats() })
        }
        if systemAudioStream != nil {
            tasks.append(Task { await self.pumpSystem() })
            tasks.append(Task { await self.drainSystem() })
        }
        if camera != nil {
            tasks.append(Task { await self.pumpCamera() })
            tasks.append(Task { await self.drainCamera() })
        }
        if events != nil {
            tasks.append(Task { await self.pumpEvents() })
        }
    }

    func pumpFinished() {
        pumpsDone += 1
    }

    var allPumpsDone: Bool {
        pumpsDone >= pumpsTotal
    }

    func cancelTasks() {
        for task in tasks {
            task.cancel()
        }
        tasks = []
    }

    // MARK: - Pumps

    func pumpScreen() async {
        for await frame in screen.frames {
            await videoQueue?.push(frame)
        }
        pumpFinished()
    }

    func pumpMic() async {
        guard let mic else {
            return
        }
        for await frame in mic.frames {
            await micQueue?.push(frame)
        }
        pumpFinished()
    }

    func pumpSystem() async {
        guard let systemAudioStream else {
            return
        }
        for await frame in systemAudioStream {
            await systemQueue?.push(frame)
        }
        pumpFinished()
    }

    func pumpCamera() async {
        guard let camera else {
            return
        }
        for await frame in camera.frames {
            await cameraQueue?.push(frame)
        }
        pumpFinished()
    }

    func pumpEvents() async {
        guard let events else {
            return
        }
        for await observed in events.events {
            handleObserved(observed)
        }
        pumpFinished()
    }

    func watchMicFormats() async {
        guard let mic else {
            return
        }
        for await change in mic.formatChanges {
            _ = change
            // The next buffer carries the new format; segmentation
            // happens in the pump when it observes changed values.
        }
    }

    // MARK: - Drains

    func drainVideo() async {
        while !Task.isCancelled {
            if let frame = await videoQueue?.pop() {
                await handleVideo(frame)
                if fatal != nil {
                    return
                }
            } else if allPumpsDone {
                return
            } else {
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    func drainMic() async {
        while !Task.isCancelled {
            if let frame = await micQueue?.pop() {
                await handleAudio(frame, track: .mic)
            } else if allPumpsDone {
                return
            } else {
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    func drainSystem() async {
        while !Task.isCancelled {
            if let frame = await systemQueue?.pop() {
                await handleAudio(frame, track: .system)
            } else if allPumpsDone {
                return
            } else {
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    func drainCamera() async {
        while !Task.isCancelled {
            if let frame = await cameraQueue?.pop() {
                await handleCamera(frame)
            } else if allPumpsDone {
                return
            } else {
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    // MARK: - Frame handling

    enum AudioTrack {
        case mic
        case system
    }

    func handleVideo(_ frame: VideoFrame) async {
        if timebase.isPausedSample(hostTime: frame.hostTime) {
            pausedDropped += 1
            return
        }
        let output = timebase.outputTime(for: frame.hostTime)
        if frame.isIdle {
            idleCount += 1
        }
        if screenWriter == nil {
            do {
                try await startScreenWriter(firstFrame: frame)
            } catch {
                fail(RecordingErrorMapper.map(error, stage: "screen-writer-start"))
                return
            }
        }
        guard let writer = screenWriter, let scaler else {
            return
        }
        guard let scaled = scaler.scale(frame.pixelBuffer) else {
            backpressureDropped += 1
            return
        }
        let time = CMTime(seconds: output, preferredTimescale: 600)
        if await !appendVideo(writer, scaled, at: time) {
            if writer.hasFailed {
                fail(OCError(code: .recordingFailed, details: ["stage": "screen-append"]))
            } else {
                backpressureDropped += 1
            }
            return
        }
        screenFramesWritten += 1
        lastOutputTime = max(lastOutputTime, output)
    }

    /// Appends one video frame with bounded backpressure retries
    /// (~100ms of readiness waits) before giving up and counting it.
    func appendVideo(_ writer: MP4FileWriter, _ pixels: CVPixelBuffer, at time: CMTime) async -> Bool {
        for _ in 0..<50 {
            if writer.append(pixels, at: time) {
                return true
            }
            if writer.hasFailed {
                return false
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return writer.append(pixels, at: time)
    }

    /// Appends one audio buffer with bounded backpressure retries.
    func appendAudio(_ writer: AudioTrackWriter, _ buffer: CMSampleBuffer) async -> Bool {
        for _ in 0..<50 {
            if writer.append(buffer) {
                return true
            }
            if writer.hasFailed {
                return false
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return writer.append(buffer)
    }

    func handleAudio(_ frame: AudioFrame, track: AudioTrack) async {
        if timebase.isPausedSample(hostTime: frame.hostTime) {
            pausedDropped += 1
            return
        }
        if track == .mic {
            noteMicLevel(frame)
            if isMutedSample(hostTime: frame.hostTime) {
                return
            }
            await segmentMicIfNeeded(rate: frame.sampleRate, channels: frame.channels, hostTime: frame.hostTime)
        } else {
            noteSystemLevel(frame)
        }
        let output = timebase.outputTime(for: frame.hostTime)
        guard ensureAudioWriter(track: track, frame: frame) else {
            return
        }
        let writer = track == .mic ? micWriter : systemWriter
        guard
            let writer,
            let retimed = AudioRetimer.retime(
                frame.sampleBuffer, to: CMTime(seconds: output, preferredTimescale: 600))
        else {
            backpressureDroppedAudio += 1
            return
        }
        if await !appendAudio(writer, retimed) {
            if writer.hasFailed {
                fail(OCError(code: .recordingFailed, details: ["stage": "audio-append"]))
            } else {
                backpressureDroppedAudio += 1
            }
            return
        }
        if track == .system {
            systemFramesWritten = true
        }
        lastOutputTime = max(lastOutputTime, output)
    }

    /// Lazily starts the track writer on first audio (real
    /// capability validation inside). False after failing the run.
    func ensureAudioWriter(track: AudioTrack, frame: AudioFrame) -> Bool {
        if track == .mic, micWriter == nil {
            do {
                try startMicWriter(frame: frame)
            } catch {
                fail(RecordingErrorMapper.map(error, stage: "mic-writer-start"))
                return false
            }
        }
        if track == .system, systemWriter == nil {
            do {
                try startSystemWriter(frame: frame, staging: stagingDir)
            } catch {
                fail(RecordingErrorMapper.map(error, stage: "system-writer-start"))
                return false
            }
        }
        return true
    }

    func handleCamera(_ frame: VideoFrame) async {
        if timebase.isPausedSample(hostTime: frame.hostTime) {
            pausedDropped += 1
            return
        }
        let output = timebase.outputTime(for: frame.hostTime)
        if cameraWriter == nil {
            do {
                try await startCameraWriter(firstFrame: frame)
            } catch {
                fail(RecordingErrorMapper.map(error, stage: "camera-writer-start"))
                return
            }
        }
        guard let writer = cameraWriter else {
            return
        }
        let width = CVPixelBufferGetWidth(frame.pixelBuffer)
        let height = CVPixelBufferGetHeight(frame.pixelBuffer)
        let pixels: CVPixelBuffer
        if width == cameraSize.width, height == cameraSize.height {
            pixels = frame.pixelBuffer
        } else {
            let scaler = FrameScaler(targetWidth: cameraSize.width, targetHeight: cameraSize.height)
            guard let scaled = scaler.scale(frame.pixelBuffer) else {
                backpressureDropped += 1
                return
            }
            pixels = scaled
        }
        if await !appendVideo(writer, pixels, at: CMTime(seconds: output, preferredTimescale: 600)) {
            if writer.hasFailed {
                fail(OCError(code: .recordingFailed, details: ["stage": "camera-append"]))
            } else {
                backpressureDropped += 1
            }
            return
        }
        cameraFramesWritten = true
        lastOutputTime = max(lastOutputTime, output)
    }
}

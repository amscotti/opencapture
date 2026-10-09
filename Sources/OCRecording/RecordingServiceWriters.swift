import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Writer-start third of `RecordingService`: lazy writer start
/// with real capability validation, mic segmentation, and the
/// mic/system meter and silence reporting.
extension RecordingService {
    // MARK: - Writer start (lazy, validated)

    func startScreenWriter(firstFrame: VideoFrame) async throws {
        guard let staging = stagingDir else {
            throw OCError(code: .internalInvariant, details: ["stage": "screen-writer-no-staging"])
        }
        // The screen file is normalized to zero at the first frame;
        // the manifest keeps this absolute start as the export anchor.
        screenStartOutput = timebase.outputTime(for: firstFrame.hostTime)
        let sourceWidth = CVPixelBufferGetWidth(firstFrame.pixelBuffer)
        let sourceHeight = CVPixelBufferGetHeight(firstFrame.pixelBuffer)
        let size = OutputSizer.outputSize(
            sourceWidth: sourceWidth, sourceHeight: sourceHeight,
            preset: config.preset, retinaDownscale: config.retinaDownscale)
        let verdict = await VideoCapability.validate(
            width: size.width, height: size.height,
            frameRate: config.frameRate, codec: config.codec)
        guard verdict.supported else {
            throw OCError(
                code: .recordingUnsupportedConfig,
                details: [
                    "width": String(size.width), "height": String(size.height),
                    "reason": verdict.reason ?? "unknown",
                ])
        }
        outputWidth = size.width
        outputHeight = size.height
        let cropWidth = Double(geometry.cropPixels?.width ?? CGFloat(sourceWidth))
        outputFactor = cropWidth > 0 ? Double(size.width) / cropWidth : 1
        scaler = FrameScaler(
            cropPixels: geometry.cropPixels, targetWidth: size.width, targetHeight: size.height)
        let writer = MP4FileWriter()
        try writer.start(
            url: staging.appendingPathComponent(SourceBundleLayout.screenTrack),
            width: size.width, height: size.height,
            frameRate: config.frameRate, codec: config.codec)
        screenWriter = writer
    }

    func startMicWriter(frame: AudioFrame) throws {
        guard let staging = stagingDir else {
            throw OCError(code: .internalInvariant, details: ["stage": "mic-writer-no-staging"])
        }
        micRate = frame.sampleRate
        micChannels = frame.channels
        let name = SourceBundleLayout.micTrack(segment: micSegmentIndex)
        micSegments.append(name)
        // Segment start is this buffer's own output time — never the
        // last-drained screen time, which can run ahead or behind the
        // mic by hundreds of milliseconds.
        micSegmentStarts.append(timebase.outputTime(for: frame.hostTime))
        let writer = AudioTrackWriter()
        try writer.start(
            url: staging.appendingPathComponent(name),
            sampleRate: frame.sampleRate, channels: frame.channels)
        micWriter = writer
    }

    func startSystemWriter(frame: AudioFrame, staging: URL?) throws {
        guard let staging else {
            throw OCError(code: .internalInvariant, details: ["stage": "system-writer-no-staging"])
        }
        systemStartOutput = timebase.outputTime(for: frame.hostTime)
        let writer = AudioTrackWriter()
        try writer.start(
            url: staging.appendingPathComponent(SourceBundleLayout.systemTrack),
            sampleRate: frame.sampleRate, channels: frame.channels)
        systemWriter = writer
    }

    func startCameraWriter(firstFrame: VideoFrame) async throws {
        guard let staging = stagingDir else {
            throw OCError(code: .internalInvariant, details: ["stage": "camera-writer-no-staging"])
        }
        let sourceWidth = CVPixelBufferGetWidth(firstFrame.pixelBuffer)
        let sourceHeight = CVPixelBufferGetHeight(firstFrame.pixelBuffer)
        let scale = min(1.0, 1080.0 / Double(max(sourceHeight, 1)))
        let size = VideoCapability.normalize(
            width: max(Int((Double(sourceWidth) * scale).rounded()), 1),
            height: max(Int((Double(sourceHeight) * scale).rounded()), 1))
        let verdict = await VideoCapability.validate(
            width: size.width, height: size.height,
            frameRate: config.frameRate, codec: .h264)
        guard verdict.supported else {
            throw OCError(code: .recordingUnsupportedConfig, details: ["track": "camera"])
        }
        cameraSize = (size.width, size.height)
        let writer = MP4FileWriter()
        try writer.start(
            url: staging.appendingPathComponent(SourceBundleLayout.cameraTrack),
            width: size.width, height: size.height,
            frameRate: config.frameRate, codec: .h264)
        cameraWriter = writer
    }

    /// Segments the retained mic track when the device format changes
    /// mid-recording (USB unplug/replug): the current segment
    /// finalizes at the boundary and the next buffer opens a new one,
    /// so the output timeline never gaps or drifts.
    func segmentMicIfNeeded(rate: Double, channels: Int, hostTime: Double) {
        _ = hostTime
        guard micWriter != nil, rate != micRate || channels != micChannels else {
            return
        }
        micSegmentIndex += 1
        micRate = rate
        micChannels = channels
        let writer = micWriter
        micWriter = nil
        // Tracked like every lifecycle task so stop/discard can never
        // race the old segment's moov write against staging cleanup.
        pendingWriterFinishes.append(
            Task {
                try? await writer?.finish()
            })
    }

    // MARK: - Mic meter and silence

    func noteSystemLevel(_ frame: AudioFrame) {
        guard let peak = AudioLevelMeter.peak(of: frame.sampleBuffer) else {
            return
        }
        callbacks.onSystemLevel?(peak)
    }

    func noteMicLevel(_ frame: AudioFrame) {
        guard let peak = AudioLevelMeter.peak(of: frame.sampleBuffer) else {
            return
        }
        callbacks.onMicLevel?(peak)
        let now = RecordingClock.now()
        if peak < 0.005 {
            if micSilentSince == nil {
                micSilentSince = now
            }
            if !micSilentReported, let since = micSilentSince, now - since > 3 {
                micSilentReported = true
                callbacks.onMicSilent?(true)
            }
        } else {
            micSilentSince = nil
            if micSilentReported {
                micSilentReported = false
                callbacks.onMicSilent?(false)
            }
        }
    }
}

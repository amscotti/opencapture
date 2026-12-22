import CoreMedia
import Foundation
import OCCore
import ScreenCaptureKit

/// Screen-stream request: target plus framing. `sourceRectPoints`
/// carries the area sub-rect in display-local Quartz points (the
/// header-documented units); nil streams the whole target.
public struct ScreenStreamRequest: Sendable, Equatable {
    public var displayID: UInt32?
    public var windowID: UInt32?
    public var sourceRectPoints: CGRect?
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var frameRate: RecordingFrameRate
    public var capturesAudio: Bool
    public var excludingWindowIDs: [UInt32]

    public init(
        displayID: UInt32? = nil,
        windowID: UInt32? = nil,
        sourceRectPoints: CGRect? = nil,
        pixelWidth: Int,
        pixelHeight: Int,
        frameRate: RecordingFrameRate,
        capturesAudio: Bool,
        excludingWindowIDs: [UInt32] = []
    ) {
        self.displayID = displayID
        self.windowID = windowID
        self.sourceRectPoints = sourceRectPoints
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frameRate = frameRate
        self.capturesAudio = capturesAudio
        self.excludingWindowIDs = excludingWindowIDs
    }
}

/// Live screen + system-audio source over ScreenCaptureKit (REC-01,
/// REC-05): cursor-free pixels (`showsCursor = false`, native click
/// effects off) with system audio on a separate stream output. Idle
/// (unchanged-content) frames are flagged, never dropped, so duration
/// survives static content and idle is never misreported as loss.
public final class LiveScreenRecorder: NSObject, ScreenSource, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: SCStream?
    private var cancelled = false
    private var lastPixelBuffer: CVPixelBuffer?
    private var lastHostTime: Double = 0
    private var framesContinuation: AsyncStream<VideoFrame>.Continuation?
    private var audioContinuation: AsyncStream<AudioFrame>.Continuation?
    private let request: ScreenStreamRequest
    /// Optional unexpected-stop reporter; the service injects this so a
    /// truncated recording can surface the platform reason.
    public var onUnexpectedStop: (@Sendable (String) -> Void)?

    public let frames: AsyncStream<VideoFrame>
    /// System-audio buffers (48 kHz stereo per the configuration).
    /// Empty when the request disables audio capture.
    public let systemAudio: AsyncStream<AudioFrame>

    public init(request: ScreenStreamRequest) {
        self.request = request
        var framesBox: AsyncStream<VideoFrame>.Continuation?
        frames = AsyncStream(bufferingPolicy: MediaStreamPolicy.screenFrames) { framesBox = $0 }
        framesContinuation = framesBox
        var audioBox: AsyncStream<AudioFrame>.Continuation?
        systemAudio = AsyncStream(bufferingPolicy: MediaStreamPolicy.audioFrames) { audioBox = $0 }
        audioContinuation = audioBox
        super.init()
    }

    public func start() async throws {
        if lock.withLock({ cancelled }) {
            throw OCError(code: .recordingCancelled, details: ["stage": "screen-start"])
        }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw RecordingErrorMapper.map(error, stage: "screen-content")
        }
        if lock.withLock({ cancelled }) {
            throw OCError(code: .recordingCancelled, details: ["stage": "screen-start"])
        }
        let filter = try resolveFilter(content: content)
        let configuration = makeConfiguration()
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        let queue = DispatchQueue(label: "com.opencapture.screen", qos: .userInitiated)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if request.capturesAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            }
        } catch {
            throw RecordingErrorMapper.map(error, stage: "screen-output")
        }
        let abortedBeforeStart: Bool = lock.withLock {
            if cancelled { return true }
            self.stream = stream
            return false
        }
        if abortedBeforeStart {
            throw OCError(code: .recordingCancelled, details: ["stage": "screen-start"])
        }
        do {
            try await stream.startCapture()
        } catch {
            lock.withLock { self.stream = nil }
            throw RecordingErrorMapper.map(error, stage: "screen-start")
        }
        if lock.withLock({ cancelled }) {
            lock.withLock { self.stream = nil }
            try? await stream.stopCapture()
            throw OCError(code: .recordingCancelled, details: ["stage": "screen-start"])
        }
    }

    /// Resolves the capture filter: independent window, or display
    /// with the HUD (and any other excluded windows) removed.
    private func resolveFilter(content: SCShareableContent) throws -> SCContentFilter {
        if let windowID = request.windowID {
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw OCError(code: .recordingTargetGone, details: ["window": String(windowID)])
            }
            // Independent-window filters carry no exclusion list: the
            // HUD never overlaps a recorded window's content, and
            // area/display targets filter explicitly.
            return SCContentFilter(desktopIndependentWindow: window)
        }
        if let displayID = request.displayID {
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw OCError(code: .recordingTargetGone, details: ["display": String(displayID)])
            }
            let excluded = content.windows.filter { request.excludingWindowIDs.contains($0.windowID) }
            return SCContentFilter(display: display, excludingWindows: excluded)
        }
        throw OCError(code: .recordingFailed, details: ["stage": "screen-no-target"])
    }

    /// Cursor-free pixels with system audio on a separate output.
    private func makeConfiguration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = request.pixelWidth
        configuration.height = request.pixelHeight
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(request.frameRate.rawValue))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        if #available(macOS 15, *) {
            configuration.showMouseClicks = false
        }
        if request.windowID != nil {
            configuration.scalesToFit = true
        }
        if let sourceRect = request.sourceRectPoints {
            configuration.sourceRect = sourceRect
        }
        configuration.queueDepth = 8
        if request.capturesAudio {
            configuration.capturesAudio = true
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
        }
        return configuration
    }

    public func stop() async {
        let stopTime = RecordingClock.now()
        let stream: SCStream? = lock.withLock {
            cancelled = true
            let stream = self.stream
            self.stream = nil
            return stream
        }
        if let stream {
            try? await stream.stopCapture()
        }
        lock.withLock {
            if let held = Self.finalHeldFrame(
                lastPixelBuffer: lastPixelBuffer, lastHostTime: lastHostTime, stopTime: stopTime)
            {
                lastHostTime = held.hostTime
                framesContinuation?.yield(held)
            }
            lastPixelBuffer = nil
            lastHostTime = 0
            framesContinuation?.finish()
            audioContinuation?.finish()
            framesContinuation = nil
            audioContinuation = nil
        }
    }

    /// Emits a trailing held frame when ScreenCaptureKit stopped delivering
    /// idle notifications on a static screen before `stop()` ran. Keeps
    /// timestamps strictly monotonic past the writer's 600 Hz timebase.
    static func finalHeldFrame(
        lastPixelBuffer: CVPixelBuffer?, lastHostTime: Double, stopTime: Double
    ) -> VideoFrame? {
        guard
            let lastPixelBuffer,
            lastHostTime > 0,
            stopTime.isFinite,
            stopTime - lastHostTime >= 0.002
        else {
            return nil
        }
        return VideoFrame(pixelBuffer: lastPixelBuffer, hostTime: stopTime, isIdle: true)
    }
}

extension LiveScreenRecorder: SCStreamOutput {
    public func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType
    ) {
        _ = stream
        switch type {
        case .screen:
            let status = Self.frameStatus(sampleBuffer)
            let idle = status == .idle
            let hostTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            let arrival = RecordingClock.now()
            let timestamp = hostTime.isFinite && hostTime > 0 ? hostTime : arrival
            if let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
                lock.withLock {
                    lastPixelBuffer = pixels
                    lastHostTime = max(lastHostTime, timestamp)
                    framesContinuation?.yield(VideoFrame(pixelBuffer: pixels, hostTime: timestamp, isIdle: idle))
                }
            } else if idle {
                // ScreenCaptureKit emits idle notifications without a pixel
                // buffer and often repeats the last changed frame's PTS;
                // fall back to host arrival time so timestamps stay strictly
                // monotonic and output duration advances through static content.
                lock.withLock {
                    guard let last = lastPixelBuffer else { return }
                    let candidate = hostTime.isFinite && hostTime > lastHostTime ? hostTime : arrival
                    // Keep idle ticks separated past the writer's 600 Hz timebase.
                    guard candidate - lastHostTime >= 0.002 else { return }
                    lastHostTime = candidate
                    framesContinuation?.yield(VideoFrame(pixelBuffer: last, hostTime: candidate, isIdle: true))
                }
            }
        case .audio:
            let hostTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            let arrival = RecordingClock.now()
            _ = lock.withLock {
                audioContinuation?.yield(
                    AudioFrame(
                        sampleBuffer: sampleBuffer,
                        hostTime: hostTime.isFinite && hostTime > 0 ? hostTime : arrival,
                        sampleRate: 48_000, channels: 2))
            }
        case .microphone:
            // The microphone output is never added (the AVFoundation
            // path owns the mic on every OS); ignore defensively.
            break
        @unknown default:
            break
        }
    }

    /// Extracts `SCFrameStatus` from the sample attachments array (where
    /// ScreenCaptureKit stores `SCStreamFrameInfo` keys).
    public static func frameStatus(_ sampleBuffer: CMSampleBuffer) -> SCFrameStatus? {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let value = attachments.first?[.status] as? NSNumber
        else {
            return nil
        }
        return SCFrameStatus(rawValue: value.intValue)
    }
}

extension LiveScreenRecorder: SCStreamDelegate {
    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        _ = stream
        // The stream ended unexpectedly (target closed, display
        // slept). Finish the continuations so the service finalizes
        // what it has, and surface the reason so a truncated recording
        // is never indistinguishable from a clean stop (§5.5).
        let reason = String(describing: error)
        OCLogForRecording.streamStopped(reason)
        lock.withLock {
            lastPixelBuffer = nil
            lastHostTime = 0
            framesContinuation?.finish()
            audioContinuation?.finish()
        }
        onUnexpectedStop?(reason)
    }
}

private enum OCLogForRecording {
    static func streamStopped(_ error: String) {
        // Narrow logging seam: the service reports user-facing state;
        // this line exists so unexpected stops are never silent in
        // diagnostics. No payload data is logged.
        fputs("opencapture: screen stream stopped: \(error)\n", stderr)
    }
}

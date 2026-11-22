import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Public service-level types: cooperative cancellation, service
/// callbacks, the finished-recording report, and the state
/// machine's unconditional error-path reset.
/// Cooperative cancellation for stop-time export.
public final class RecordingCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    var cancelled = false

    public init() {}

    public func cancel() {
        lock.withLock { cancelled = true }
    }

    public var isCancelled: Bool {
        lock.withLock { cancelled }
    }
}

/// Service callbacks (all optional, all off the hot path except the
/// throttled mic meter).
public struct RecordingCallbacks: Sendable {
    public var onCountdownTick: (@Sendable (Int) -> Void)?
    public var onMicLevel: (@Sendable (Float) -> Void)?
    public var onSystemLevel: (@Sendable (Float) -> Void)?
    public var onMicSilent: (@Sendable (Bool) -> Void)?
    public var onKeyChord: (@Sendable (String) -> Void)?
    public var onPhase: (@Sendable (RecordingPhase) -> Void)?
    /// The screen stream stopped unexpectedly (target closed, display
    /// slept). Reported once with the platform error description so the
    /// run can surface truncation instead of a clean-looking stop.
    public var onStreamStopped: (@Sendable (String) -> Void)?

    public init(
        onCountdownTick: (@Sendable (Int) -> Void)? = nil,
        onMicLevel: (@Sendable (Float) -> Void)? = nil,
        onSystemLevel: (@Sendable (Float) -> Void)? = nil,
        onMicSilent: (@Sendable (Bool) -> Void)? = nil,
        onKeyChord: (@Sendable (String) -> Void)? = nil,
        onPhase: (@Sendable (RecordingPhase) -> Void)? = nil,
        onStreamStopped: (@Sendable (String) -> Void)? = nil
    ) {
        self.onCountdownTick = onCountdownTick
        self.onMicLevel = onMicLevel
        self.onSystemLevel = onSystemLevel
        self.onMicSilent = onMicSilent
        self.onKeyChord = onKeyChord
        self.onPhase = onPhase
        self.onStreamStopped = onStreamStopped
    }
}

/// Finished recording report: staged flattened file (the App commits
/// it through naming), the committed bundle (nil when sources are
/// not retained), measured facts, and loss accounting.
public struct FinishedRecording: Sendable {
    public let bundleURL: URL?
    public let flattenedStagedURL: URL
    public let info: MovieInfo
    public let flavor: RecordingOutputFlavor
    public let duration: Double
    public let droppedVideo: Int
    public let droppedAudio: Int
    public let droppedCamera: Int
    public let idleVideo: Int
    public let pauseCount: Int

    public init(
        bundleURL: URL?, flattenedStagedURL: URL, info: MovieInfo,
        flavor: RecordingOutputFlavor, duration: Double,
        droppedVideo: Int, droppedAudio: Int, droppedCamera: Int,
        idleVideo: Int, pauseCount: Int
    ) {
        self.bundleURL = bundleURL
        self.flattenedStagedURL = flattenedStagedURL
        self.info = info
        self.flavor = flavor
        self.duration = duration
        self.droppedVideo = droppedVideo
        self.droppedAudio = droppedAudio
        self.droppedCamera = droppedCamera
        self.idleVideo = idleVideo
        self.pauseCount = pauseCount
    }
}

extension RecordingStateMachine {
    /// Unconditional reset for error paths (stop failures, fatal
    /// mid-record errors). Normal paths use the checked transitions.
    mutating func resetToIdle() {
        self = RecordingStateMachine(phase: .idle, pauseCount: pauseCount)
    }
}

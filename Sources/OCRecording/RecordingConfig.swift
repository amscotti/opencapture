import CoreGraphics
import Foundation
import OCCore

/// Queue and buffer limits for one recording session. Decided before
/// implementation; the service enforces them and counts overflow.
public struct RecordingLimits: Sendable, Hashable, Equatable, Codable {
    /// Maximum queued video frames before the oldest drops (counted).
    public var maxVideoQueueFrames: Int
    /// Maximum queued audio buffers per audio track (counted).
    public var maxAudioBuffers: Int
    /// Maximum queued camera frames (counted).
    public var maxCameraFrames: Int
    /// Maximum retained journal events; older events persist to the
    /// staged journal file and leave memory (never dropped silently).
    public var maxJournalEventsInMemory: Int
    /// Minimum free disk bytes required to start (1 GiB).
    public var minimumFreeBytes: Int

    public init(
        maxVideoQueueFrames: Int = 90,
        maxAudioBuffers: Int = 256,
        maxCameraFrames: Int = 60,
        maxJournalEventsInMemory: Int = 50_000,
        minimumFreeBytes: Int = 1024 * 1024 * 1024
    ) {
        self.maxVideoQueueFrames = maxVideoQueueFrames
        self.maxAudioBuffers = maxAudioBuffers
        self.maxCameraFrames = maxCameraFrames
        self.maxJournalEventsInMemory = maxJournalEventsInMemory
        self.minimumFreeBytes = minimumFreeBytes
    }
}

/// Microphone source configuration (REC-04). A nil device UID means
/// the system default input; mono mixes channels at export while the
/// retained track preserves the device layout.
public struct MicSourceConfig: Sendable, Hashable, Equatable, Codable {
    public var deviceUID: String?
    public var mono: Bool

    public init(deviceUID: String? = nil, mono: Bool = false) {
        self.deviceUID = deviceUID
        self.mono = mono
    }
}

/// Camera source configuration (REC-06). The track is always
/// retained full-frame; shape/rect/mirror/fullscreen are edit
/// decisions, never destructive changes.
public struct CameraSourceConfig: Sendable, Hashable, Equatable, Codable {
    public var deviceUID: String?

    public init(deviceUID: String? = nil) {
        self.deviceUID = deviceUID
    }
}

/// Keystroke observation configuration (REC-08). Observation runs
/// only during active recording; countdown, pause, and idle never
/// record keys.
public struct KeyCaptureConfig: Sendable, Hashable, Equatable, Codable {
    public var mode: KeyDisplayMode
    public var theme: KeyDisplayTheme

    public init(mode: KeyDisplayMode = .modifiersOnly, theme: KeyDisplayTheme = .dark) {
        self.mode = mode
        self.theme = theme
    }
}

/// One recording session's full configuration. Built from settings
/// plus the confirmed target at start time; immutable afterwards.
public struct RecordingConfig: Sendable, Hashable, Equatable {
    public var target: RecordingTarget
    public var preset: RecordingQualityPreset
    public var codec: RecordingVideoCodec
    public var retinaDownscale: Bool
    /// Window IDs excluded from the screen source (own HUD/overlays
    /// plus capture-only desktop filtering).
    public var excludingWindowIDs: [UInt32]
    public var mic: MicSourceConfig?
    public var systemAudio: Bool
    public var camera: CameraSourceConfig?
    public var cursor: RecordingCursorMode
    public var clicks: ClickVisualizationStyle?
    public var keys: KeyCaptureConfig?
    public var flavor: RecordingOutputFlavor
    /// GIF quality slider 0–1 (GIF flavor only).
    public var gifSlider: Double
    public var retainSources: Bool
    public var limits: RecordingLimits

    public init(
        target: RecordingTarget,
        preset: RecordingQualityPreset = .balanced1080p30,
        codec: RecordingVideoCodec = .h264,
        retinaDownscale: Bool = false,
        excludingWindowIDs: [UInt32] = [],
        mic: MicSourceConfig? = nil,
        systemAudio: Bool = true,
        camera: CameraSourceConfig? = nil,
        cursor: RecordingCursorMode = .show,
        clicks: ClickVisualizationStyle? = ClickVisualizationStyle(),
        keys: KeyCaptureConfig? = nil,
        flavor: RecordingOutputFlavor = .mp4,
        gifSlider: Double = 0.7,
        retainSources: Bool = true,
        limits: RecordingLimits = RecordingLimits()
    ) {
        self.target = target
        self.preset = preset
        self.codec = codec
        self.retinaDownscale = retinaDownscale
        self.excludingWindowIDs = excludingWindowIDs
        self.mic = mic
        self.systemAudio = systemAudio
        self.camera = camera
        self.cursor = cursor
        self.clicks = clicks
        self.keys = keys
        self.flavor = flavor
        self.gifSlider = gifSlider
        self.retainSources = retainSources
        self.limits = limits
    }

    /// Output frame rate from the preset.
    public var frameRate: RecordingFrameRate {
        preset.frameRate
    }
}

/// Maps ScreenCaptureKit and capture-session failures to stable
/// recording errors. The `-3801` permission signature is pinned by
/// the spike probes; cancellation stays distinguishable.
public enum RecordingErrorMapper {
    public static let permissionDeniedCode = -3801

    public static func map(_ error: Error, stage: String) -> OCError {
        if error is CancellationError {
            return OCError(code: .recordingCancelled, details: ["stage": stage])
        }
        if let ocError = error as? OCError {
            return ocError
        }
        let nsError = error as NSError
        if nsError.code == permissionDeniedCode {
            return OCError(
                code: .recordingPermissionDenied, recovery: .openSettings,
                details: ["code": String(nsError.code), "stage": stage])
        }
        return OCError(
            code: .recordingFailed, recovery: .retry,
            details: [
                "stage": stage, "domain": nsError.domain, "code": String(nsError.code),
            ])
    }
}

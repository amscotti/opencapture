import CoreGraphics
import Foundation

/// Recording target: what the screen source captures (REC-01). Area
/// geometry is AppKit desktop points on one display; window and
/// display targets resolve to live ScreenCaptureKit filters at start.
public enum RecordingTarget: Sendable, Hashable, Equatable, Codable {
    case area(rectAppKit: CGRect, displayID: UInt32)
    case window(windowID: UInt32)
    case display(displayID: UInt32)

    /// Short stable token for logs, journal entries, and history.
    public var token: String {
        switch self {
        case .area: return "area"
        case .window: return "window"
        case .display: return "display"
        }
    }
}

/// Frame-rate choice (REC-02). 60 fps doubles encoder load; the
/// capability check disables it where the writer cannot sustain it.
public enum RecordingFrameRate: Int, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case fps30 = 30
    case fps60 = 60
}

/// Quality preset (REC-02). The preset names an output-height cap and
/// a frame rate; aspect is preserved and Retina sources downscale to
/// the cap. 4K is capability-gated at validation time.
public enum RecordingQualityPreset: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case balanced1080p30
    case smooth1080p60
    case crisp4k30

    /// Output height cap in pixels (width follows aspect).
    public var heightCap: Int {
        switch self {
        case .balanced1080p30, .smooth1080p60: return 1080
        case .crisp4k30: return 2160
        }
    }

    public var frameRate: RecordingFrameRate {
        switch self {
        case .balanced1080p30, .crisp4k30: return .fps30
        case .smooth1080p60: return .fps60
        }
    }

    /// True when this preset needs a capability proof before use.
    public var needsCapabilityProof: Bool {
        self == .crisp4k30
    }
}

/// Video codec (REC-02). H.264 MP4 is the baseline; HEVC is
/// capability-gated and never silently substituted.
public enum RecordingVideoCodec: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case h264
    case hevc
}

/// Which flattened file a recording produces. Sources are always
/// retained per policy; the flavor only chooses the export.
public enum RecordingOutputFlavor: String, Sendable, Hashable, Equatable, Codable {
    case mp4
    case gif
}

/// Cursor handling for one recording (REC-12). The screen source is
/// always captured cursor-free; this flag only decides whether the
/// flattened export composites the retained cursor metadata.
public enum RecordingCursorMode: String, Sendable, Hashable, Equatable, Codable {
    case show
    case hide
}

/// Click visualization style (REC-07).
public struct ClickVisualizationStyle: Sendable, Hashable, Equatable, Codable {
    /// sRGB components 0–1.
    public var red: Double
    public var green: Double
    public var blue: Double
    /// Highlight diameter in output pixels.
    public var diameter: Double
    public var filled: Bool
    public var animate: Bool

    public init(
        red: Double = 0.18, green: Double = 0.42, blue: Double = 1,
        diameter: Double = 44, filled: Bool = false, animate: Bool = true
    ) {
        self.red = red
        self.green = green
        self.blue = blue
        self.diameter = diameter
        self.filled = filled
        self.animate = animate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ClickVisualizationStyle()
        red = try container.decodeIfPresent(Double.self, forKey: .red) ?? defaults.red
        green = try container.decodeIfPresent(Double.self, forKey: .green) ?? defaults.green
        blue = try container.decodeIfPresent(Double.self, forKey: .blue) ?? defaults.blue
        diameter = try container.decodeIfPresent(Double.self, forKey: .diameter) ?? defaults.diameter
        filled = try container.decodeIfPresent(Bool.self, forKey: .filled) ?? defaults.filled
        animate = try container.decodeIfPresent(Bool.self, forKey: .animate) ?? defaults.animate
    }
}

/// Keystroke visualization scope (REC-08). Modifiers/shortcuts-only
/// is the default; all-keys is an explicit opt-in and is never
/// captured during countdown, pause, or idle.
public enum KeyDisplayMode: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case modifiersOnly
    case allKeys
}

/// On-screen key display theme (REC-08).
public enum KeyDisplayTheme: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case dark
    case light
}

/// Camera bubble shape (REC-06). Position, size, mirror, and
/// fullscreen are edit decisions recorded alongside the track.
public enum CameraBubbleShape: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case circle
    case square
    case rectangle
}

/// Floating recording-controls position (REC-11).
public enum RecordingHUDPosition: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

/// Measured facts about one movie file (REC-15). Every field is
/// measured from the encoded file, never estimated.
public struct MovieInfo: Sendable, Hashable, Equatable, Codable {
    public var durationSeconds: Double
    public var byteCount: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var hasMicAudio: Bool
    public var hasSystemAudio: Bool
    public var hasCameraTrack: Bool
    public var frameRate: Double

    public init(
        durationSeconds: Double, byteCount: Int, pixelWidth: Int, pixelHeight: Int,
        hasMicAudio: Bool = false, hasSystemAudio: Bool = false, hasCameraTrack: Bool = false,
        frameRate: Double = 30
    ) {
        self.durationSeconds = durationSeconds
        self.byteCount = byteCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.hasMicAudio = hasMicAudio
        self.hasSystemAudio = hasSystemAudio
        self.hasCameraTrack = hasCameraTrack
        self.frameRate = frameRate.isFinite && frameRate > 0 ? frameRate : 30
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        byteCount = try container.decodeIfPresent(Int.self, forKey: .byteCount) ?? 0
        pixelWidth = try container.decodeIfPresent(Int.self, forKey: .pixelWidth) ?? 0
        pixelHeight = try container.decodeIfPresent(Int.self, forKey: .pixelHeight) ?? 0
        hasMicAudio = try container.decodeIfPresent(Bool.self, forKey: .hasMicAudio) ?? false
        hasSystemAudio = try container.decodeIfPresent(Bool.self, forKey: .hasSystemAudio) ?? false
        hasCameraTrack = try container.decodeIfPresent(Bool.self, forKey: .hasCameraTrack) ?? false
        let decodedRate = try container.decodeIfPresent(Double.self, forKey: .frameRate) ?? 30
        frameRate = decodedRate.isFinite && decodedRate > 0 ? decodedRate : 30
    }

    /// Short audio summary for overlay/history lines ("Mic + System").
    public var audioSummary: String {
        switch (hasMicAudio, hasSystemAudio) {
        case (true, true): return "mic+system"
        case (true, false): return "mic"
        case (false, true): return "system"
        case (false, false): return "silent"
        }
    }
}

/// GIF quality mapping (REC-03, ADR-0008): the 0–1 slider maps to an
/// output scale and a frame interval. Both endpoints are fixed and
/// measured; there is no unmeasurable "small file" claim.
public struct GIFQualityMap: Sendable, Equatable {
    /// Output scale relative to the source (0.25–1.0).
    public let scale: Double
    /// Keep one frame per interval (1–6).
    public let frameInterval: Int

    public init(scale: Double, frameInterval: Int) {
        self.scale = scale
        self.frameInterval = frameInterval
    }

    public static func map(_ slider: Double) -> GIFQualityMap {
        let clamped = min(max(slider, 0), 1)
        // Slider 0 → quarter-size every 6th frame; slider 1 →
        // full-size every frame. Linear between the fixed endpoints.
        let scale = 0.25 + 0.75 * clamped
        let frameInterval = Int((6 - 5 * clamped).rounded())
        return GIFQualityMap(scale: scale, frameInterval: max(frameInterval, 1))
    }
}

/// Observed raw input from the platform tap layer (OCPlatform
/// produces these; the service filters them into journal entries).
/// Labels are display strings; the service never logs them.
/// Positions are desktop points in top-left-origin space (the
/// producer flips AppKit's bottom-left origin before emitting).
public struct ObservedInputEvent: Sendable, Hashable, Equatable {
    public enum Kind: Sendable, Hashable, Equatable {
        case cursorMove
        case click(button: Int, clickCount: Int)
        case key(label: String, isShortcut: Bool)
    }

    /// Host seconds at observation.
    public var hostTime: Double
    public var kind: Kind
    // x/y are the journal and Core Graphics vocabulary; renaming the
    // stored properties would churn the persisted contract for no gain.
    /// Desktop-point position for cursor/click events.
    public var x: Double?  // swiftlint:disable:this identifier_name
    public var y: Double?  // swiftlint:disable:this identifier_name
    /// Cursor visibility sample (cursor moves only).
    public var cursorVisible: Bool

    // swiftlint:disable:next identifier_name - journal/Core Graphics vocabulary.
    public init(hostTime: Double, kind: Kind, x: Double? = nil, y: Double? = nil, cursorVisible: Bool = true) {
        self.hostTime = hostTime
        self.kind = kind
        self.x = x
        self.y = y
        self.cursorVisible = cursorVisible
    }
}

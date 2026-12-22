import Foundation
import OCBackground
import OCCore
import OCRecording

/// Studio project payload (version 1): edit decisions over a retained
/// source set. The payload never holds absolute paths: `StudioSource`
/// names package-relative source files, so projects move and reopen
/// anywhere. Unknown top-level keys survive resaves untouched.
public struct StudioProjectDocument: Sendable, Hashable, Equatable, Codable {
    public static let currentVersion = 1

    public var version: Int
    public var source: StudioSource
    public var segments: [StudioSegment]
    public var zoom: StudioZoomTrack
    public var cursor: StudioCursorDecisions
    public var clicks: StudioClickDecisions
    public var keys: StudioKeyDecisions
    public var camera: CameraEditDecision?
    public var background: StudioBackgroundDecisions
    public var blur: MotionBlurSettings
    public var audio: StudioAudioMix
    public var callouts: [StudioCallout]
    public var unknownFields: JSONObject

    public init(
        version: Int = StudioProjectDocument.currentVersion,
        source: StudioSource,
        segments: [StudioSegment] = [],
        zoom: StudioZoomTrack = StudioZoomTrack(),
        cursor: StudioCursorDecisions = StudioCursorDecisions(),
        clicks: StudioClickDecisions = StudioClickDecisions(),
        keys: StudioKeyDecisions = StudioKeyDecisions(),
        camera: CameraEditDecision? = nil,
        background: StudioBackgroundDecisions = StudioBackgroundDecisions(),
        blur: MotionBlurSettings = MotionBlurSettings(),
        audio: StudioAudioMix = StudioAudioMix(),
        callouts: [StudioCallout] = [],
        unknownFields: JSONObject = [:]
    ) {
        self.version = version
        self.source = source
        self.segments = segments
        self.zoom = zoom
        self.cursor = cursor
        self.clicks = clicks
        self.keys = keys
        self.camera = camera
        self.background = background
        self.blur = blur
        self.audio = audio
        self.callouts = callouts
        self.unknownFields = unknownFields
    }

    private enum KnownKeys: String, CodingKey, CaseIterable {
        case version
        case source
        case segments
        case zoom
        case cursor
        case clicks
        case keys
        case camera
        case background
        case blur
        case audio
        case callouts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: KnownKeys.self)
        let defaults = StudioProjectDocument(source: StudioSource(kind: .flatImport, files: StudioSourceFiles()))
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        source = try container.decodeIfPresent(StudioSource.self, forKey: .source) ?? defaults.source
        segments = try container.decodeIfPresent([StudioSegment].self, forKey: .segments) ?? []
        zoom = try container.decodeIfPresent(StudioZoomTrack.self, forKey: .zoom) ?? StudioZoomTrack()
        cursor = try container.decodeIfPresent(StudioCursorDecisions.self, forKey: .cursor) ?? StudioCursorDecisions()
        clicks = try container.decodeIfPresent(StudioClickDecisions.self, forKey: .clicks) ?? StudioClickDecisions()
        keys = try container.decodeIfPresent(StudioKeyDecisions.self, forKey: .keys) ?? StudioKeyDecisions()
        camera = try container.decodeIfPresent(CameraEditDecision.self, forKey: .camera)
        background =
            try container.decodeIfPresent(StudioBackgroundDecisions.self, forKey: .background)
            ?? StudioBackgroundDecisions()
        blur = try container.decodeIfPresent(MotionBlurSettings.self, forKey: .blur) ?? MotionBlurSettings()
        audio = try container.decodeIfPresent(StudioAudioMix.self, forKey: .audio) ?? StudioAudioMix()
        callouts = try container.decodeIfPresent([StudioCallout].self, forKey: .callouts) ?? []
        let all = try decoder.singleValueContainer().decode([String: JSONValue].self)
        let known = Set(KnownKeys.allCases.map { $0.rawValue })
        unknownFields = JSONObject(all.filter { !known.contains($0.key) })
    }

    /// Full payload object including preserved unknown keys.
    public func jsonObject() throws -> JSONObject {
        let data = try JSONEncoder().encode(self)
        var object = try JSONDecoder().decode([String: JSONValue].self, from: data)
        object.removeValue(forKey: "unknownFields")
        for (key, value) in unknownFields.storage {
            object[key] = value
        }
        return JSONObject(object)
    }

    public static func decode(from object: JSONObject) throws -> StudioProjectDocument {
        let data = try JSONEncoder().encode(object.storage)
        return try JSONDecoder().decode(StudioProjectDocument.self, from: data)
    }
}

/// One timeline segment: a kept source range. Segments concatenate in
/// order on the timeline, so cutting or trimming ripples automatically:
/// the timeline is always derived, never stored. Times are seconds on
/// the source output timeline (pause-mapped for bundles).
public struct StudioSegment: Sendable, Hashable, Equatable, Codable {
    public static let minRate = 0.25
    public static let maxRate = 8.0
    public static let defaultRate = 1.0
    public static let timePitchMinRate = 0.5
    public static let timePitchMaxRate = 4.0

    public var id: UUID
    public var sourceStart: Double
    public var sourceEnd: Double
    /// Playback speed multiplier (`[0.25, 8.0]`, default `1.0`).
    public var rate: Double

    public static func clampRate(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else {
            return defaultRate
        }
        return min(max(raw, minRate), maxRate)
    }

    public init(id: UUID = UUID(), sourceStart: Double, sourceEnd: Double, rate: Double = StudioSegment.defaultRate) {
        self.id = id
        self.sourceStart = sourceStart
        self.sourceEnd = sourceEnd
        self.rate = Self.clampRate(rate)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        sourceStart = try container.decodeIfPresent(Double.self, forKey: .sourceStart) ?? 0
        sourceEnd = try container.decodeIfPresent(Double.self, forKey: .sourceEnd) ?? 0
        let decodedRate = try container.decodeIfPresent(Double.self, forKey: .rate) ?? Self.defaultRate
        rate = Self.clampRate(decodedRate)
    }

    /// Kept duration in source seconds; never negative.
    public var sourceDuration: Double {
        max(sourceEnd - sourceStart, 0)
    }

    /// Kept duration on the output timeline in seconds (`sourceDuration / rate`); never negative.
    public var duration: Double {
        sourceDuration / Self.clampRate(rate)
    }
}

/// Cursor presentation decisions. Smoothing resamples the journal
/// cursor path (see `CursorSmoothing`); it never edits pixels to erase
/// a baked cursor. Imports without cursor metadata disable smoothing
/// with an explanation instead of guessing.
public struct StudioCursorDecisions: Sendable, Hashable, Equatable, Codable {
    public var mode: RecordingCursorMode
    public var scale: Double
    /// Smoothing strength 0–1 (0 reproduces the raw journal path).
    public var smoothing: Double
    public var highlight: CursorHighlight?

    public init(
        mode: RecordingCursorMode = .show,
        scale: Double = 1,
        smoothing: Double = 0,
        highlight: CursorHighlight? = nil
    ) {
        self.mode = mode
        self.scale = scale
        self.smoothing = smoothing
        self.highlight = highlight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = StudioCursorDecisions()
        mode = try container.decodeIfPresent(RecordingCursorMode.self, forKey: .mode) ?? defaults.mode
        scale = try container.decodeIfPresent(Double.self, forKey: .scale) ?? defaults.scale
        smoothing = try container.decodeIfPresent(Double.self, forKey: .smoothing) ?? defaults.smoothing
        highlight = try container.decodeIfPresent(CursorHighlight.self, forKey: .highlight)
    }
}

/// Optional cursor highlight ring drawn around the cursor position.
public struct CursorHighlight: Sendable, Hashable, Equatable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var radius: Double
    public var lineWidth: Double

    public init(red: Double = 0.18, green: Double = 0.42, blue: Double = 1, radius: Double = 22, lineWidth: Double = 3)
    {
        self.red = red
        self.green = green
        self.blue = blue
        self.radius = radius
        self.lineWidth = lineWidth
    }
}

/// Click visualization overrides applied to journal click events.
public struct StudioClickDecisions: Sendable, Hashable, Equatable, Codable {
    public var enabled: Bool
    public var style: ClickVisualizationStyle

    public init(enabled: Bool = true, style: ClickVisualizationStyle = ClickVisualizationStyle()) {
        self.enabled = enabled
        self.style = style
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = StudioClickDecisions()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        style = try container.decodeIfPresent(ClickVisualizationStyle.self, forKey: .style) ?? defaults.style
    }
}

/// Keystroke caption decisions. `shortcutsOnly` keeps shortcut events
/// (the journal's shortcut flag) and drops the rest.
public struct StudioKeyDecisions: Sendable, Hashable, Equatable, Codable {
    public var visible: Bool
    public var shortcutsOnly: Bool

    public init(visible: Bool = false, shortcutsOnly: Bool = false) {
        self.visible = visible
        self.shortcutsOnly = shortcutsOnly
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = StudioKeyDecisions()
        visible = try container.decodeIfPresent(Bool.self, forKey: .visible) ?? defaults.visible
        shortcutsOnly = try container.decodeIfPresent(Bool.self, forKey: .shortcutsOnly) ?? defaults.shortcutsOnly
    }
}

/// Background decisions for video frames. `nil` style means no
/// background (the zoomed frame is the output). Reuses the Background
/// Tool engine per frame (see `BackgroundRenderer`).
public struct StudioBackgroundDecisions: Sendable, Hashable, Equatable, Codable {
    public var style: BackgroundStyle?

    public init(style: BackgroundStyle? = nil) {
        self.style = style
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        style = try container.decodeIfPresent(BackgroundStyle.self, forKey: .style)
    }
}

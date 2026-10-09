import Foundation
import OCCore

/// Recording preferences (REC-01…13): every recording behavior has a
/// persisted home owned by the Recording pane. Devices are stored as
/// stable unique IDs; a missing device degrades to the system default
/// with a note, never to a silent failure.
public struct RecordingPrefs: Sendable, Hashable, Equatable, Codable {
    public var qualityPreset: RecordingQualityPreset
    public var codec: RecordingVideoCodec
    /// Downscale Retina sources to 1x logical pixels.
    public var retinaDownscale: Bool
    /// Countdown before recording starts, in seconds (0 disables).
    public var countdownSeconds: Int
    /// Reuse the last confirmed recording region without changing the
    /// independent previous-screenshot area (REC-01/CAP-06).
    public var rememberLastArea: Bool
    public var lastRecordingArea: StoredArea?
    // Microphone (REC-04).
    public var micEnabled: Bool
    public var micDeviceUID: String?
    public var micMono: Bool
    // System audio (REC-05).
    public var systemAudioEnabled: Bool
    // Camera (REC-06).
    public var cameraEnabled: Bool
    public var cameraDeviceUID: String?
    public var cameraShape: CameraBubbleShape
    public var cameraMirrored: Bool
    // Cursor and visualizations (REC-07/08/12).
    public var cursorMode: RecordingCursorMode
    public var clickEnabled: Bool
    public var clickStyle: ClickVisualizationStyle
    public var keyDisplayEnabled: Bool
    public var keyDisplayMode: KeyDisplayMode
    public var keyDisplayTheme: KeyDisplayTheme
    // GIF (REC-03).
    public var gifQuality: Double
    // Source retention (Studio contract): keep the editable source
    // bundle after export. Storage lives under Application Support
    // next to history; lifetime follows the history retention in
    // force; deletion removes the whole bundle. Exported-file moves
    // and history pruning never orphan retained sources.
    public var retainEditableSources: Bool
    // Controls and environment (REC-11/13).
    public var hudPosition: RecordingHUDPosition
    public var preventDisplaySleep: Bool
    public var disableDimming: Bool
    /// Capture-only desktop exclusion for area/display recordings
    /// (output filtering, never a desktop mutation).
    public var excludeDesktopIcons: Bool
    /// Optional user-provided Focus shortcut name for the opt-in
    /// Focus/Shortcuts bridge. Nil disables the bridge entirely.
    public var focusShortcutName: String?
    /// Optional exit shortcut, run when the recording ends. When
    /// nil the entered Focus stays on (the setup surface says so).
    public var focusExitShortcutName: String?

    public init(
        qualityPreset: RecordingQualityPreset = .balanced1080p30,
        codec: RecordingVideoCodec = .h264,
        retinaDownscale: Bool = false,
        countdownSeconds: Int = 3,
        rememberLastArea: Bool = true,
        lastRecordingArea: StoredArea? = nil,
        micEnabled: Bool = false,
        micDeviceUID: String? = nil,
        micMono: Bool = false,
        systemAudioEnabled: Bool = true,
        cameraEnabled: Bool = false,
        cameraDeviceUID: String? = nil,
        cameraShape: CameraBubbleShape = .circle,
        cameraMirrored: Bool = true,
        cursorMode: RecordingCursorMode = .show,
        clickEnabled: Bool = true,
        clickStyle: ClickVisualizationStyle = ClickVisualizationStyle(),
        keyDisplayEnabled: Bool = false,
        keyDisplayMode: KeyDisplayMode = .modifiersOnly,
        keyDisplayTheme: KeyDisplayTheme = .dark,
        gifQuality: Double = 0.7,
        retainEditableSources: Bool = true,
        hudPosition: RecordingHUDPosition = .bottomRight,
        preventDisplaySleep: Bool = true,
        disableDimming: Bool = false,
        excludeDesktopIcons: Bool = false,
        focusShortcutName: String? = nil,
        focusExitShortcutName: String? = nil
    ) {
        self.qualityPreset = qualityPreset
        self.codec = codec
        self.retinaDownscale = retinaDownscale
        self.countdownSeconds = countdownSeconds
        self.rememberLastArea = rememberLastArea
        self.lastRecordingArea = lastRecordingArea
        self.micEnabled = micEnabled
        self.micDeviceUID = micDeviceUID
        self.micMono = micMono
        self.systemAudioEnabled = systemAudioEnabled
        self.cameraEnabled = cameraEnabled
        self.cameraDeviceUID = cameraDeviceUID
        self.cameraShape = cameraShape
        self.cameraMirrored = cameraMirrored
        self.cursorMode = cursorMode
        self.clickEnabled = clickEnabled
        self.clickStyle = clickStyle
        self.keyDisplayEnabled = keyDisplayEnabled
        self.keyDisplayMode = keyDisplayMode
        self.keyDisplayTheme = keyDisplayTheme
        self.gifQuality = gifQuality
        self.retainEditableSources = retainEditableSources
        self.hudPosition = hudPosition
        self.preventDisplaySleep = preventDisplaySleep
        self.disableDimming = disableDimming
        self.excludeDesktopIcons = excludeDesktopIcons
        self.focusShortcutName = focusShortcutName
        self.focusExitShortcutName = focusExitShortcutName
    }

    /// Explicit coding keys: the decoder split names the container
    /// type, which requires a declared enum. Cases and raw values
    /// match the previously synthesized keys exactly, so the
    /// synthesized encoder is unaffected.
    enum CodingKeys: String, CodingKey {
        case qualityPreset
        case codec
        case retinaDownscale
        case countdownSeconds
        case rememberLastArea
        case lastRecordingArea
        case micEnabled
        case micDeviceUID
        case micMono
        case systemAudioEnabled
        case cameraEnabled
        case cameraDeviceUID
        case cameraShape
        case cameraMirrored
        case cursorMode
        case clickEnabled
        case clickStyle
        case keyDisplayEnabled
        case keyDisplayMode
        case keyDisplayTheme
        case gifQuality
        case retainEditableSources
        case hudPosition
        case preventDisplaySleep
        case disableDimming
        case excludeDesktopIcons
        case focusShortcutName
        case focusExitShortcutName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RecordingPrefs()
        let quality = try Self.decodeQuality(from: container, defaults: defaults)
        qualityPreset = quality.preset
        codec = quality.codec
        retinaDownscale = quality.retinaDownscale
        countdownSeconds =
            try container.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? defaults.countdownSeconds
        rememberLastArea =
            try container.decodeIfPresent(Bool.self, forKey: .rememberLastArea) ?? defaults.rememberLastArea
        lastRecordingArea = try container.decodeIfPresent(StoredArea.self, forKey: .lastRecordingArea)
        micEnabled = try container.decodeIfPresent(Bool.self, forKey: .micEnabled) ?? defaults.micEnabled
        micDeviceUID =
            try container.decodeIfPresent(String.self, forKey: .micDeviceUID) ?? defaults.micDeviceUID
        micMono = try container.decodeIfPresent(Bool.self, forKey: .micMono) ?? defaults.micMono
        systemAudioEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .systemAudioEnabled) ?? defaults.systemAudioEnabled
        cameraEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .cameraEnabled) ?? defaults.cameraEnabled
        cameraDeviceUID =
            try container.decodeIfPresent(String.self, forKey: .cameraDeviceUID) ?? defaults.cameraDeviceUID
        cameraShape =
            try container.decodeIfPresent(CameraBubbleShape.self, forKey: .cameraShape) ?? defaults.cameraShape
        cameraMirrored =
            try container.decodeIfPresent(Bool.self, forKey: .cameraMirrored) ?? defaults.cameraMirrored
        cursorMode =
            try container.decodeIfPresent(RecordingCursorMode.self, forKey: .cursorMode) ?? defaults.cursorMode
        clickEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .clickEnabled) ?? defaults.clickEnabled
        clickStyle =
            try container.decodeIfPresent(ClickVisualizationStyle.self, forKey: .clickStyle)
            ?? defaults.clickStyle
        keyDisplayEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .keyDisplayEnabled) ?? defaults.keyDisplayEnabled
        keyDisplayMode =
            try container.decodeIfPresent(KeyDisplayMode.self, forKey: .keyDisplayMode) ?? defaults.keyDisplayMode
        keyDisplayTheme =
            try container.decodeIfPresent(KeyDisplayTheme.self, forKey: .keyDisplayTheme) ?? defaults.keyDisplayTheme
        gifQuality = try container.decodeIfPresent(Double.self, forKey: .gifQuality) ?? defaults.gifQuality
        retainEditableSources =
            try container.decodeIfPresent(Bool.self, forKey: .retainEditableSources)
            ?? defaults.retainEditableSources
        let environment = try Self.decodeEnvironment(from: container, defaults: defaults)
        hudPosition = environment.hudPosition
        preventDisplaySleep = environment.preventDisplaySleep
        disableDimming = environment.disableDimming
        excludeDesktopIcons = environment.excludeDesktopIcons
        focusShortcutName = environment.focusShortcutName
        focusExitShortcutName = environment.focusExitShortcutName
    }

    private struct DecodedQuality {
        let preset: RecordingQualityPreset
        let codec: RecordingVideoCodec
        let retinaDownscale: Bool
    }

    private static func decodeQuality(
        from container: KeyedDecodingContainer<CodingKeys>, defaults: RecordingPrefs
    ) throws -> DecodedQuality {
        try DecodedQuality(
            preset: container.decodeIfPresent(RecordingQualityPreset.self, forKey: .qualityPreset)
                ?? defaults.qualityPreset,
            codec: container.decodeIfPresent(RecordingVideoCodec.self, forKey: .codec) ?? defaults.codec,
            retinaDownscale: container.decodeIfPresent(Bool.self, forKey: .retinaDownscale) ?? defaults.retinaDownscale)
    }

    /// Decoded HUD/environment section (see `decodeEnvironment`).
    private struct DecodedEnvironment {
        var hudPosition: RecordingHUDPosition
        var preventDisplaySleep: Bool
        var disableDimming: Bool
        var excludeDesktopIcons: Bool
        var focusShortcutName: String?
        var focusExitShortcutName: String?
    }

    /// Decodes the HUD/environment section (split for the body-length
    /// rule). Static returning a struct: definite initialization
    /// forbids calling a mutating method before every property is set.
    private static func decodeEnvironment(
        from container: KeyedDecodingContainer<CodingKeys>, defaults: RecordingPrefs
    ) throws -> DecodedEnvironment {
        try DecodedEnvironment(
            hudPosition: container.decodeIfPresent(RecordingHUDPosition.self, forKey: .hudPosition)
                ?? defaults.hudPosition,
            preventDisplaySleep: container.decodeIfPresent(Bool.self, forKey: .preventDisplaySleep)
                ?? defaults.preventDisplaySleep,
            disableDimming: container.decodeIfPresent(Bool.self, forKey: .disableDimming)
                ?? defaults.disableDimming,
            excludeDesktopIcons: container.decodeIfPresent(Bool.self, forKey: .excludeDesktopIcons)
                ?? defaults.excludeDesktopIcons,
            focusShortcutName: container.decodeIfPresent(String.self, forKey: .focusShortcutName)
                ?? defaults.focusShortcutName,
            focusExitShortcutName: container.decodeIfPresent(String.self, forKey: .focusExitShortcutName)
                ?? defaults.focusExitShortcutName)
    }

    /// Clamped countdown (0–10 seconds).
    public var clampedCountdown: Int {
        min(max(countdownSeconds, 0), 10)
    }

    /// A remembered region is reusable only on the same unchanged display;
    /// never remap stale coordinates after hotplug or resolution changes.
    public func rememberedArea(displays: [(id: UInt32, frame: CGRect)]) -> CGRect? {
        guard rememberLastArea, let area = lastRecordingArea, area.isValid(now: displays),
            !area.rectAppKit.isEmpty, !area.rectAppKit.isInfinite, !area.rectAppKit.isNull,
            area.displayFrame.contains(area.rectAppKit)
        else { return nil }
        return area.rectAppKit
    }
}

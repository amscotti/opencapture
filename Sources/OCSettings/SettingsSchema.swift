import Foundation
import OCCore

/// Current settings schema version. Bumped only with a migration path.
public enum SettingsSchemaVersion {
    public static let current = 6
}

/// A persisted global-hotkey binding, stored opaquely by action ID.
///
/// The key code is a Carbon virtual key code and the modifiers are Carbon
/// modifier bits (`cmdKey`, `shiftKey`, `optionKey`, `controlKey`). The
/// hotkey engine interprets these values; the settings layer treats them as
/// plain integers so the two engines stay decoupled. Absence of a binding
/// for an action means unbound, which is a valid state.
public struct StoredHotkey: Sendable, Hashable, Equatable, Codable {
    public let keyCode: UInt32
    public let modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Immutable snapshot of every user preference.
///
/// Engines receive snapshots (or values derived from them) at action time;
/// they never read global defaults directly. Decoding tolerates missing
/// keys (older schemas) by substituting defaults; encoding always writes
/// the full current schema.
public struct OCSettingsSnapshot: Sendable, Equatable, Codable {
    /// Explicit keys (identical to the previously synthesized set): the
    /// decode helpers below reference this type, and the synthesized
    /// enum is only visible inside the Codable witness itself.
    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case launchAtLogin
        case menuBarIconHidden
        case soundsEnabled
        case hasCompletedOnboarding
        case hotkeys
        case imageFormat
        case jpegQuality
        case heicQuality
        case includeCursor
        case retinaMode
        case retinaSuffix2x
        case colorPolicy
        case cropNotchOnFullscreen
        case freezeScreen
        case saveFolderPath
        case organizeIntoSubfolders
        case namingTemplate
        case customNamingText
        case counterStart
        case counterNext
        case askForNameAfterCapture
        case afterCapture
        case windowFraming
        case overlayDimOpacity
        case qaoCorner
        case qaoAutoCloseSeconds
        case qaoShowOnActiveDisplay
        case qaoCardSize
        case defaultTool
        case closeAfterExport
        case paletteColors
        case annotationPresets
        case highlighterBrushHeight
        case highlighterSnapEnabled
        case counterStartNumber
        case defaultArrowStyle
        case defaultTextStyle
        case defaultCounterStyle
        case recentProjects
        case backgroundPresets
        case defaultBackgroundDesignID
        case scrollDirection
        case scrollMode
        case scrollSpeed
        case scrollWarningLengthPixels
        case aioDefaultMode
        case aioRememberSelection
        case lastCaptureArea
        case selfTimerSeconds
        case excludeDesktopIcons
        case capturePresets
        case activeCapturePresetName
        case ocrKeepLineBreaks
        case ocrLinkDetection
        case historyRetention
        case pinAppearance
        case urlsEnabled
        case recording
    }

    public var schemaVersion: Int
    public var launchAtLogin: Bool
    public var menuBarIconHidden: Bool
    public var soundsEnabled: Bool
    public var hasCompletedOnboarding: Bool
    /// Action raw value to binding. Missing entries are unbound.
    public var hotkeys: [String: StoredHotkey]
    // Screenshots pane.
    public var imageFormat: ExportImageFormat
    public var jpegQuality: Double
    public var heicQuality: Double
    public var includeCursor: Bool
    public var retinaMode: ScreenshotRetinaMode
    public var retinaSuffix2x: Bool
    public var colorPolicy: ScreenshotColorPolicy
    public var cropNotchOnFullscreen: Bool
    public var freezeScreen: Bool
    public var saveFolderPath: String?
    public var organizeIntoSubfolders: Bool
    public var namingTemplate: String
    public var customNamingText: String
    public var counterStart: Int
    public var counterNext: Int
    public var askForNameAfterCapture: Bool
    public var afterCapture: AfterCaptureRules
    public var windowFraming: WindowFramingPrefs
    /// Selection dimming opacity (0.30–0.60).
    public var overlayDimOpacity: Double
    // Quick Access pane.
    public var qaoCorner: QAOCorner
    public var qaoAutoCloseSeconds: Double?
    public var qaoShowOnActiveDisplay: Bool
    public var qaoCardSize: QAOCardSize
    // Annotate pane.
    public var defaultTool: EditorToolID
    public var closeAfterExport: Bool
    public var paletteColors: [StoredColor]
    public var annotationPresets: [PresetEnvelope]
    public var highlighterBrushHeight: Double
    public var highlighterSnapEnabled: Bool
    public var counterStartNumber: Int
    public var defaultArrowStyle: String
    public var defaultTextStyle: String
    public var defaultCounterStyle: String
    public var recentProjects: [String]
    // Background pane.
    public var backgroundPresets: [PresetEnvelope]
    public var defaultBackgroundDesignID: String
    // Screenshots pane: advanced capture (scrolling, All-In-One,
    // timer, clutter, presets, text recognition).
    public var scrollDirection: ScrollDirection
    public var scrollMode: ScrollCaptureMode
    /// Automatic-scroll speed multiplier (0.5–4.0, matching the UI).
    public var scrollSpeed: Double
    /// Overridable long-capture warning length in pixels along the
    /// scroll axis. Nil means the stitcher default. The hard
    /// allocation limit is not overridable and lives in the engine.
    public var scrollWarningLengthPixels: Int?
    public var aioDefaultMode: AIODefaultMode
    public var aioRememberSelection: Bool
    public var lastCaptureArea: StoredArea?
    /// Self-timer countdown in seconds; 0 disables the timer.
    public var selfTimerSeconds: Int
    /// Capture-only desktop exclusion: omit desktop-level windows
    /// from area/display captures. Desktop-wide hiding has no
    /// supported mechanism and is not offered.
    public var excludeDesktopIcons: Bool
    public var capturePresets: [PresetEnvelope]
    /// Name of the auto-applied capture preset; nil means none.
    public var activeCapturePresetName: String?
    public var ocrKeepLineBreaks: Bool
    public var ocrLinkDetection: Bool
    // History pane.
    public var historyRetention: HistoryRetention
    // Quick Access pane: pinned-screenshot appearance (view styling).
    public var pinAppearance: PinAppearancePrefs
    // Advanced pane: local URL commands honored (false ignores them;
    // the OS scheme registration itself is unchanged).
    public var urlsEnabled: Bool
    // Recording pane.
    public var recording: RecordingPrefs

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = OCSettingsSnapshot.defaults(stampVersion: false)
        self = try Self.decoded(container: container, defaults: defaults)
    }

    /// Decodes every key with per-key fallback to `defaults`, so older
    /// payloads missing new keys still load. Starts from `defaults` and
    /// overwrites: identical semantics to the previous inline form.
    private static func decoded(
        container: KeyedDecodingContainer<CodingKeys>, defaults: OCSettingsSnapshot
    ) throws -> OCSettingsSnapshot {
        var snapshot = defaults
        try snapshot.decodeCore(from: container, defaults: defaults)
        try snapshot.decodeEditor(from: container, defaults: defaults)
        return snapshot
    }

    private mutating func decodeCore(
        from container: KeyedDecodingContainer<CodingKeys>, defaults: OCSettingsSnapshot
    ) throws {
        try decodeAdvancedCapture(from: container, defaults: defaults)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        menuBarIconHidden =
            try container.decodeIfPresent(Bool.self, forKey: .menuBarIconHidden) ?? defaults.menuBarIconHidden
        soundsEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundsEnabled) ?? defaults.soundsEnabled
        hasCompletedOnboarding =
            try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? defaults.hasCompletedOnboarding
        hotkeys = try container.decodeIfPresent([String: StoredHotkey].self, forKey: .hotkeys) ?? defaults.hotkeys
        imageFormat =
            try container.decodeIfPresent(ExportImageFormat.self, forKey: .imageFormat) ?? defaults.imageFormat
        jpegQuality = try container.decodeIfPresent(Double.self, forKey: .jpegQuality) ?? defaults.jpegQuality
        heicQuality = try container.decodeIfPresent(Double.self, forKey: .heicQuality) ?? defaults.heicQuality
        includeCursor = try container.decodeIfPresent(Bool.self, forKey: .includeCursor) ?? defaults.includeCursor
        retinaMode =
            try container.decodeIfPresent(ScreenshotRetinaMode.self, forKey: .retinaMode) ?? defaults.retinaMode
        retinaSuffix2x = try container.decodeIfPresent(Bool.self, forKey: .retinaSuffix2x) ?? defaults.retinaSuffix2x
        colorPolicy =
            try container.decodeIfPresent(ScreenshotColorPolicy.self, forKey: .colorPolicy) ?? defaults.colorPolicy
        cropNotchOnFullscreen =
            try container.decodeIfPresent(Bool.self, forKey: .cropNotchOnFullscreen) ?? defaults.cropNotchOnFullscreen
        freezeScreen = try container.decodeIfPresent(Bool.self, forKey: .freezeScreen) ?? defaults.freezeScreen
        saveFolderPath = try container.decodeIfPresent(String.self, forKey: .saveFolderPath) ?? defaults.saveFolderPath
        organizeIntoSubfolders =
            try container.decodeIfPresent(Bool.self, forKey: .organizeIntoSubfolders) ?? defaults.organizeIntoSubfolders
        namingTemplate = try container.decodeIfPresent(String.self, forKey: .namingTemplate) ?? defaults.namingTemplate
        customNamingText =
            try container.decodeIfPresent(String.self, forKey: .customNamingText) ?? defaults.customNamingText
        counterStart = try container.decodeIfPresent(Int.self, forKey: .counterStart) ?? defaults.counterStart
        counterNext = try container.decodeIfPresent(Int.self, forKey: .counterNext) ?? defaults.counterNext
        askForNameAfterCapture =
            try container.decodeIfPresent(Bool.self, forKey: .askForNameAfterCapture) ?? defaults.askForNameAfterCapture
        afterCapture =
            try container.decodeIfPresent(AfterCaptureRules.self, forKey: .afterCapture) ?? defaults.afterCapture
        windowFraming =
            try container.decodeIfPresent(WindowFramingPrefs.self, forKey: .windowFraming) ?? defaults.windowFraming
        overlayDimOpacity =
            try container.decodeIfPresent(Double.self, forKey: .overlayDimOpacity) ?? defaults.overlayDimOpacity
        qaoCorner = try container.decodeIfPresent(QAOCorner.self, forKey: .qaoCorner) ?? defaults.qaoCorner
        qaoAutoCloseSeconds =
            try container.decodeIfPresent(Double.self, forKey: .qaoAutoCloseSeconds) ?? defaults.qaoAutoCloseSeconds
        qaoShowOnActiveDisplay =
            try container.decodeIfPresent(Bool.self, forKey: .qaoShowOnActiveDisplay) ?? defaults.qaoShowOnActiveDisplay
        qaoCardSize =
            try container.decodeIfPresent(QAOCardSize.self, forKey: .qaoCardSize) ?? defaults.qaoCardSize
    }

    private mutating func decodeAdvancedCapture(
        from container: KeyedDecodingContainer<CodingKeys>, defaults: OCSettingsSnapshot
    ) throws {
        scrollDirection =
            try container.decodeIfPresent(ScrollDirection.self, forKey: .scrollDirection) ?? defaults.scrollDirection
        scrollMode = try container.decodeIfPresent(ScrollCaptureMode.self, forKey: .scrollMode) ?? defaults.scrollMode
        scrollSpeed = try container.decodeIfPresent(Double.self, forKey: .scrollSpeed) ?? defaults.scrollSpeed
        scrollWarningLengthPixels =
            try container.decodeIfPresent(Int.self, forKey: .scrollWarningLengthPixels)
            ?? defaults.scrollWarningLengthPixels
        aioDefaultMode =
            try container.decodeIfPresent(AIODefaultMode.self, forKey: .aioDefaultMode) ?? defaults.aioDefaultMode
        aioRememberSelection =
            try container.decodeIfPresent(Bool.self, forKey: .aioRememberSelection) ?? defaults.aioRememberSelection
        lastCaptureArea =
            try container.decodeIfPresent(StoredArea.self, forKey: .lastCaptureArea) ?? defaults.lastCaptureArea
        selfTimerSeconds =
            try container.decodeIfPresent(Int.self, forKey: .selfTimerSeconds) ?? defaults.selfTimerSeconds
        excludeDesktopIcons =
            try container.decodeIfPresent(Bool.self, forKey: .excludeDesktopIcons) ?? defaults.excludeDesktopIcons
        capturePresets =
            try container.decodeIfPresent([PresetEnvelope].self, forKey: .capturePresets) ?? defaults.capturePresets
        activeCapturePresetName =
            try container.decodeIfPresent(String.self, forKey: .activeCapturePresetName)
            ?? defaults.activeCapturePresetName
        ocrKeepLineBreaks =
            try container.decodeIfPresent(Bool.self, forKey: .ocrKeepLineBreaks) ?? defaults.ocrKeepLineBreaks
        ocrLinkDetection =
            try container.decodeIfPresent(Bool.self, forKey: .ocrLinkDetection) ?? defaults.ocrLinkDetection
        historyRetention =
            try container.decodeIfPresent(HistoryRetention.self, forKey: .historyRetention)
            ?? defaults.historyRetention
        pinAppearance =
            try container.decodeIfPresent(PinAppearancePrefs.self, forKey: .pinAppearance)
            ?? defaults.pinAppearance
        urlsEnabled = try container.decodeIfPresent(Bool.self, forKey: .urlsEnabled) ?? defaults.urlsEnabled
        recording = try container.decodeIfPresent(RecordingPrefs.self, forKey: .recording) ?? defaults.recording
    }

    /// Canonical defaults. New keys must be added here and in `SettingsPane`.
    public static let defaults = OCSettingsSnapshot.defaults(stampVersion: true)
}

extension OCSettingsSnapshot {
    fileprivate static func defaults(stampVersion: Bool) -> OCSettingsSnapshot {
        OCSettingsSnapshot(schemaVersion: stampVersion ? SettingsSchemaVersion.current : 1)
    }

    private mutating func decodeEditor(
        from container: KeyedDecodingContainer<CodingKeys>, defaults: OCSettingsSnapshot
    ) throws {
        defaultTool =
            try container.decodeIfPresent(EditorToolID.self, forKey: .defaultTool) ?? defaults.defaultTool
        closeAfterExport =
            try container.decodeIfPresent(Bool.self, forKey: .closeAfterExport) ?? defaults.closeAfterExport
        paletteColors =
            try container.decodeIfPresent([StoredColor].self, forKey: .paletteColors) ?? defaults.paletteColors
        annotationPresets =
            try container.decodeIfPresent([PresetEnvelope].self, forKey: .annotationPresets)
            ?? defaults.annotationPresets
        highlighterBrushHeight =
            try container.decodeIfPresent(Double.self, forKey: .highlighterBrushHeight)
            ?? defaults.highlighterBrushHeight
        highlighterSnapEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .highlighterSnapEnabled) ?? defaults.highlighterSnapEnabled
        counterStartNumber =
            try container.decodeIfPresent(Int.self, forKey: .counterStartNumber) ?? defaults.counterStartNumber
        defaultArrowStyle =
            try container.decodeIfPresent(String.self, forKey: .defaultArrowStyle) ?? defaults.defaultArrowStyle
        defaultTextStyle =
            try container.decodeIfPresent(String.self, forKey: .defaultTextStyle) ?? defaults.defaultTextStyle
        defaultCounterStyle =
            try container.decodeIfPresent(String.self, forKey: .defaultCounterStyle) ?? defaults.defaultCounterStyle
        recentProjects =
            try container.decodeIfPresent([String].self, forKey: .recentProjects) ?? defaults.recentProjects
        backgroundPresets =
            try container.decodeIfPresent([PresetEnvelope].self, forKey: .backgroundPresets)
            ?? defaults.backgroundPresets
        defaultBackgroundDesignID =
            try container.decodeIfPresent(String.self, forKey: .defaultBackgroundDesignID)
            ?? defaults.defaultBackgroundDesignID
    }
}

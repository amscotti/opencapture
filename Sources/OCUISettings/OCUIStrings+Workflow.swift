import Foundation

/// Recording, History, Advanced, and About pane accessors. Lives
/// in an extension so the enum body stays under the body-length rule.
extension OCUIStrings {
    public static var recordingRememberArea: String { text("prefs.recording.rememberArea") }
    // MARK: - About pane

    public static var aboutTitle: String { text("prefs.about.title") }
    public static var aboutTagline: String { text("prefs.about.tagline") }
    public static var aboutVersion: String { text("prefs.about.version") }
    public static var aboutNoNetwork: String { text("prefs.about.noNetwork") }
    public static var aboutLicense: String { text("prefs.about.license") }
    public static var aboutCredits: String { text("prefs.about.credits") }

    // MARK: - Recording pane

    public static var recordingTitle: String { text("prefs.recording.title") }
    public static var recordingQuality: String { text("prefs.recording.quality") }
    public static var recordingPreset: String { text("prefs.recording.preset") }
    public static var recordingPresetBalanced: String { text("prefs.recording.presetBalanced") }
    public static var recordingPresetSmooth: String { text("prefs.recording.presetSmooth") }
    public static var recordingPresetCrisp: String { text("prefs.recording.presetCrisp") }
    public static var recordingCodec: String { text("prefs.recording.codec") }
    public static var recordingCodecH264: String { text("prefs.recording.codecH264") }
    public static var recordingCodecHEVC: String { text("prefs.recording.codecHEVC") }
    public static var recordingRetinaDownscale: String { text("prefs.recording.retinaDownscale") }
    public static var recordingRetinaDownscaleHelp: String { text("prefs.recording.retinaDownscaleHelp") }
    public static var recordingGIFQuality: String { text("prefs.recording.gifQuality") }
    public static var recordingSession: String { text("prefs.recording.session") }
    public static var recordingCountdown: String { text("prefs.recording.countdown") }
    public static var recordingSeconds: String { text("prefs.recording.seconds") }
    public static var recordingRetainSources: String { text("prefs.recording.retainSources") }
    public static var recordingRetainSourcesHelp: String { text("prefs.recording.retainSourcesHelp") }
    public static var recordingAudio: String { text("prefs.recording.audio") }
    public static var recordingMic: String { text("prefs.recording.mic") }
    public static var recordingMicMono: String { text("prefs.recording.micMono") }
    public static var recordingDeviceNote: String { text("prefs.recording.deviceNote") }
    public static var recordingSystemAudio: String { text("prefs.recording.systemAudio") }
    public static var recordingCamera: String { text("prefs.recording.camera") }
    public static var recordingCameraEnabled: String { text("prefs.recording.cameraEnabled") }
    public static var recordingCameraShape: String { text("prefs.recording.cameraShape") }
    public static var recordingShapeCircle: String { text("prefs.recording.shapeCircle") }
    public static var recordingShapeSquare: String { text("prefs.recording.shapeSquare") }
    public static var recordingShapeRectangle: String { text("prefs.recording.shapeRectangle") }
    public static var recordingCameraMirror: String { text("prefs.recording.cameraMirror") }
    public static var recordingOverlays: String { text("prefs.recording.overlays") }
    public static var recordingCursor: String { text("prefs.recording.cursor") }
    public static var recordingCursorShow: String { text("prefs.recording.cursorShow") }
    public static var recordingCursorHide: String { text("prefs.recording.cursorHide") }
    public static var recordingClicks: String { text("prefs.recording.clicks") }
    public static var recordingKeys: String { text("prefs.recording.keys") }
    public static var recordingKeysModifiers: String { text("prefs.recording.keysModifiers") }
    public static var recordingKeysAll: String { text("prefs.recording.keysAll") }
    public static var recordingKeysTheme: String { text("prefs.recording.keysTheme") }
    public static var recordingThemeDark: String { text("prefs.recording.themeDark") }
    public static var recordingThemeLight: String { text("prefs.recording.themeLight") }
    public static var recordingEnvironment: String { text("prefs.recording.environment") }
    public static var recordingHUDPosition: String { text("prefs.recording.hudPosition") }
    public static var recordingPosTopLeft: String { text("prefs.recording.posTopLeft") }
    public static var recordingPosTopRight: String { text("prefs.recording.posTopRight") }
    public static var recordingPosBottomLeft: String { text("prefs.recording.posBottomLeft") }
    public static var recordingPosBottomRight: String { text("prefs.recording.posBottomRight") }
    public static var recordingPreventSleep: String { text("prefs.recording.preventSleep") }
    public static var recordingDisableDimming: String { text("prefs.recording.disableDimming") }
    public static var recordingExcludeDesktop: String { text("prefs.recording.excludeDesktop") }
    public static var recordingFocusShortcut: String { text("prefs.recording.focusShortcut") }
    public static var recordingFocusPlaceholder: String { text("prefs.recording.focusPlaceholder") }
    public static var recordingFocusExit: String { text("prefs.recording.focusExit") }
    public static var recordingFocusExitPlaceholder: String { text("prefs.recording.focusExitPlaceholder") }

    // MARK: - History pane

    public static var historyTitle: String { text("prefs.history.title") }
    public static var historyRetention: String { text("prefs.history.retention") }
    public static var historyRetentionDay: String { text("prefs.history.retention.day") }
    public static var historyRetentionWeek: String { text("prefs.history.retention.week") }
    public static var historyRetentionMonth: String { text("prefs.history.retention.month") }
    public static var historyRetentionOff: String { text("prefs.history.retention.off") }
    public static var historyRetentionHelp: String { text("prefs.history.retentionHelp") }
    public static var historyStorage: String { text("prefs.history.storage") }
    public static var historyStorageValue: String { text("prefs.history.storageValue") }
    public static var historyOpen: String { text("prefs.history.open") }
    public static var historyClear: String { text("prefs.history.clear") }
    public static var historyClearTitle: String { text("prefs.history.clearTitle") }
    public static var historyClearMessage: String { text("prefs.history.clearMessage") }
    public static var historyClearAction: String { text("prefs.history.clearAction") }
    public static var historyClearCancel: String { text("prefs.history.clearCancel") }

    // MARK: - Advanced pane

    public static var advancedTitle: String { text("prefs.advanced.title") }
    public static var advancedURLs: String { text("prefs.advanced.urls") }
    public static var advancedURLsHelp: String { text("prefs.advanced.urlsHelp") }
    public static var advancedClear: String { text("prefs.advanced.clear") }
    public static var advancedClearHelp: String { text("prefs.advanced.clearHelp") }
    public static var advancedClearTitle: String { text("prefs.advanced.clearTitle") }
    public static var advancedClearMessage: String { text("prefs.advanced.clearMessage") }
    public static var advancedClearAction: String { text("prefs.advanced.clearAction") }
    public static var advancedClearCancel: String { text("prefs.advanced.clearCancel") }
    public static var advancedCleared: String { text("prefs.advanced.cleared") }
}

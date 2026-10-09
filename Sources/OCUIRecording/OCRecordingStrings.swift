import Foundation

/// Public access to this module's resource bundle (String Catalogs).
public enum OCUIRecordingBundle {
    public static var bundle: Bundle {
        Bundle.module
    }
}

/// Localized recording strings. Views resolve through this table;
/// tests pin the key list against the shipped catalog.
public enum OCRecordingStrings {
    public static func text(_ key: String) -> String {
        OCUIRecordingBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    public static var setupTitle: String { text("recording.setup.title") }
    public static var target: String { text("recording.setup.target") }
    public static var targetArea: String { text("recording.setup.target.area") }
    public static var targetWindow: String { text("recording.setup.target.window") }
    public static var targetDisplay: String { text("recording.setup.target.display") }
    public static var displayPicker: String { text("recording.setup.displayPicker") }
    public static var windowChosen: String { text("recording.setup.windowChosen") }
    public static var windowNone: String { text("recording.setup.windowNone") }
    public static var format: String { text("recording.setup.format") }
    public static var formatMovie: String { text("recording.setup.format.movie") }
    public static var formatGIF: String { text("recording.setup.format.gif") }
    public static var preset: String { text("recording.setup.preset") }
    public static var presetBalanced: String { text("recording.setup.preset.balanced") }
    public static var presetSmooth: String { text("recording.setup.preset.smooth") }
    public static var presetCrisp: String { text("recording.setup.preset.crisp") }
    public static var codec: String { text("recording.setup.codec") }
    public static var codecH264: String { text("recording.setup.codec.h264") }
    public static var codecHEVC: String { text("recording.setup.codec.hevc") }
    public static var gifQuality: String { text("recording.setup.gifQuality") }
    public static var sources: String { text("recording.setup.sources") }
    public static var mic: String { text("recording.setup.mic") }
    public static var micNone: String { text("recording.setup.micNone") }
    public static var micMono: String { text("recording.setup.micMono") }
    public static var systemAudio: String { text("recording.setup.systemAudio") }
    public static var camera: String { text("recording.setup.camera") }
    public static var cameraNone: String { text("recording.setup.cameraNone") }
    public static var cameraShape: String { text("recording.setup.cameraShape") }
    public static var shapeCircle: String { text("recording.setup.shape.circle") }
    public static var shapeSquare: String { text("recording.setup.shape.square") }
    public static var shapeRectangle: String { text("recording.setup.shape.rectangle") }
    public static var cameraMirror: String { text("recording.setup.cameraMirror") }
    public static var cameraPosition: String { text("recording.setup.cameraPosition") }
    public static var overlays: String { text("recording.setup.overlays") }
    public static var cursor: String { text("recording.setup.cursor") }
    public static var clicks: String { text("recording.setup.clicks") }
    public static var keys: String { text("recording.setup.keys") }
    public static var keysModifiers: String { text("recording.setup.keys.modifiers") }
    public static var keysAll: String { text("recording.setup.keys.all") }
    public static var keysTheme: String { text("recording.setup.keysTheme") }
    public static var themeDark: String { text("recording.setup.theme.dark") }
    public static var themeLight: String { text("recording.setup.theme.light") }
    public static var environment: String { text("recording.setup.environment") }
    public static var countdown: String { text("recording.setup.countdown") }
    public static var seconds: String { text("recording.setup.seconds") }
    public static var hudPosition: String { text("recording.setup.hudPosition") }
    public static var positionTopLeft: String { text("recording.setup.position.topLeft") }
    public static var positionTopRight: String { text("recording.setup.position.topRight") }
    public static var positionBottomLeft: String { text("recording.setup.position.bottomLeft") }
    public static var positionBottomRight: String { text("recording.setup.position.bottomRight") }
    public static var preventSleep: String { text("recording.setup.preventSleep") }
    public static var disableDimming: String { text("recording.setup.disableDimming") }
    public static var excludeDesktop: String { text("recording.setup.excludeDesktop") }
    public static var focusShortcut: String { text("recording.setup.focusShortcut") }
    public static var focusPlaceholder: String { text("recording.setup.focusPlaceholder") }
    public static var focusExit: String { text("recording.setup.focusExit") }
    public static var focusExitPlaceholder: String { text("recording.setup.focusExitPlaceholder") }
    public static var start: String { text("recording.setup.start") }
    public static var cancel: String { text("recording.setup.cancel") }
    public static var warningsTitle: String { text("recording.setup.warnings") }

    public static var warnScreenDenied: String { text("recording.warn.screenDenied") }
    public static var warnScreenNeeded: String { text("recording.warn.screenNeeded") }
    public static var warnMicDenied: String { text("recording.warn.micDenied") }
    public static var warnCameraDenied: String { text("recording.warn.cameraDenied") }
    public static var warnInputMonitoring: String { text("recording.warn.inputMonitoring") }
    public static var warnMicFallback: String { text("recording.warn.micFallback") }
    public static var warnCameraFallback: String { text("recording.warn.cameraFallback") }
    public static var warnPresetFallback: String { text("recording.warn.presetFallback") }
    public static var warnPresetNone: String { text("recording.warn.presetNone") }
    public static var warnCodecFallback: String { text("recording.warn.codecFallback") }
    public static var warnCodecNone: String { text("recording.warn.codecNone") }
    public static var warnGIFAudio: String { text("recording.warn.gifAudio") }
    public static var warnFullKeys: String { text("recording.warn.fullKeys") }
    public static var warnFocusStaysOn: String { text("recording.warn.focusStaysOn") }
    public static var warnStorageLow: String { text("recording.warn.storageLow") }

    public static var hudPause: String { text("recording.hud.pause") }
    public static var hudResume: String { text("recording.hud.resume") }
    public static var hudStop: String { text("recording.hud.stop") }
    public static var hudDiscard: String { text("recording.hud.discard") }
    public static var hudMute: String { text("recording.hud.mute") }
    public static var hudUnmute: String { text("recording.hud.unmute") }
    public static var hudCamera: String { text("recording.hud.camera") }
    public static var hudCameraFullscreen: String { text("recording.hud.cameraFullscreen") }
    public static var hudMic: String { text("recording.hud.mic") }
    public static var hudSystem: String { text("recording.hud.system") }
    public static var hudClipping: String { text("recording.hud.clipping") }
    public static var hudMuted: String { text("recording.hud.muted") }
    public static var hudFinalizing: String { text("recording.hud.finalizing") }
    public static var hudPaused: String { text("recording.hud.paused") }
    public static var hudRecordingState: String { text("recording.hud.recordingState") }
    public static var hudRecordingBadge: String { text("recording.hud.recordingBadge") }

    public static var countdownCancel: String { text("recording.countdown.cancel") }
    public static var countdownLabel: String { text("recording.countdown.label") }

    public static var bubbleLabel: String { text("recording.bubble.label") }

    public static var trimDuration: String { text("recording.trim.duration") }
    public static var trimRange: String { text("recording.trim.range") }
    public static var trimStart: String { text("recording.trim.start") }
    public static var trimEnd: String { text("recording.trim.end") }
    public static var trimApply: String { text("recording.trim.apply") }
    public static var trimImport: String { text("recording.trim.import") }
    public static var trimCancel: String { text("recording.trim.cancel") }

    /// Every key the UI resolves. Tests assert each exists in the catalog.
    public static var allKeys: [String] {
        [
            "recording.setup.title", "recording.setup.target", "recording.setup.target.area",
            "recording.setup.target.window", "recording.setup.target.display",
            "recording.setup.displayPicker", "recording.setup.windowChosen",
            "recording.setup.windowNone", "recording.setup.format",
            "recording.setup.format.movie", "recording.setup.format.gif",
            "recording.setup.preset", "recording.setup.preset.balanced",
            "recording.setup.preset.smooth", "recording.setup.preset.crisp",
            "recording.setup.codec", "recording.setup.codec.h264",
            "recording.setup.codec.hevc", "recording.setup.gifQuality",
            "recording.setup.sources", "recording.setup.mic",
            "recording.setup.micNone", "recording.setup.micMono",
            "recording.setup.systemAudio", "recording.setup.camera",
            "recording.setup.cameraNone", "recording.setup.cameraShape",
            "recording.setup.shape.circle", "recording.setup.shape.square",
            "recording.setup.shape.rectangle", "recording.setup.cameraMirror",
            "recording.setup.cameraPosition",
            "recording.setup.overlays", "recording.setup.cursor",
            "recording.setup.clicks", "recording.setup.keys",
            "recording.setup.keys.modifiers", "recording.setup.keys.all",
            "recording.setup.keysTheme", "recording.setup.theme.dark",
            "recording.setup.theme.light", "recording.setup.environment",
            "recording.setup.countdown", "recording.setup.seconds",
            "recording.setup.hudPosition", "recording.setup.position.topLeft",
            "recording.setup.position.topRight", "recording.setup.position.bottomLeft",
            "recording.setup.position.bottomRight", "recording.setup.preventSleep",
            "recording.setup.disableDimming", "recording.setup.excludeDesktop",
            "recording.setup.focusShortcut", "recording.setup.focusPlaceholder",
            "recording.setup.focusExit", "recording.setup.focusExitPlaceholder",
            "recording.setup.start", "recording.setup.cancel",
            "recording.setup.warnings",
            "recording.warn.screenDenied", "recording.warn.screenNeeded",
            "recording.warn.micDenied", "recording.warn.cameraDenied",
            "recording.warn.inputMonitoring", "recording.warn.micFallback",
            "recording.warn.cameraFallback", "recording.warn.presetFallback",
            "recording.warn.presetNone", "recording.warn.codecFallback",
            "recording.warn.codecNone", "recording.warn.gifAudio",
            "recording.warn.fullKeys", "recording.warn.focusStaysOn",
            "recording.warn.storageLow",
            "recording.hud.pause", "recording.hud.resume",
            "recording.hud.stop", "recording.hud.discard",
            "recording.hud.mute", "recording.hud.unmute",
            "recording.hud.camera", "recording.hud.cameraFullscreen",
            "recording.hud.mic", "recording.hud.system",
            "recording.hud.clipping", "recording.hud.muted",
            "recording.hud.finalizing", "recording.hud.paused",
            "recording.hud.recordingState", "recording.hud.recordingBadge",
            "recording.countdown.cancel", "recording.countdown.label",
            "recording.bubble.label",
            "recording.trim.duration", "recording.trim.range",
            "recording.trim.start", "recording.trim.end",
            "recording.trim.apply", "recording.trim.import",
            "recording.trim.cancel",
        ]
    }
}

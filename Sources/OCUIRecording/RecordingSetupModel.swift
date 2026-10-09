import Foundation
import OCCore
import OCSettings
import Observation

/// One selectable audio/video device in recording setup.
public struct RecordingDeviceOption: Sendable, Hashable, Equatable {
    public var uid: String
    public var displayName: String
    public var isSystemDefault: Bool

    public init(uid: String, displayName: String, isSystemDefault: Bool = false) {
        self.uid = uid
        self.displayName = displayName
        self.isSystemDefault = isSystemDefault
    }
}

/// The target a recording will capture, as chosen in setup.
public enum RecordingTargetChoice: Sendable, Hashable, Equatable {
    case area
    case window(windowID: UInt32?, title: String?)
    case display(index: Int, name: String?)
}

/// One permission's state for recording setup. The app maps live
/// platform values into this; the model only reasons about them.
public enum RecordingPermissionState: Sendable, Hashable, Equatable {
    case granted
    case denied
    case notDetermined
}

/// Permission states relevant to a recording.
public struct RecordingPermissions: Sendable, Hashable, Equatable {
    public var screen: RecordingPermissionState
    public var microphone: RecordingPermissionState
    public var camera: RecordingPermissionState
    public var inputMonitoring: RecordingPermissionState

    public init(
        screen: RecordingPermissionState = .notDetermined,
        microphone: RecordingPermissionState = .notDetermined,
        camera: RecordingPermissionState = .notDetermined,
        inputMonitoring: RecordingPermissionState = .notDetermined
    ) {
        self.screen = screen
        self.microphone = microphone
        self.camera = camera
        self.inputMonitoring = inputMonitoring
    }
}

/// Capability verdict for the chosen preset/codec, measured by the
/// app's probe encode. Unsupported choices explain a suggested alternative
/// without silently replacing the user's selected preset or codec.
public struct RecordingSetupCapability: Sendable, Hashable, Equatable {
    public var presetSupported: Bool
    public var fallbackPreset: RecordingQualityPreset?
    public var codecSupported: Bool
    public var fallbackCodec: RecordingVideoCodec?

    public init(
        presetSupported: Bool = true,
        fallbackPreset: RecordingQualityPreset? = nil,
        codecSupported: Bool = true,
        fallbackCodec: RecordingVideoCodec? = nil
    ) {
        self.presetSupported = presetSupported
        self.fallbackPreset = fallbackPreset
        self.codecSupported = codecSupported
        self.fallbackCodec = fallbackCodec
    }
}

/// Everything recording setup chooses. Mirrors `RecordingPrefs`
/// plus the per-recording target and GIF flavor; the app maps this
/// into the engine configuration at Start.
public struct RecordingSetupSelection: Sendable, Hashable, Equatable {
    public var target: RecordingTargetChoice
    public var preset: RecordingQualityPreset
    public var codec: RecordingVideoCodec
    public var gifFlavor: Bool
    public var countdownSeconds: Int
    public var micEnabled: Bool
    public var micUID: String?
    public var micMono: Bool
    public var systemAudioEnabled: Bool
    public var cameraEnabled: Bool
    public var cameraUID: String?
    public var cameraShape: CameraBubbleShape
    public var cameraMirrored: Bool
    public var cameraPosition: RecordingBubblePosition
    public var cursorMode: RecordingCursorMode
    public var clickEnabled: Bool
    /// Click-ring style carried from preferences (no setup editor;
    /// the engine honors the stored value).
    public var clickStyle: ClickVisualizationStyle
    public var keyDisplayEnabled: Bool
    public var keyDisplayMode: KeyDisplayMode
    public var keyDisplayTheme: KeyDisplayTheme
    public var gifQuality: Double
    public var hudPosition: RecordingHUDPosition
    public var preventDisplaySleep: Bool
    public var disableDimming: Bool
    public var excludeDesktopIcons: Bool
    public var focusShortcutName: String?
    public var focusExitShortcutName: String?

    public init(
        target: RecordingTargetChoice = .area,
        preset: RecordingQualityPreset = .balanced1080p30,
        codec: RecordingVideoCodec = .h264,
        gifFlavor: Bool = false,
        countdownSeconds: Int = 3,
        micEnabled: Bool = false,
        micUID: String? = nil,
        micMono: Bool = false,
        systemAudioEnabled: Bool = true,
        cameraEnabled: Bool = false,
        cameraUID: String? = nil,
        cameraShape: CameraBubbleShape = .circle,
        cameraMirrored: Bool = true,
        cameraPosition: RecordingBubblePosition = .bottomRight,
        cursorMode: RecordingCursorMode = .show,
        clickEnabled: Bool = true,
        clickStyle: ClickVisualizationStyle = ClickVisualizationStyle(),
        keyDisplayEnabled: Bool = false,
        keyDisplayMode: KeyDisplayMode = .modifiersOnly,
        keyDisplayTheme: KeyDisplayTheme = .dark,
        gifQuality: Double = 0.7,
        hudPosition: RecordingHUDPosition = .bottomRight,
        preventDisplaySleep: Bool = true,
        disableDimming: Bool = false,
        excludeDesktopIcons: Bool = false,
        focusShortcutName: String? = nil,
        focusExitShortcutName: String? = nil
    ) {
        self.target = target
        self.preset = preset
        self.codec = codec
        self.gifFlavor = gifFlavor
        self.countdownSeconds = countdownSeconds
        self.micEnabled = micEnabled
        self.micUID = micUID
        self.micMono = micMono
        self.systemAudioEnabled = systemAudioEnabled
        self.cameraEnabled = cameraEnabled
        self.cameraUID = cameraUID
        self.cameraShape = cameraShape
        self.cameraMirrored = cameraMirrored
        self.cameraPosition = cameraPosition
        self.cursorMode = cursorMode
        self.clickEnabled = clickEnabled
        self.clickStyle = clickStyle
        self.keyDisplayEnabled = keyDisplayEnabled
        self.keyDisplayMode = keyDisplayMode
        self.keyDisplayTheme = keyDisplayTheme
        self.gifQuality = gifQuality
        self.hudPosition = hudPosition
        self.preventDisplaySleep = preventDisplaySleep
        self.disableDimming = disableDimming
        self.excludeDesktopIcons = excludeDesktopIcons
        self.focusShortcutName = focusShortcutName
        self.focusExitShortcutName = focusExitShortcutName
    }

    public init(prefs: RecordingPrefs, target: RecordingTargetChoice = .area) {
        self.init(
            target: target,
            preset: prefs.qualityPreset,
            codec: prefs.codec,
            countdownSeconds: prefs.clampedCountdown,
            micEnabled: prefs.micEnabled,
            micUID: prefs.micDeviceUID,
            micMono: prefs.micMono,
            systemAudioEnabled: prefs.systemAudioEnabled,
            cameraEnabled: prefs.cameraEnabled,
            cameraUID: prefs.cameraDeviceUID,
            cameraShape: prefs.cameraShape,
            cameraMirrored: prefs.cameraMirrored,
            cursorMode: prefs.cursorMode,
            clickEnabled: prefs.clickEnabled,
            clickStyle: prefs.clickStyle,
            keyDisplayEnabled: prefs.keyDisplayEnabled,
            keyDisplayMode: prefs.keyDisplayMode,
            keyDisplayTheme: prefs.keyDisplayTheme,
            gifQuality: prefs.gifQuality,
            hudPosition: prefs.hudPosition,
            preventDisplaySleep: prefs.preventDisplaySleep,
            disableDimming: prefs.disableDimming,
            excludeDesktopIcons: prefs.excludeDesktopIcons,
            focusShortcutName: prefs.focusShortcutName,
            focusExitShortcutName: prefs.focusExitShortcutName
        )
    }

    /// Whether any enabled overlay needs Input Monitoring (cursor
    /// ring, click rings, or key chords all observe input).
    public var needsInputMonitoring: Bool {
        cursorMode == .show || clickEnabled || keyDisplayEnabled
    }

    /// Clamped countdown (0–10 seconds).
    public var clampedCountdown: Int {
        min(max(countdownSeconds, 0), 10)
    }
}

/// Observable setup state for the recording setup surface.
@Observable @MainActor
public final class RecordingSetupModel {
    public var selection: RecordingSetupSelection {
        didSet {
            if selection.preset != oldValue.preset || selection.codec != oldValue.codec
                || selection.gifFlavor != oldValue.gifFlavor
            {
                activeProbe = nil
                isCheckingCapability = true
                onProbeSelection?()
            }
        }
    }
    /// Fired when the user changes preset/codec so the session can
    /// re-probe hardware capability for the new combination (the
    /// panel-open probe alone goes stale as the form changes).
    public var onProbeSelection: (() -> Void)?
    public var permissions: RecordingPermissions
    public var microphones: [RecordingDeviceOption]
    public var cameras: [RecordingDeviceOption]
    public var capability: RecordingSetupCapability
    public var freeBytes: Int64?
    public internal(set) var isCheckingCapability = false
    @ObservationIgnored var activeProbe: RecordingCapabilityProbe?

    public init(
        selection: RecordingSetupSelection = RecordingSetupSelection(),
        permissions: RecordingPermissions = RecordingPermissions(),
        microphones: [RecordingDeviceOption] = [],
        cameras: [RecordingDeviceOption] = [],
        capability: RecordingSetupCapability = RecordingSetupCapability(),
        freeBytes: Int64? = nil
    ) {
        self.selection = selection
        self.permissions = permissions
        self.microphones = microphones
        self.cameras = cameras
        self.capability = capability
        self.freeBytes = freeBytes
    }

    public var warnings: [RecordingSetupWarning] {
        RecordingSetupWarnings.evaluate(snapshot)
    }

    private var snapshot: RecordingSetupSnapshot {
        RecordingSetupSnapshot(
            selection: selection,
            permissions: permissions,
            microphones: microphones,
            cameras: cameras,
            capability: capability,
            freeBytes: freeBytes)
    }

    public var canStart: Bool {
        !isCheckingCapability && !warnings.contains(where: { $0.severity == .blocking })
    }
}

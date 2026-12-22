import OCCore
import OCDesign
import OCSettings
import SwiftUI

/// Recording preferences pane: quality, session defaults, audio,
/// camera, overlays, and environment. Every control applies
/// instantly. Device selection lives in recording setup (devices
/// are remembered); the pane keeps the toggles and defaults.
public struct RecordingPaneView: View {
    @Bindable private var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section(OCUIStrings.recordingQuality) {
                Picker(OCUIStrings.recordingPreset, selection: presetBinding) {
                    Text(OCUIStrings.recordingPresetBalanced).tag(RecordingQualityPreset.balanced1080p30)
                    Text(OCUIStrings.recordingPresetSmooth).tag(RecordingQualityPreset.smooth1080p60)
                    Text(OCUIStrings.recordingPresetCrisp).tag(RecordingQualityPreset.crisp4k30)
                }
                Picker(OCUIStrings.recordingCodec, selection: codecBinding) {
                    Text(OCUIStrings.recordingCodecH264).tag(RecordingVideoCodec.h264)
                    Text(OCUIStrings.recordingCodecHEVC).tag(RecordingVideoCodec.hevc)
                }
                Toggle(OCUIStrings.recordingRetinaDownscale, isOn: retinaDownscaleBinding)
                    .help(OCUIStrings.recordingRetinaDownscaleHelp)
                LabeledContent(OCUIStrings.recordingGIFQuality) {
                    HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                        Slider(value: gifQualityBinding, in: 0...1)
                            .labelsHidden()
                            .accessibilityLabel(OCUIStrings.recordingGIFQuality)
                        Text("\(Int((model.snapshot.recording.gifQuality * 100).rounded()))%")
                            .font(OCDesignTokens.Font.readout)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }
            Section(OCUIStrings.recordingSession) {
                Stepper(
                    value: countdownBinding, in: 0...10,
                    label: {
                        Text(
                            "\(OCUIStrings.recordingCountdown) · \(secondsLabel(model.snapshot.recording.countdownSeconds))"
                        )
                    })
                Toggle(OCUIStrings.recordingRememberArea, isOn: rememberAreaBinding)
                Toggle(OCUIStrings.recordingRetainSources, isOn: retainSourcesBinding)
                    .help(OCUIStrings.recordingRetainSourcesHelp)
            }
            Section(OCUIStrings.recordingAudio) {
                Toggle(OCUIStrings.recordingMic, isOn: micBinding)
                if model.snapshot.recording.micEnabled {
                    Toggle(OCUIStrings.recordingMicMono, isOn: micMonoBinding)
                    Text(OCUIStrings.recordingDeviceNote)
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle(OCUIStrings.recordingSystemAudio, isOn: systemAudioBinding)
            }
            Section(OCUIStrings.recordingCamera) {
                Toggle(OCUIStrings.recordingCameraEnabled, isOn: cameraBinding)
                if model.snapshot.recording.cameraEnabled {
                    Picker(OCUIStrings.recordingCameraShape, selection: cameraShapeBinding) {
                        Text(OCUIStrings.recordingShapeCircle).tag(CameraBubbleShape.circle)
                        Text(OCUIStrings.recordingShapeSquare).tag(CameraBubbleShape.square)
                        Text(OCUIStrings.recordingShapeRectangle).tag(CameraBubbleShape.rectangle)
                    }
                    Toggle(OCUIStrings.recordingCameraMirror, isOn: cameraMirrorBinding)
                    Text(OCUIStrings.recordingDeviceNote)
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section(OCUIStrings.recordingOverlays) {
                Picker(OCUIStrings.recordingCursor, selection: cursorBinding) {
                    Text(OCUIStrings.recordingCursorShow).tag(RecordingCursorMode.show)
                    Text(OCUIStrings.recordingCursorHide).tag(RecordingCursorMode.hide)
                }
                Toggle(OCUIStrings.recordingClicks, isOn: clicksBinding)
                Toggle(OCUIStrings.recordingKeys, isOn: keysBinding)
                if model.snapshot.recording.keyDisplayEnabled {
                    Picker(OCUIStrings.recordingKeys, selection: keysModeBinding) {
                        Text(OCUIStrings.recordingKeysModifiers).tag(KeyDisplayMode.modifiersOnly)
                        Text(OCUIStrings.recordingKeysAll).tag(KeyDisplayMode.allKeys)
                    }
                    .labelsHidden()
                    Picker(OCUIStrings.recordingKeysTheme, selection: keysThemeBinding) {
                        Text(OCUIStrings.recordingThemeDark).tag(KeyDisplayTheme.dark)
                        Text(OCUIStrings.recordingThemeLight).tag(KeyDisplayTheme.light)
                    }
                }
            }
            Section(OCUIStrings.recordingEnvironment) {
                Picker(OCUIStrings.recordingHUDPosition, selection: hudPositionBinding) {
                    Text(OCUIStrings.recordingPosTopLeft).tag(RecordingHUDPosition.topLeft)
                    Text(OCUIStrings.recordingPosTopRight).tag(RecordingHUDPosition.topRight)
                    Text(OCUIStrings.recordingPosBottomLeft).tag(RecordingHUDPosition.bottomLeft)
                    Text(OCUIStrings.recordingPosBottomRight).tag(RecordingHUDPosition.bottomRight)
                }
                Toggle(OCUIStrings.recordingPreventSleep, isOn: preventSleepBinding)
                Toggle(OCUIStrings.recordingDisableDimming, isOn: disableDimmingBinding)
                Toggle(OCUIStrings.recordingExcludeDesktop, isOn: excludeDesktopBinding)
                LabeledContent(OCUIStrings.recordingFocusShortcut) {
                    TextField(
                        OCUIStrings.recordingFocusPlaceholder,
                        text: optionalText(focusBinding))
                }
                if model.snapshot.recording.focusShortcutName != nil {
                    LabeledContent(OCUIStrings.recordingFocusExit) {
                        TextField(
                            OCUIStrings.recordingFocusExitPlaceholder,
                            text: optionalText(focusExitBinding))
                    }
                }
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.recording)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.recordingTitle)
        .frame(minWidth: 320)
    }

    // MARK: - Bindings

    private func setting<T: Sendable>(
        _ keyPath: KeyPath<OCSettingsSnapshot, T>,
        set: @escaping @Sendable (inout OCSettingsSnapshot, T) -> Void
    ) -> Binding<T> {
        Binding(
            get: { model.snapshot[keyPath: keyPath] },
            set: { value in
                Task {
                    await model.update { set(&$0, value) }
                }
            })
    }

    private var presetBinding: Binding<RecordingQualityPreset> {
        setting(\.recording.qualityPreset) { $0.recording.qualityPreset = $1 }
    }

    private var codecBinding: Binding<RecordingVideoCodec> {
        setting(\.recording.codec) { $0.recording.codec = $1 }
    }

    private var retinaDownscaleBinding: Binding<Bool> {
        setting(\.recording.retinaDownscale) { $0.recording.retinaDownscale = $1 }
    }

    private var gifQualityBinding: Binding<Double> {
        setting(\.recording.gifQuality) { $0.recording.gifQuality = $1 }
    }

    private var countdownBinding: Binding<Int> {
        setting(\.recording.countdownSeconds) { $0.recording.countdownSeconds = $1 }
    }

    private var retainSourcesBinding: Binding<Bool> {
        setting(\.recording.retainEditableSources) { $0.recording.retainEditableSources = $1 }
    }

    private var rememberAreaBinding: Binding<Bool> {
        setting(\.recording.rememberLastArea) { $0.recording.rememberLastArea = $1 }
    }

    private var micBinding: Binding<Bool> {
        setting(\.recording.micEnabled) { $0.recording.micEnabled = $1 }
    }

    private var micMonoBinding: Binding<Bool> {
        setting(\.recording.micMono) { $0.recording.micMono = $1 }
    }

    private var systemAudioBinding: Binding<Bool> {
        setting(\.recording.systemAudioEnabled) { $0.recording.systemAudioEnabled = $1 }
    }

    private var cameraBinding: Binding<Bool> {
        setting(\.recording.cameraEnabled) { $0.recording.cameraEnabled = $1 }
    }

    private var cameraShapeBinding: Binding<CameraBubbleShape> {
        setting(\.recording.cameraShape) { $0.recording.cameraShape = $1 }
    }

    private var cameraMirrorBinding: Binding<Bool> {
        setting(\.recording.cameraMirrored) { $0.recording.cameraMirrored = $1 }
    }

    private var cursorBinding: Binding<RecordingCursorMode> {
        setting(\.recording.cursorMode) { $0.recording.cursorMode = $1 }
    }

    private var clicksBinding: Binding<Bool> {
        setting(\.recording.clickEnabled) { $0.recording.clickEnabled = $1 }
    }

    private var keysBinding: Binding<Bool> {
        setting(\.recording.keyDisplayEnabled) { $0.recording.keyDisplayEnabled = $1 }
    }

    private var keysModeBinding: Binding<KeyDisplayMode> {
        setting(\.recording.keyDisplayMode) { $0.recording.keyDisplayMode = $1 }
    }

    private var keysThemeBinding: Binding<KeyDisplayTheme> {
        setting(\.recording.keyDisplayTheme) { $0.recording.keyDisplayTheme = $1 }
    }

    private var hudPositionBinding: Binding<RecordingHUDPosition> {
        setting(\.recording.hudPosition) { $0.recording.hudPosition = $1 }
    }

    private var preventSleepBinding: Binding<Bool> {
        setting(\.recording.preventDisplaySleep) { $0.recording.preventDisplaySleep = $1 }
    }

    private var disableDimmingBinding: Binding<Bool> {
        setting(\.recording.disableDimming) { $0.recording.disableDimming = $1 }
    }

    private var excludeDesktopBinding: Binding<Bool> {
        setting(\.recording.excludeDesktopIcons) { $0.recording.excludeDesktopIcons = $1 }
    }

    private var focusBinding: Binding<String?> {
        setting(\.recording.focusShortcutName) { $0.recording.focusShortcutName = $1 }
    }

    private var focusExitBinding: Binding<String?> {
        setting(\.recording.focusExitShortcutName) { $0.recording.focusExitShortcutName = $1 }
    }

    private func optionalText(_ value: Binding<String?>) -> Binding<String> {
        Binding(
            get: { value.wrappedValue ?? "" },
            set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    private func secondsLabel(_ seconds: Int) -> String {
        String(format: OCUIStrings.recordingSeconds, seconds)
    }
}

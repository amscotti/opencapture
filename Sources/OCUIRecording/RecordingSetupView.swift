import OCCore
import OCDesign
import SwiftUI

/// Recording setup surface: target, format, sources, overlays, and
/// environment in one form, with blocking/advisory warnings above
/// the Start button. Window picking happens in the overlay; this
/// view shows the chosen window title.
public struct RecordingSetupView: View {
    @Bindable public var model: RecordingSetupModel
    public var displayNames: [String]
    public var onStart: () -> Void
    public var onCancel: () -> Void

    public init(
        model: RecordingSetupModel,
        displayNames: [String],
        onStart: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.model = model
        self.displayNames = displayNames
        self.onStart = onStart
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingM) {
            Text(OCRecordingStrings.setupTitle)
                .font(OCDesignTokens.Font.title)
            Form {
                targetSection
                formatSection
                sourcesSection
                overlaysSection
                environmentSection
            }
            .formStyle(.grouped)
            warningsSection
            HStack {
                Spacer()
                Button(OCRecordingStrings.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(OCRecordingStrings.start, action: onStart)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canStart)
            }
        }
        .padding(OCDesignTokens.Geometry.paddingM)
        .frame(minWidth: 460, minHeight: 560)
    }

    // MARK: - Sections

    private var targetSection: some View {
        Section(OCRecordingStrings.target) {
            Picker(OCRecordingStrings.target, selection: targetKind) {
                Text(OCRecordingStrings.targetArea).tag(TargetKind.area)
                Text(OCRecordingStrings.targetWindow).tag(TargetKind.window)
                Text(OCRecordingStrings.targetDisplay).tag(TargetKind.display)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch model.selection.target {
            case .area:
                EmptyView()
            case .window(_, let title):
                LabeledContent(OCRecordingStrings.windowChosen) {
                    Text(title ?? OCRecordingStrings.windowNone)
                        .foregroundStyle(.secondary)
                }
            case .display:
                Picker(OCRecordingStrings.displayPicker, selection: displayIndex) {
                    ForEach(displayNames.indices, id: \.self) { index in
                        Text(displayNames[index]).tag(index)
                    }
                }
                .disabled(displayNames.isEmpty)
            }
        }
    }

    private var formatSection: some View {
        Section(OCRecordingStrings.format) {
            Picker(OCRecordingStrings.format, selection: $model.selection.gifFlavor) {
                Text(OCRecordingStrings.formatMovie).tag(false)
                Text(OCRecordingStrings.formatGIF).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Picker(OCRecordingStrings.preset, selection: $model.selection.preset) {
                ForEach(RecordingQualityPreset.allCases, id: \.self) { preset in
                    Text(presetName(preset)).tag(preset)
                }
            }
            if !model.selection.gifFlavor {
                Picker(OCRecordingStrings.codec, selection: $model.selection.codec) {
                    ForEach(RecordingVideoCodec.allCases, id: \.self) { codec in
                        Text(codecName(codec)).tag(codec)
                    }
                }
            } else {
                Slider(
                    value: $model.selection.gifQuality, in: 0...1,
                    label: { Text(OCRecordingStrings.gifQuality) })
            }
        }
    }

    private var sourcesSection: some View {
        Section(OCRecordingStrings.sources) {
            Toggle(OCRecordingStrings.mic, isOn: $model.selection.micEnabled)
            if model.selection.micEnabled {
                if model.microphones.isEmpty {
                    Text(OCRecordingStrings.micNone).foregroundStyle(.secondary)
                } else {
                    Picker(OCRecordingStrings.mic, selection: $model.selection.micUID) {
                        ForEach(model.microphones, id: \.uid) { mic in
                            Text(mic.displayName).tag(mic.uid as String?)
                        }
                    }
                    Toggle(OCRecordingStrings.micMono, isOn: $model.selection.micMono)
                }
            }
            Toggle(OCRecordingStrings.systemAudio, isOn: $model.selection.systemAudioEnabled)
                .disabled(model.selection.gifFlavor)
            Toggle(OCRecordingStrings.camera, isOn: $model.selection.cameraEnabled)
            if model.selection.cameraEnabled {
                if model.cameras.isEmpty {
                    Text(OCRecordingStrings.cameraNone).foregroundStyle(.secondary)
                } else {
                    Picker(OCRecordingStrings.camera, selection: $model.selection.cameraUID) {
                        ForEach(model.cameras, id: \.uid) { camera in
                            Text(camera.displayName).tag(camera.uid as String?)
                        }
                    }
                    Picker(OCRecordingStrings.cameraShape, selection: $model.selection.cameraShape) {
                        Text(OCRecordingStrings.shapeCircle).tag(CameraBubbleShape.circle)
                        Text(OCRecordingStrings.shapeSquare).tag(CameraBubbleShape.square)
                        Text(OCRecordingStrings.shapeRectangle).tag(CameraBubbleShape.rectangle)
                    }
                    Picker(OCRecordingStrings.cameraPosition, selection: $model.selection.cameraPosition) {
                        Text(OCRecordingStrings.positionTopLeft).tag(RecordingBubblePosition.topLeft)
                        Text(OCRecordingStrings.positionTopRight).tag(RecordingBubblePosition.topRight)
                        Text(OCRecordingStrings.positionBottomLeft).tag(RecordingBubblePosition.bottomLeft)
                        Text(OCRecordingStrings.positionBottomRight).tag(RecordingBubblePosition.bottomRight)
                    }
                    Toggle(OCRecordingStrings.cameraMirror, isOn: $model.selection.cameraMirrored)
                }
            }
        }
    }

    private var overlaysSection: some View {
        Section(OCRecordingStrings.overlays) {
            Toggle(OCRecordingStrings.cursor, isOn: cursorShown)
            Toggle(OCRecordingStrings.clicks, isOn: $model.selection.clickEnabled)
            Toggle(OCRecordingStrings.keys, isOn: $model.selection.keyDisplayEnabled)
            if model.selection.keyDisplayEnabled {
                Picker(OCRecordingStrings.keys, selection: $model.selection.keyDisplayMode) {
                    Text(OCRecordingStrings.keysModifiers).tag(KeyDisplayMode.modifiersOnly)
                    Text(OCRecordingStrings.keysAll).tag(KeyDisplayMode.allKeys)
                }
                .labelsHidden()
                Picker(OCRecordingStrings.keysTheme, selection: $model.selection.keyDisplayTheme) {
                    Text(OCRecordingStrings.themeDark).tag(KeyDisplayTheme.dark)
                    Text(OCRecordingStrings.themeLight).tag(KeyDisplayTheme.light)
                }
            }
        }
    }

    private var environmentSection: some View {
        Section(OCRecordingStrings.environment) {
            Stepper(
                value: $model.selection.countdownSeconds, in: 0...10,
                label: {
                    Text(
                        "\(OCRecordingStrings.countdown) · \(secondsLabel(model.selection.countdownSeconds))")
                })
            Picker(OCRecordingStrings.hudPosition, selection: $model.selection.hudPosition) {
                Text(OCRecordingStrings.positionTopLeft).tag(RecordingHUDPosition.topLeft)
                Text(OCRecordingStrings.positionTopRight).tag(RecordingHUDPosition.topRight)
                Text(OCRecordingStrings.positionBottomLeft).tag(RecordingHUDPosition.bottomLeft)
                Text(OCRecordingStrings.positionBottomRight).tag(RecordingHUDPosition.bottomRight)
            }
            Toggle(OCRecordingStrings.preventSleep, isOn: $model.selection.preventDisplaySleep)
            Toggle(OCRecordingStrings.disableDimming, isOn: $model.selection.disableDimming)
            Toggle(OCRecordingStrings.excludeDesktop, isOn: $model.selection.excludeDesktopIcons)
            LabeledContent(OCRecordingStrings.focusShortcut) {
                TextField(
                    OCRecordingStrings.focusPlaceholder,
                    text: optionalText($model.selection.focusShortcutName))
            }
            if model.selection.focusShortcutName != nil {
                LabeledContent(OCRecordingStrings.focusExit) {
                    TextField(
                        OCRecordingStrings.focusExitPlaceholder,
                        text: optionalText($model.selection.focusExitShortcutName))
                }
            }
        }
    }

    private var warningsSection: some View {
        let warnings = model.warnings
        return Group {
            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
                    Text(OCRecordingStrings.warningsTitle)
                        .font(OCDesignTokens.Font.headline)
                    ForEach(warnings.indices, id: \.self) { index in
                        let warning = warnings[index]
                        Label {
                            Text(warningText(warning))
                                .font(OCDesignTokens.Font.caption)
                        } icon: {
                            Image(
                                systemName: warning.severity == .blocking
                                    ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(
                                warning.severity == .blocking
                                    ? OCDesignTokens.Color.errorRed
                                    : OCDesignTokens.Color.warningOrange)
                        }
                    }
                }
            }
        }
    }
}

/// Bindings and formatting for the setup surface.
extension RecordingSetupView {
    // MARK: - Bindings

    private enum TargetKind: Hashable {
        case area
        case window
        case display
    }

    private var targetKind: Binding<TargetKind> {
        Binding(
            get: {
                switch model.selection.target {
                case .area: return .area
                case .window: return .window
                case .display: return .display
                }
            },
            set: { kind in
                switch kind {
                case .area:
                    model.selection.target = .area
                case .window:
                    if case .window = model.selection.target {
                        break
                    }
                    model.selection.target = .window(windowID: nil, title: nil)
                case .display:
                    if case .display = model.selection.target {
                        break
                    }
                    model.selection.target = .display(index: 0, name: displayNames.first)
                }
            })
    }

    private var displayIndex: Binding<Int> {
        Binding(
            get: {
                if case .display(let index, _) = model.selection.target {
                    return index
                }
                return 0
            },
            set: { index in
                let name = displayNames.indices.contains(index) ? displayNames[index] : nil
                model.selection.target = .display(index: index, name: name)
            })
    }

    private var cursorShown: Binding<Bool> {
        Binding(
            get: { model.selection.cursorMode == .show },
            set: { model.selection.cursorMode = $0 ? .show : .hide })
    }

    private func optionalText(_ value: Binding<String?>) -> Binding<String> {
        Binding(
            get: { value.wrappedValue ?? "" },
            set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    // MARK: - Formatting

    private func secondsLabel(_ seconds: Int) -> String {
        String(format: OCRecordingStrings.seconds, seconds)
    }

    private func presetName(_ preset: RecordingQualityPreset) -> String {
        switch preset {
        case .balanced1080p30: return OCRecordingStrings.presetBalanced
        case .smooth1080p60: return OCRecordingStrings.presetSmooth
        case .crisp4k30: return OCRecordingStrings.presetCrisp
        }
    }

    private func codecName(_ codec: RecordingVideoCodec) -> String {
        switch codec {
        case .h264: return OCRecordingStrings.codecH264
        case .hevc: return OCRecordingStrings.codecHEVC
        }
    }

    private func warningText(_ warning: RecordingSetupWarning) -> String {
        permissionWarningText(warning.kind)
            ?? deviceWarningText(warning.kind)
            ?? capabilityWarningText(warning.kind)
            ?? advisoryWarningText(warning.kind)
            ?? ""
    }

    private func permissionWarningText(_ kind: RecordingSetupWarning.Kind) -> String? {
        switch kind {
        case .screenPermissionDenied:
            return OCRecordingStrings.warnScreenDenied
        case .screenPermissionNeeded:
            return OCRecordingStrings.warnScreenNeeded
        case .micPermissionDenied:
            return OCRecordingStrings.warnMicDenied
        case .cameraPermissionDenied:
            return OCRecordingStrings.warnCameraDenied
        case .inputMonitoringDenied:
            return OCRecordingStrings.warnInputMonitoring
        default:
            return nil
        }
    }

    private func deviceWarningText(_ kind: RecordingSetupWarning.Kind) -> String? {
        switch kind {
        case .micDeviceFallback(let name):
            return String(format: OCRecordingStrings.warnMicFallback, name)
        case .cameraDeviceFallback(let name):
            return String(format: OCRecordingStrings.warnCameraFallback, name)
        default:
            return nil
        }
    }

    private func capabilityWarningText(_ kind: RecordingSetupWarning.Kind) -> String? {
        switch kind {
        case .presetUnsupported(let fallback):
            if let fallback {
                return String(format: OCRecordingStrings.warnPresetFallback, presetName(fallback))
            }
            return OCRecordingStrings.warnPresetNone
        case .codecUnsupported(let fallback):
            if let fallback {
                return String(
                    format: OCRecordingStrings.warnCodecFallback,
                    codecName(model.selection.codec), codecName(fallback))
            }
            return OCRecordingStrings.warnCodecNone
        default:
            return nil
        }
    }

    private func advisoryWarningText(_ kind: RecordingSetupWarning.Kind) -> String? {
        switch kind {
        case .gifDropsAudio:
            return OCRecordingStrings.warnGIFAudio
        case .fullKeysPassword:
            return OCRecordingStrings.warnFullKeys
        case .focusStaysOn:
            return OCRecordingStrings.warnFocusStaysOn
        case .storageLow:
            return OCRecordingStrings.warnStorageLow
        default:
            return nil
        }
    }
}

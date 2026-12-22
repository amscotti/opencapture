import AppKit
import OCDesign
import OCSettings
import SwiftUI

/// Screenshots preferences pane: format, quality, cursor, Retina, color,
/// freeze, saving, naming, after-capture rules, and window framing.
/// Every control applies instantly.
public struct ScreenshotsPaneView: View {
    @Bindable private var model: SettingsViewModel
    @Environment(\.self) private var environment

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Picker(OCUIStrings.imageFormat, selection: formatBinding) {
                    ForEach(ExportImageFormat.availableFormats, id: \.self) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .help(OCUIStrings.imageFormatHelp)
                LabeledContent(OCUIStrings.jpegQuality) {
                    HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                        Slider(value: jpegBinding, in: 0.1...1, step: 0.05)
                            .labelsHidden()
                            .accessibilityLabel(OCUIStrings.jpegQuality)
                        Text("\(Int((model.snapshot.jpegQuality * 100).rounded()))%")
                            .font(OCDesignTokens.Font.readout)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
                LabeledContent(OCUIStrings.heicQuality) {
                    HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                        Slider(value: heicBinding, in: 0.1...1, step: 0.05)
                            .labelsHidden()
                            .accessibilityLabel(OCUIStrings.heicQuality)
                        Text("\(Int((model.snapshot.heicQuality * 100).rounded()))%")
                            .font(OCDesignTokens.Font.readout)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }
            Section {
                Toggle(OCUIStrings.includeCursor, isOn: cursorBinding)
                Picker(OCUIStrings.retinaCaptures, selection: retinaBinding) {
                    Text(OCUIStrings.retinaNative).tag(ScreenshotRetinaMode.native)
                    Text(OCUIStrings.retinaScaled).tag(ScreenshotRetinaMode.scaled1x)
                }
                Toggle(OCUIStrings.retinaSuffix2x, isOn: suffixBinding)
                Picker(OCUIStrings.colorChoice, selection: colorBinding) {
                    Text(OCUIStrings.colorPreserve).tag(ScreenshotColorPolicy.preserve)
                    Text(OCUIStrings.colorSRGB).tag(ScreenshotColorPolicy.convertToSRGB)
                }
                Toggle(OCUIStrings.cropNotch, isOn: notchBinding)
                Toggle(OCUIStrings.freezeScreen, isOn: freezeBinding)
                    .help(OCUIStrings.freezeScreenHelp)
                LabeledContent(OCUIStrings.dimOverlay) {
                    HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                        Slider(
                            value: dimBinding,
                            in: OCDesignTokens.Color.overlayDimOpacityMin...OCDesignTokens.Color.overlayDimOpacityMax,
                            step: 0.05
                        )
                        .labelsHidden()
                        .accessibilityLabel(OCUIStrings.dimOverlay)
                        Text("\(Int((model.snapshot.overlayDimOpacity * 100).rounded()))%")
                            .font(OCDesignTokens.Font.readout)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }
            Section(OCUIStrings.saveSection) {
                HStack {
                    Text(saveFolderLabel)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(OCUIStrings.chooseFolder) {
                        model.chooseSaveFolder()
                    }
                    if model.snapshot.saveFolderPath != nil {
                        Button(OCUIStrings.useDesktop) {
                            Task {
                                await model.useDefaultSaveFolder()
                            }
                        }
                    }
                }
                Toggle(OCUIStrings.subfolders, isOn: subfoldersBinding)
            }
            Section(OCUIStrings.namingSection) {
                TextField(OCUIStrings.namingTemplate, text: templateBinding)
                    .help(OCUIStrings.namingTemplateHelp)
                Text(OCUIStrings.namingTemplateHelp)
                    .font(OCDesignTokens.Font.caption)
                    .foregroundStyle(.secondary)
                TextField(OCUIStrings.customNamingText, text: customTextBinding)
                HStack {
                    Stepper(
                        "\(OCUIStrings.counterStart): \(model.snapshot.counterStart)",
                        value: counterStartBinding, in: 1...9999)
                    Spacer()
                    Button(OCUIStrings.resetCounter) {
                        Task {
                            await model.resetCounter()
                        }
                    }
                }
                Toggle(OCUIStrings.askForName, isOn: askBinding)
            }
            Section(OCUIStrings.afterCaptureSection) {
                Toggle(OCUIStrings.autoSave, isOn: autoSaveBinding)
                Toggle(OCUIStrings.autoCopy, isOn: autoCopyBinding)
                Toggle(OCUIStrings.autoPin, isOn: autoPinBinding)
                Toggle(OCUIStrings.autoOpenEditor, isOn: autoOpenEditorBinding)
                if !model.snapshot.afterCapture.issues().isEmpty {
                    Text(OCUIStrings.afterCaptureReservedNote)
                        .font(OCDesignTokens.Font.caption)
                        .foregroundStyle(.secondary)
                }
            }
            AdvancedCaptureSections(model: model)
            CapturePresetsSection(model: model)
            Section(OCUIStrings.windowSection) {
                Toggle(OCUIStrings.windowShadow, isOn: shadowBinding)
                Picker(OCUIStrings.windowBackground, selection: backgroundKindBinding) {
                    Text(OCUIStrings.backgroundTransparent).tag(WindowBackgroundKind.transparent)
                    Text(OCUIStrings.backgroundColor).tag(WindowBackgroundKind.color)
                    Text(OCUIStrings.backgroundWallpaper).tag(WindowBackgroundKind.wallpaper)
                    Text(OCUIStrings.backgroundCustom).tag(WindowBackgroundKind.custom)
                }
                if backgroundKind == .color {
                    ColorPicker(OCUIStrings.backgroundColor, selection: backgroundColorBinding)
                }
                if backgroundKind == .custom {
                    Button(OCUIStrings.backgroundCustom) {
                        model.chooseCustomBackground()
                    }
                }
                LabeledContent(OCUIStrings.framingPadding) {
                    HStack(spacing: OCDesignTokens.Geometry.paddingS) {
                        Slider(value: paddingBinding, in: 0...160, step: 1)
                            .labelsHidden()
                            .accessibilityLabel(OCUIStrings.framingPadding)
                        Text(OCUIStrings.points(model.snapshot.windowFraming.padding))
                            .font(OCDesignTokens.Font.readout)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 42, alignment: .trailing)
                    }
                }
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.screenshots)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.screenshotsTitle)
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

    private var formatBinding: Binding<ExportImageFormat> {
        setting(\.imageFormat) { $0.imageFormat = $1 }
    }

    private var jpegBinding: Binding<Double> {
        setting(\.jpegQuality) { $0.jpegQuality = $1 }
    }

    private var heicBinding: Binding<Double> {
        setting(\.heicQuality) { $0.heicQuality = $1 }
    }

    private var cursorBinding: Binding<Bool> {
        setting(\.includeCursor) { $0.includeCursor = $1 }
    }

    private var retinaBinding: Binding<ScreenshotRetinaMode> {
        setting(\.retinaMode) { $0.retinaMode = $1 }
    }

    private var suffixBinding: Binding<Bool> {
        setting(\.retinaSuffix2x) { $0.retinaSuffix2x = $1 }
    }

    private var colorBinding: Binding<ScreenshotColorPolicy> {
        setting(\.colorPolicy) { $0.colorPolicy = $1 }
    }

    private var notchBinding: Binding<Bool> {
        setting(\.cropNotchOnFullscreen) { $0.cropNotchOnFullscreen = $1 }
    }

    private var freezeBinding: Binding<Bool> {
        setting(\.freezeScreen) { $0.freezeScreen = $1 }
    }

    private var dimBinding: Binding<Double> {
        setting(\.overlayDimOpacity) { $0.overlayDimOpacity = $1 }
    }

    private var subfoldersBinding: Binding<Bool> {
        setting(\.organizeIntoSubfolders) { $0.organizeIntoSubfolders = $1 }
    }

    private var templateBinding: Binding<String> {
        setting(\.namingTemplate) { $0.namingTemplate = $1 }
    }

    private var customTextBinding: Binding<String> {
        setting(\.customNamingText) { $0.customNamingText = $1 }
    }

    private var counterStartBinding: Binding<Int> {
        setting(\.counterStart) { $0.counterStart = $1 }
    }

    private var askBinding: Binding<Bool> {
        setting(\.askForNameAfterCapture) { $0.askForNameAfterCapture = $1 }
    }

    private var autoSaveBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.afterCapture.autoSave },
            set: { value in Task { await model.update { $0.afterCapture.autoSave = value } } })
    }

    private var autoCopyBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.afterCapture.autoCopyImage },
            set: { value in Task { await model.update { $0.afterCapture.autoCopyImage = value } } })
    }

    private var autoPinBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.afterCapture.autoPin },
            set: { value in Task { await model.update { $0.afterCapture.autoPin = value } } })
    }

    private var autoOpenEditorBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.afterCapture.openInEditor },
            set: { value in Task { await model.update { $0.afterCapture.openInEditor = value } } })
    }

    private var shadowBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.windowFraming.includeShadow },
            set: { value in Task { await model.update { $0.windowFraming.includeShadow = value } } })
    }

    private var paddingBinding: Binding<Double> {
        Binding(
            get: { model.snapshot.windowFraming.padding },
            set: { value in Task { await model.update { $0.windowFraming.padding = value } } })
    }

    private var saveFolderLabel: String {
        model.snapshot.saveFolderPath ?? OCUIStrings.useDesktop
    }

    private enum WindowBackgroundKind: Hashable {
        case transparent
        case color
        case wallpaper
        case custom
    }

    private var backgroundKind: WindowBackgroundKind {
        switch model.snapshot.windowFraming.background {
        case .transparent: return .transparent
        case .color: return .color
        case .wallpaper: return .wallpaper
        case .customImage: return .custom
        }
    }

}

/// Window-framing bindings live in an extension so the pane body stays
/// under the body-length rule.
extension ScreenshotsPaneView {
    private var backgroundKindBinding: Binding<WindowBackgroundKind> {
        Binding(
            get: { backgroundKind },
            set: { kind in
                Task {
                    await model.update {
                        switch kind {
                        case .transparent:
                            $0.windowFraming.background = .transparent
                        case .color:
                            $0.windowFraming.background = .color(red: 0.18, green: 0.42, blue: 1)
                        case .wallpaper:
                            $0.windowFraming.background = .wallpaper
                        case .custom:
                            break
                        }
                    }
                    if kind == .custom {
                        model.chooseCustomBackground()
                    }
                }
            })
    }

    private var backgroundColorBinding: Binding<Color> {
        let environment = environment
        return Binding(
            get: {
                if case .color(let red, let green, let blue) = model.snapshot.windowFraming.background {
                    return Color(red: red, green: green, blue: blue)
                }
                return Color.blue
            },
            set: { color in
                let resolved = color.resolve(in: environment)
                Task {
                    await model.update {
                        $0.windowFraming.background = .color(
                            red: Double(resolved.red),
                            green: Double(resolved.green),
                            blue: Double(resolved.blue))
                    }
                }
            })
    }
}

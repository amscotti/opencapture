import AppKit
import OCBackground
import OCCore
import OCDesign
import OCSettings
import SwiftUI

/// Background Tool panel (§3.4 section 5): design grid, spacing,
/// layout, style, and presets with a live canvas preview.
public struct BackgroundPanelView: View {
    @Bindable var model: EditorModel
    var presets: [BackgroundPresetRow]
    var onApplyPreset: (BackgroundPresetRow) -> Void
    var onCustomImage: () -> Void
    @State private var presetName = ""
    @State private var showingPresetSheet = false
    @State private var plainColor = Color.blue

    public init(
        model: EditorModel,
        presets: [BackgroundPresetRow] = [],
        onApplyPreset: @escaping (BackgroundPresetRow) -> Void = { _ in },
        onCustomImage: @escaping () -> Void = {}
    ) {
        self.model = model
        self.presets = presets
        self.onApplyPreset = onApplyPreset
        self.onCustomImage = onCustomImage
    }

    public var body: some View {
        Form {
            Section(EditorStrings.backgroundDesigns) {
                Button(EditorStrings.backgroundUseDefault) {
                    model.applyDefaultBackgroundDesign()
                }
                .help(EditorStrings.backgroundUseDefaultHelp)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: OCDesignTokens.Editor.backgroundSwatchWidth))]) {
                        ForEach(BackgroundLibrary.allDesigns, id: \.id) { design in
                            Button {
                                model.updateBackgroundStyle { $0.fill = .library(designID: design.id) }
                            } label: {
                                DesignSwatchView(design: design)
                            }
                            .buttonStyle(.plain)
                            .help(DesignTitles.title(for: design))
                            .accessibilityLabel(DesignTitles.title(for: design))
                        }
                    }
                }
                .frame(height: OCDesignTokens.Editor.backgroundGalleryHeight)
                ColorPicker(EditorStrings.backgroundPlainColor, selection: plainColorBinding, supportsOpacity: false)
                Button(EditorStrings.backgroundCustom) {
                    onCustomImage()
                }
                Button(EditorStrings.backgroundRemove, role: .destructive) {
                    model.removeBackground()
                }
                .disabled(model.backgroundStyle == nil)
            }
            Section(EditorStrings.backgroundSpacing) {
                VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
                    HStack {
                        Text(EditorStrings.backgroundPadding)
                        Spacer()
                        TextField(
                            EditorStrings.backgroundPadding,
                            value: paddingBinding(coalesce: false),
                            format: .number.precision(.fractionLength(0))
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: OCDesignTokens.Editor.numericFieldWidth)
                    }
                    Slider(
                        value: paddingBinding(coalesce: true), in: 0...320, step: 1,
                        label: { Text(EditorStrings.backgroundPadding) },
                        onEditingChanged: { model.gestureActive = $0 }
                    )
                    .labelsHidden()
                }
                Button(EditorStrings.backgroundAutoBalance) {
                    model.autoBalanceBackground()
                }
            }
            Section(EditorStrings.backgroundLayout) {
                alignmentGrid
                Picker(EditorStrings.backgroundAspect, selection: aspectBinding) {
                    Text(EditorStrings.backgroundAspectContent).tag(BackgroundAspect.content)
                    Text("1:1").tag(BackgroundAspect.square)
                    Text("4:3").tag(BackgroundAspect.landscape4x3)
                    Text("3:4").tag(BackgroundAspect.portrait3x4)
                    Text("16:9").tag(BackgroundAspect.wide16x9)
                    Text("9:16").tag(BackgroundAspect.vertical9x16)
                    Text("5:4").tag(BackgroundAspect.ratio5x4)
                    Text("4:5").tag(BackgroundAspect.ratio4x5)
                }
            }
            Section(EditorStrings.backgroundStyle) {
                styleSlider(
                    title: EditorStrings.backgroundCorner, value: cornerBinding, range: 0...64, step: 1)
                styleSlider(
                    title: EditorStrings.backgroundShadow, value: shadowBinding, range: 0...80, step: 1)
                styleSlider(
                    title: EditorStrings.backgroundShadowOpacity, value: shadowOpacityBinding, range: 0...1)
            }
            Section(EditorStrings.backgroundPresets) {
                if effectivePresets.isEmpty {
                    Text(EditorStrings.backgroundPresetSave)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))]) {
                        ForEach(effectivePresets) { preset in
                            Button(preset.name) {
                                model.applyBackgroundPreset(preset)
                                if model.backgroundPresetRows.isEmpty {
                                    onApplyPreset(preset)
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                Button(EditorStrings.backgroundPresetSave) {
                    showingPresetSheet = true
                }
                .disabled(model.backgroundStyle == nil || isCustomImageBackground)
                if isCustomImageBackground {
                    Text(EditorStrings.backgroundPresetCustomImageDisabled)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, OCDesignTokens.Geometry.paddingM)
        .frame(width: OCDesignTokens.Editor.sidebarWidth)
        .onAppear { syncPlainColor() }
        .onChange(of: model.backgroundStyle) { _, _ in syncPlainColor() }
        .sheet(isPresented: $showingPresetSheet) {
            VStack(spacing: OCDesignTokens.Geometry.paddingM) {
                Text(EditorStrings.backgroundPresetSave)
                    .font(OCDesignTokens.Font.headline)
                TextField(EditorStrings.inspectorPresetName, text: $presetName)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button(EditorStrings.inspectorCancel) {
                        showingPresetSheet = false
                    }
                    .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(EditorStrings.inspectorSave) {
                        model.saveBackgroundPreset(name: presetName)
                        presetName = ""
                        showingPresetSheet = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(presetName.isEmpty)
                }
            }
            .padding(OCDesignTokens.Geometry.paddingL)
            .frame(width: 300)
        }
    }
}

extension BackgroundPanelView {
    private var effectivePresets: [BackgroundPresetRow] {
        model.backgroundPresetRows.isEmpty ? presets : model.backgroundPresetRows
    }

    private var isCustomImageBackground: Bool {
        if case .customImage = model.backgroundStyle?.fill {
            return true
        }
        return false
    }

    private func syncPlainColor() {
        if case .color(let red, let green, let blue, let alpha) = model.backgroundStyle?.fill {
            plainColor = Color(red: red, green: green, blue: blue, opacity: alpha)
        }
    }

    private var plainColorBinding: Binding<Color> {
        Binding(
            get: { plainColor },
            set: { value in
                plainColor = value
                guard let resolved = NSColor(value).usingColorSpace(.sRGB) else {
                    return
                }
                let coalesce = model.prepareColorCoalescing(key: "bg-color")
                model.updateBackgroundStyle(coalesceKey: coalesce) {
                    $0.fill = .color(
                        red: resolved.redComponent, green: resolved.greenComponent,
                        blue: resolved.blueComponent, alpha: 1)
                }
            })
    }

    private func styleSlider(
        title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            Text(title)
            Group {
                if let step {
                    Slider(
                        value: value, in: range, step: step, label: { Text(title) },
                        onEditingChanged: { model.gestureActive = $0 })
                } else {
                    Slider(
                        value: value, in: range, label: { Text(title) },
                        onEditingChanged: { model.gestureActive = $0 })
                }
            }
            .labelsHidden()
        }
    }

    private func paddingBinding(coalesce: Bool) -> Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.padding ?? OCBackground.BackgroundStyle().padding },
            set: { value in
                model.updateBackgroundStyle(
                    coalesceKey: (coalesce && model.gestureActive) ? "bg-padding" : nil
                ) { $0.padding = value }
            })
    }

    private var cornerBinding: Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.contentCornerRadius ?? 0 },
            set: { value in
                model.updateBackgroundStyle(coalesceKey: model.gestureActive ? "bg-corner" : nil) {
                    $0.contentCornerRadius = value
                }
            })
    }

    private var shadowBinding: Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.shadowRadius ?? 0 },
            set: { value in
                model.updateBackgroundStyle(coalesceKey: model.gestureActive ? "bg-shadow" : nil) {
                    $0.shadowRadius = value
                }
            })
    }

    private var shadowOpacityBinding: Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.shadowOpacity ?? 0 },
            set: { value in
                model.updateBackgroundStyle(
                    coalesceKey: model.gestureActive ? "bg-shadowOpacity" : nil
                ) { $0.shadowOpacity = value }
            })
    }

    private var aspectBinding: Binding<BackgroundAspect> {
        Binding(
            get: { model.backgroundStyle?.aspect ?? .content },
            set: { value in model.updateBackgroundStyle { $0.aspect = value } })
    }

    private var alignmentGrid: some View {
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            GridRow {
                alignmentButton(.topLeft)
                alignmentButton(.topCenter)
                alignmentButton(.topRight)
            }
            GridRow {
                alignmentButton(.middleLeft)
                alignmentButton(.center)
                alignmentButton(.middleRight)
            }
            GridRow {
                alignmentButton(.bottomLeft)
                alignmentButton(.bottomCenter)
                alignmentButton(.bottomRight)
            }
        }
    }

    private func alignmentButton(_ alignment: BackgroundAlignment) -> some View {
        let active = (model.backgroundStyle?.alignment ?? .center) == alignment
        return Button {
            model.updateBackgroundStyle { $0.alignment = alignment }
        } label: {
            RoundedRectangle(cornerRadius: 3)
                .fill(active ? OCDesignTokens.Color.accentPrimary : Color.secondary.opacity(0.3))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AlignmentTitles.title(for: alignment))
        .help(AlignmentTitles.title(for: alignment))
        // Selected state is never color alone (§3.7).
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

import OCBackground
import OCDesign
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
                ColorPicker(EditorStrings.backgroundPlainColor, selection: $plainColor)
                    .onChange(of: plainColor) { _, value in
                        if let components = value.cgColor?.components, components.count >= 3 {
                            model.updateBackgroundStyle {
                                $0.fill = .color(
                                    red: Double(components[0]), green: Double(components[1]),
                                    blue: Double(components[2]), alpha: 1)
                            }
                        }
                    }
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
                            value: paddingBinding,
                            format: .number.precision(.fractionLength(0))
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: OCDesignTokens.Editor.numericFieldWidth)
                    }
                    Slider(
                        value: paddingBinding, in: 0...320, step: 1,
                        label: { Text(EditorStrings.backgroundPadding) }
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
                styleSlider(title: EditorStrings.backgroundCorner, value: cornerBinding, range: 0...64, step: 1)
                styleSlider(title: EditorStrings.backgroundShadow, value: shadowBinding, range: 0...80, step: 1)
                styleSlider(title: EditorStrings.backgroundShadowOpacity, value: shadowOpacityBinding, range: 0...1)
            }
            Section(EditorStrings.backgroundPresets) {
                if presets.isEmpty {
                    Text(EditorStrings.backgroundPresetSave)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))]) {
                        ForEach(presets) { preset in
                            Button(preset.name) {
                                onApplyPreset(preset)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                Button(EditorStrings.backgroundPresetSave) {
                    showingPresetSheet = true
                }
                .disabled(model.backgroundStyle == nil)
            }
        }
        .formStyle(.grouped)
        .frame(width: OCDesignTokens.Editor.sidebarWidth)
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

    private func styleSlider(
        title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: OCDesignTokens.Geometry.paddingS) {
            Text(title)
            Group {
                if let step {
                    Slider(value: value, in: range, step: step, label: { Text(title) })
                } else {
                    Slider(value: value, in: range, label: { Text(title) })
                }
            }
            .labelsHidden()
        }
    }

    private var paddingBinding: Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.padding ?? OCBackground.BackgroundStyle().padding },
            set: { value in model.updateBackgroundStyle { $0.padding = value } })
    }

    private var cornerBinding: Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.contentCornerRadius ?? 0 },
            set: { value in model.updateBackgroundStyle { $0.contentCornerRadius = value } })
    }

    private var shadowBinding: Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.shadowRadius ?? 0 },
            set: { value in model.updateBackgroundStyle { $0.shadowRadius = value } })
    }

    private var shadowOpacityBinding: Binding<Double> {
        Binding(
            get: { model.backgroundStyle?.shadowOpacity ?? 0 },
            set: { value in model.updateBackgroundStyle { $0.shadowOpacity = value } })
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

/// One saved background preset row for the chips UI.
public struct BackgroundPresetRow: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var style: OCBackground.BackgroundStyle

    public init(id: String, name: String, style: OCBackground.BackgroundStyle) {
        self.id = id
        self.name = name
        self.style = style
    }
}

/// Live-rendered design swatch. Small canvases render on demand and the
/// grid reuses the one background renderer, so swatches match output.
private struct DesignSwatchView: View {
    var design: BackgroundDesign

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .fill(swatchFill)
                .frame(
                    width: OCDesignTokens.Editor.backgroundSwatchWidth,
                    height: OCDesignTokens.Editor.backgroundSwatchHeight)
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .strokeBorder(Color.secondary.opacity(0.4))
                .frame(
                    width: OCDesignTokens.Editor.backgroundSwatchWidth,
                    height: OCDesignTokens.Editor.backgroundSwatchHeight)
        }
    }

    private var swatchFill: some ShapeStyle {
        switch design.spec {
        case .solid(let red, let green, let blue):
            return AnyShapeStyle(Color(red: red, green: green, blue: blue))
        case .linear(let stops, _):
            return AnyShapeStyle(
                LinearGradient(
                    colors: stops.map { Color(red: $0.color.red, green: $0.color.green, blue: $0.color.blue) },
                    startPoint: .topLeading, endPoint: .bottomTrailing))
        case .radial(let stops, _, _):
            return AnyShapeStyle(
                RadialGradient(
                    colors: stops.map { Color(red: $0.color.red, green: $0.color.green, blue: $0.color.blue) },
                    center: .center, startRadius: 2, endRadius: 40))
        case .waves(let base, let crest, _, _, _):
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color(red: base.red, green: base.green, blue: base.blue),
                        Color(red: crest.red, green: crest.green, blue: crest.blue),
                    ],
                    startPoint: .top, endPoint: .bottom))
        case .mesh(let corners):
            let colors = corners.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
            return AnyShapeStyle(
                LinearGradient(
                    colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}

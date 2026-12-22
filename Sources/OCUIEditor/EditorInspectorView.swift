import OCAnnotation
import OCDesign
import OCSettings
import SwiftUI

/// Right inspector: style controls follow the active tool and the
/// selection. Honest labels distinguish visual obscure effects from
/// opaque-fill redaction.
public struct EditorInspectorView: View {
    @Bindable var model: EditorModel
    @State private var presetName = ""
    @State private var showingPresetSheet = false
    @State private var appliedPresetID: String?

    public init(model: EditorModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section(EditorStrings.inspectorColor) {
                HStack {
                    ColorPicker(
                        EditorStrings.inspectorColor,
                        selection: strokeBinding,
                        supportsOpacity: false)
                    Button {
                        model.addCurrentColorToPalette()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(EditorStrings.paletteAddCurrent)
                }
                paletteGrid
            }
            toolSection
            arrangeSection
            Section {
                Button(EditorStrings.inspectorSavePreset) {
                    showingPresetSheet = true
                }
                if !model.stylePresetRows.isEmpty {
                    Picker(EditorStrings.inspectorApplyPreset, selection: applyPresetBinding) {
                        Text(EditorStrings.inspectorApplyPreset).tag(nil as String?)
                        ForEach(model.stylePresetRows) { row in
                            Text(row.name).tag(row.id as String?)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: OCDesignTokens.Editor.sidebarWidth)
        .sheet(isPresented: $showingPresetSheet) {
            presetSheet
        }
    }

    private var styles: EditorInspectorBindings { EditorInspectorBindings(model: model) }
    private var strokeBinding: Binding<Color> { styles.color }

    private var paletteGrid: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: OCDesignTokens.Geometry.paddingS),
                count: OCDesignTokens.Editor.paletteColumns),
            spacing: OCDesignTokens.Geometry.paddingS
        ) {
            ForEach(model.palette.indices, id: \.self) { index in
                let stored = model.palette[index]
                Button {
                    model.restyleSelection(
                        color: AnnotationColor(
                            red: stored.red, green: stored.green,
                            blue: stored.blue, alpha: stored.alpha))
                } label: {
                    RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                        .fill(
                            Color(
                                red: stored.red, green: stored.green,
                                blue: stored.blue, opacity: stored.alpha)
                        )
                        .frame(
                            width: 30,
                            height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    String(format: EditorStrings.inspectorSwatch, String(index + 1))
                )
                .help(String(format: EditorStrings.inspectorSwatch, String(index + 1)))
            }
        }
    }

    @ViewBuilder
    private var toolSection: some View {
        switch model.inspectedTool {
        case .arrow:
            Section(EditorStrings.inspectorStyle) {
                Picker(EditorStrings.inspectorStyle, selection: styles.arrowStyle) {
                    ForEach(ArrowStyleID.allCases, id: \.self) { style in
                        Text(ArrowStyleTitles.title(for: style)).tag(style)
                    }
                }
                Picker(EditorStrings.arrowDirection, selection: styles.arrowHead) {
                    ForEach(ArrowHead.allCases, id: \.self) { head in
                        Text(EditorInspectorBindings.title(for: head)).tag(head)
                    }
                }
                inspectorSliderRow(
                    title: EditorStrings.inspectorStrokeWidth,
                    value: roundedBinding(styles.strokeWidth),
                    range: 1...24,
                    valueText: "\(Int(styles.strokeWidth.wrappedValue.rounded())) pt")
                inspectorSliderRow(
                    title: EditorStrings.inspectorCurve,
                    value: styles.curve,
                    range: -1...1,
                    valueText: String(format: "%.2f", styles.curve.wrappedValue)
                )
                .disabled(styles.arrowStyle.wrappedValue != .curved || model.selection.isEmpty)
            }
        case .line, .rectangle, .filledRectangle, .ellipse, .pencil:
            Section(EditorStrings.inspectorStyle) {
                inspectorSliderRow(
                    title: EditorStrings.inspectorStrokeWidth,
                    value: roundedBinding(styles.strokeWidth),
                    range: 1...24,
                    valueText: "\(Int(styles.strokeWidth.wrappedValue.rounded())) pt")
            }
        case .text:
            Section(EditorStrings.inspectorStyle) {
                Picker(EditorStrings.inspectorStyle, selection: styles.textStyle) {
                    ForEach(TextStyleID.allCases, id: \.self) { style in
                        Text(TextStyleTitles.title(for: style)).tag(style)
                    }
                }
                inspectorSliderRow(
                    title: EditorStrings.inspectorFontSize,
                    value: roundedBinding(styles.fontSize),
                    range: 8...200,
                    valueText: "\(Int(styles.fontSize.wrappedValue.rounded())) pt")
            }
        case .counter:
            Section(EditorStrings.inspectorStyle) {
                Picker(EditorStrings.inspectorStyle, selection: styles.counterStyle) {
                    ForEach(CounterStyleID.allCases, id: \.self) { style in
                        Text(CounterStyleTitles.title(for: style)).tag(style)
                    }
                }
                inspectorSliderRow(
                    title: EditorStrings.inspectorFontSize,
                    value: roundedBinding(styles.fontSize),
                    range: 10...96,
                    valueText: "\(Int(styles.fontSize.wrappedValue.rounded())) pt")
                CounterNumberRow(model: model)
            }
        case .spotlight:
            Section(EditorStrings.inspectorStyle) {
                inspectorSliderRow(
                    title: EditorStrings.inspectorDim,
                    value: styles.spotlightDim,
                    range: 0.1...0.9,
                    valueText: "\(Int((styles.spotlightDim.wrappedValue * 100).rounded()))%")
            }
        case .pixelate, .blur:
            Section(EditorStrings.inspectorStyle) {
                inspectorSliderRow(
                    title: EditorStrings.inspectorIntensity,
                    value: roundedBinding(styles.intensity),
                    range: 2...64,
                    valueText: "\(Int(styles.intensity.wrappedValue.rounded()))")
                Text(EditorStrings.obscureHonestyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .opaqueFill:
            Section(EditorStrings.inspectorStyle) {
                Text(EditorStrings.redactHonestyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .select, .highlighter, .crop:
            if case .image = model.inspectedObject {
                Section(EditorStrings.inspectorStyle) {
                    inspectorSliderRow(
                        title: EditorStrings.inspectorCorner,
                        value: roundedBinding(styles.imageCornerRadius),
                        range: 0...120,
                        valueText: "\(Int(styles.imageCornerRadius.wrappedValue.rounded())) pt")
                    inspectorSliderRow(
                        title: EditorStrings.inspectorOpacity,
                        value: styles.imageOpacity,
                        range: 0.05...1,
                        valueText: "\(Int((styles.imageOpacity.wrappedValue * 100).rounded()))%")
                    Toggle(EditorStrings.inspectorLockAspectRatio, isOn: styles.imageLockAspectRatio)
                }
            } else {
                EmptyView()
            }
        }
    }

    private func inspectorSliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        valueText: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(OCDesignTokens.Font.caption)
                Spacer()
                Text(valueText)
                    .font(OCDesignTokens.Font.readout)
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, onEditingChanged: { model.gestureActive = $0 })
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel(title)
        }
    }

    private func roundedBinding(_ binding: Binding<Double>) -> Binding<Double> {
        Binding(
            get: { binding.wrappedValue },
            set: { binding.wrappedValue = $0.rounded() })
    }

    private var arrangeSection: some View {
        Section(EditorStrings.inspectorArrange) {
            let disabled = model.selection.isEmpty
            Grid(horizontalSpacing: OCDesignTokens.Geometry.paddingS, verticalSpacing: OCDesignTokens.Geometry.paddingS)
            {
                GridRow {
                    arrangeButton(EditorStrings.inspectorBringFront, disabled: disabled) {
                        model.moveSelectionZ(.front)
                    }
                    arrangeButton(EditorStrings.inspectorSendBack, disabled: disabled) {
                        model.moveSelectionZ(.back)
                    }
                }
                GridRow {
                    arrangeButton(EditorStrings.inspectorForward, disabled: disabled) {
                        model.moveSelectionZ(.forward)
                    }
                    arrangeButton(EditorStrings.inspectorBackward, disabled: disabled) {
                        model.moveSelectionZ(.backward)
                    }
                }
            }
            .disabled(disabled)
        }
    }

    private func arrangeButton(
        _ title: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(OCDesignTokens.Font.caption.weight(.medium))
                .foregroundStyle(disabled ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(.primary)
        .accessibilityLabel(title)
        .help(title)
    }

    /// Applies the picked preset, then resets to the prompt row so the
    /// same preset can be applied again later.
    private var applyPresetBinding: Binding<String?> {
        Binding(
            get: { appliedPresetID },
            set: { value in
                appliedPresetID = nil
                guard let id = value,
                    let row = model.stylePresetRows.first(where: { $0.id == id })
                else {
                    return
                }
                model.applyStylePreset(row)
            })
    }

    private var presetSheet: some View {
        VStack(spacing: OCDesignTokens.Geometry.paddingM) {
            Text(EditorStrings.inspectorSavePreset)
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
                    model.saveStylePreset(name: presetName)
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

/// Counter number editing: the selected counter's number when exactly
/// one counter is selected, otherwise the next placed number.
private struct CounterNumberRow: View {
    @Bindable var model: EditorModel

    var body: some View {
        if let id = singleCounterID,
            let object = model.document.object(id: id),
            case .counter(_, let payload) = object
        {
            Stepper(
                "\(EditorStrings.inspectorNumber): \(payload.number)",
                value: Binding(
                    get: { payload.number },
                    set: { model.setCounterNumber(id: id, number: $0) }),
                in: 1...9999)
        } else {
            Text("\(EditorStrings.inspectorNumber): \(model.document.nextCounterNumber)")
                .foregroundStyle(.secondary)
        }
    }

    private var singleCounterID: UUID? {
        guard model.selection.count == 1, let id = model.selection.first,
            let object = model.document.object(id: id), case .counter = object
        else {
            return nil
        }
        return id
    }
}

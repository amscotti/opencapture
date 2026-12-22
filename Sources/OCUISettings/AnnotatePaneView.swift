import OCDesign
import OCSettings
import SwiftUI

/// Annotate preferences pane: default tool, export behavior, palette,
/// highlighter, counter, and default styles. Every control applies
/// instantly; presets are managed in the editor.
public struct AnnotatePaneView: View {
    @Bindable private var model: SettingsViewModel
    @Environment(\.self) private var environment

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Picker(OCUIStrings.annotateDefaultTool, selection: toolBinding) {
                    ForEach(EditorToolID.allCases, id: \.self) { tool in
                        Text(EditorToolTitles.title(for: tool)).tag(tool)
                    }
                }
                Toggle(OCUIStrings.annotateCloseAfterExport, isOn: closeAfterExportBinding)
                Text(OCUIStrings.annotateCloseAfterExportHelp)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(OCUIStrings.annotateProjectRetention)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(OCUIStrings.annotatePaletteSection) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: OCDesignTokens.Geometry.paddingS)]) {
                    ForEach(model.snapshot.paletteColors.indices, id: \.self) { index in
                        let slotLabel = String(format: OCUIStrings.annotatePaletteSlot, String(index + 1))
                        ColorPicker(
                            slotLabel,
                            selection: paletteBinding(index: index),
                            supportsOpacity: true
                        )
                        .labelsHidden()
                        .accessibilityLabel(slotLabel)
                        .help(slotLabel)
                    }
                }
                Button(OCUIStrings.annotatePaletteReset) {
                    Task {
                        await model.update { $0.paletteColors = StoredColor.factoryPalette }
                    }
                }
            }
            Section(OCUIStrings.annotateHighlighterSection) {
                Toggle(OCUIStrings.annotateHighlighterSnap, isOn: snapBinding)
                Stepper(
                    String(
                        format: OCUIStrings.annotateBrushHeight,
                        String(Int(model.snapshot.highlighterBrushHeight))),
                    value: brushHeightBinding, in: 8...120, step: 2)
            }
            Section(OCUIStrings.annotateStylesSection) {
                Stepper(
                    String(
                        format: OCUIStrings.annotateCounterStart,
                        String(model.snapshot.counterStartNumber)),
                    value: counterStartBinding, in: 0...999)
                Picker(OCUIStrings.annotateDefaultArrow, selection: arrowStyleBinding) {
                    ForEach(EditorStyleOptions.arrows, id: \.self) { style in
                        Text(EditorStyleTitles.arrowTitle(for: style)).tag(style)
                    }
                }
                Picker(OCUIStrings.annotateDefaultText, selection: textStyleBinding) {
                    ForEach(EditorStyleOptions.texts, id: \.self) { style in
                        Text(EditorStyleTitles.textTitle(for: style)).tag(style)
                    }
                }
                Picker(OCUIStrings.annotateDefaultCounter, selection: counterStyleBinding) {
                    ForEach(EditorStyleOptions.counters, id: \.self) { style in
                        Text(EditorStyleTitles.counterTitle(for: style)).tag(style)
                    }
                }
            }
            Section {
                Button(OCUIStrings.resetPane) {
                    Task {
                        await model.resetPane(.annotate)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(OCUIStrings.annotateTitle)
        .frame(minWidth: 320)
    }

    private var toolBinding: Binding<EditorToolID> {
        Binding(
            get: { model.snapshot.defaultTool },
            set: { value in Task { await model.update { $0.defaultTool = value } } })
    }

    private var closeAfterExportBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.closeAfterExport },
            set: { value in Task { await model.update { $0.closeAfterExport = value } } })
    }

    private func paletteBinding(index: Int) -> Binding<Color> {
        let environment = environment
        return Binding(
            get: {
                let stored = model.snapshot.paletteColors[index]
                return Color(red: stored.red, green: stored.green, blue: stored.blue, opacity: stored.alpha)
            },
            set: { value in
                let resolved = value.resolve(in: environment)
                let stored = StoredColor(
                    red: Double(resolved.red), green: Double(resolved.green),
                    blue: Double(resolved.blue), alpha: Double(resolved.opacity))
                Task {
                    await model.update { $0.paletteColors[index] = stored }
                }
            })
    }

    private var snapBinding: Binding<Bool> {
        Binding(
            get: { model.snapshot.highlighterSnapEnabled },
            set: { value in Task { await model.update { $0.highlighterSnapEnabled = value } } })
    }

    private var brushHeightBinding: Binding<Double> {
        Binding(
            get: { model.snapshot.highlighterBrushHeight },
            set: { value in Task { await model.update { $0.highlighterBrushHeight = value } } })
    }

    private var counterStartBinding: Binding<Int> {
        Binding(
            get: { model.snapshot.counterStartNumber },
            set: { value in Task { await model.update { $0.counterStartNumber = value } } })
    }

    private var arrowStyleBinding: Binding<String> {
        Binding(
            get: { model.snapshot.defaultArrowStyle },
            set: { value in Task { await model.update { $0.defaultArrowStyle = value } } })
    }

    private var textStyleBinding: Binding<String> {
        Binding(
            get: { model.snapshot.defaultTextStyle },
            set: { value in Task { await model.update { $0.defaultTextStyle = value } } })
    }

    private var counterStyleBinding: Binding<String> {
        Binding(
            get: { model.snapshot.defaultCounterStyle },
            set: { value in Task { await model.update { $0.defaultCounterStyle = value } } })
    }
}

/// Display titles for editor tools. Unknown future tools fall back to
/// their raw ID so a tool addition never renders blank. Tests pin
/// coverage of every tool, so the table stays total.
public enum EditorToolTitles {
    public static func title(for tool: EditorToolID) -> String {
        titles[tool] ?? tool.rawValue
    }

    private static let titles: [EditorToolID: String] = [
        .select: OCUIStrings.toolSelect,
        .arrow: OCUIStrings.toolArrow,
        .line: OCUIStrings.toolLine,
        .rectangle: OCUIStrings.toolRectangle,
        .filledRectangle: OCUIStrings.toolFilledRectangle,
        .ellipse: OCUIStrings.toolEllipse,
        .pencil: OCUIStrings.toolPencil,
        .highlighter: OCUIStrings.toolHighlighter,
        .text: OCUIStrings.toolText,
        .counter: OCUIStrings.toolCounter,
        .spotlight: OCUIStrings.toolSpotlight,
        .pixelate: OCUIStrings.toolPixelate,
        .blur: OCUIStrings.toolBlur,
        .opaqueFill: OCUIStrings.toolOpaqueFill,
        .crop: OCUIStrings.toolCrop,
    ]
}

/// Style IDs the pickers may store. The annotation engine resolves
/// these to specs and falls back safely on unknown values.
public enum EditorStyleOptions {
    public static let arrows = ["straight", "doubleHeaded", "curved", "elbow"]
    public static let texts = ["title", "heading", "body", "caption", "quote", "code", "marker"]
    public static let counters = ["filledCircle", "ring", "roundedSquare"]
}

/// Localized display titles for the stored style IDs. Unknown stored
/// values fall back to the raw ID so a picker never renders blank.
/// Tests pin coverage of every option.
public enum EditorStyleTitles {
    public static func arrowTitle(for rawValue: String) -> String {
        switch rawValue {
        case "straight": return OCUIStrings.annotateStyleArrowStraight
        case "doubleHeaded": return OCUIStrings.annotateStyleArrowDoubleHeaded
        case "curved": return OCUIStrings.annotateStyleArrowCurved
        case "elbow": return OCUIStrings.annotateStyleArrowElbow
        default: return rawValue
        }
    }

    public static func textTitle(for rawValue: String) -> String {
        switch rawValue {
        case "title": return OCUIStrings.annotateStyleTextTitle
        case "heading": return OCUIStrings.annotateStyleTextHeading
        case "body": return OCUIStrings.annotateStyleTextBody
        case "caption": return OCUIStrings.annotateStyleTextCaption
        case "quote": return OCUIStrings.annotateStyleTextQuote
        case "code": return OCUIStrings.annotateStyleTextCode
        case "marker": return OCUIStrings.annotateStyleTextMarker
        default: return rawValue
        }
    }

    public static func counterTitle(for rawValue: String) -> String {
        switch rawValue {
        case "filledCircle": return OCUIStrings.annotateStyleCounterFilledCircle
        case "ring": return OCUIStrings.annotateStyleCounterRing
        case "roundedSquare": return OCUIStrings.annotateStyleCounterRoundedSquare
        default: return rawValue
        }
    }
}

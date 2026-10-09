import OCDesign
import OCSettings
import SwiftUI

/// Editor toolbar: grouped tool buttons with tooltips carrying
/// shortcuts, following the §3.4 editor chrome groups.
public struct EditorToolbarView: View {
    @Bindable var model: EditorModel
    var onBackground: () -> Void
    var onCombine: () -> Void
    var onResize: () -> Void
    @Binding var inspectorVisible: Bool
    @Binding var backgroundVisible: Bool

    public init(
        model: EditorModel,
        inspectorVisible: Binding<Bool>,
        backgroundVisible: Binding<Bool>,
        onBackground: @escaping () -> Void,
        onCombine: @escaping () -> Void,
        onResize: @escaping () -> Void
    ) {
        self.model = model
        self._inspectorVisible = inspectorVisible
        self._backgroundVisible = backgroundVisible
        self.onBackground = onBackground
        self.onCombine = onCombine
        self.onResize = onResize
    }

    public var body: some View {
        HStack(spacing: OCDesignTokens.Geometry.paddingS) {
            toolGroup(
                title: EditorStrings.groupAnnotate,
                tools: [
                    .select, .arrow, .line, .rectangle, .filledRectangle, .ellipse, .pencil, .highlighter, .text,
                    .counter, .spotlight,
                ])
            groupSeparator
            toolGroup(
                title: EditorStrings.groupObscure,
                tools: [.pixelate, .blur, .opaqueFill])
            groupSeparator
            transformGroup
            groupSeparator
            styleGroup
            Spacer()
            inspectorToggle
        }
        .padding(.horizontal, OCDesignTokens.Geometry.paddingM)
        .padding(.vertical, OCDesignTokens.Geometry.paddingS)
        .frame(height: OCDesignTokens.Editor.toolbarHeight)
    }

    private var groupSeparator: some View {
        Divider()
            .frame(height: OCDesignTokens.Editor.toolbarSeparatorHeight)
            .accessibilityHidden(true)
    }

    private func toolGroup(title: String, tools: [EditorToolID]) -> some View {
        VStack(spacing: OCDesignTokens.Editor.toolSpacing) {
            HStack(spacing: OCDesignTokens.Editor.toolSpacing) {
                ForEach(tools, id: \.self) { tool in
                    toolButton(tool)
                }
            }
            Text(title)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private func toolButton(_ tool: EditorToolID) -> some View {
        Button {
            if backgroundVisible {
                backgroundVisible = false
                inspectorVisible = true
            }
            if tool == .crop {
                model.beginCrop()
            } else {
                model.tool = tool
                model.eyedropperActive = false
            }
        } label: {
            Image(systemName: ToolIcons.name(for: tool))
                .font(OCDesignTokens.Font.editorTool)
                .frame(
                    width: OCDesignTokens.Geometry.hitTarget,
                    height: OCDesignTokens.Geometry.hitTarget)
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .fill(model.tool == tool ? OCDesignTokens.Color.accentMuted : Color.clear)
        )
        .foregroundStyle(model.tool == tool ? OCDesignTokens.Color.accentPrimary : Color.primary)
        .help("\(ToolTitles.title(for: tool)) (\(EditorShortcuts.key(for: tool)))")
        .accessibilityLabel(ToolTitles.title(for: tool))
        .accessibilityIdentifier("editor.toolbar.tool.\(tool.rawValue)")
        .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
        .editorLayoutRegion("editor.toolbar.tool.\(tool.rawValue)")
    }

    private var transformGroup: some View {
        VStack(spacing: OCDesignTokens.Editor.toolSpacing) {
            HStack(spacing: OCDesignTokens.Editor.toolSpacing) {
                transformButton(
                    "crop", title: EditorStrings.transformCrop,
                    help: "\(EditorStrings.transformCrop) (\(EditorShortcuts.key(for: .crop)))",
                    font: OCDesignTokens.Font.editorTool
                ) {
                    model.beginCrop()
                }
                transformButton("arrow.up.left.and.arrow.down.right", title: EditorStrings.transformResize) {
                    onResize()
                }
                transformButton("rotate.left", title: EditorStrings.transformRotateLeft) {
                    model.rotate(clockwise: false)
                }
                transformButton("rotate.right", title: EditorStrings.transformRotateRight) {
                    model.rotate(clockwise: true)
                }
                transformButton("arrow.left.and.right", title: EditorStrings.transformFlipH) {
                    model.flip(horizontal: true)
                }
                transformButton("arrow.up.and.down", title: EditorStrings.transformFlipV) {
                    model.flip(horizontal: false)
                }
            }
            Text(EditorStrings.groupTransform)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private func transformButton(
        _ symbol: String, title: String, help: String? = nil,
        font: SwiftUI.Font = OCDesignTokens.Font.editorAction, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(font)
                .frame(width: OCDesignTokens.Geometry.hitTarget, height: OCDesignTokens.Geometry.hitTarget)
        }
        .buttonStyle(.plain)
        .help(help ?? title)
        .accessibilityLabel(title)
    }

    private var styleGroup: some View {
        VStack(spacing: OCDesignTokens.Editor.toolSpacing) {
            HStack(spacing: OCDesignTokens.Editor.toolSpacing) {
                Button {
                    model.eyedropperActive.toggle()
                } label: {
                    Image(systemName: "eyedropper")
                        .font(OCDesignTokens.Font.editorTool)
                        .frame(
                            width: OCDesignTokens.Geometry.hitTarget,
                            height: OCDesignTokens.Geometry.hitTarget)
                }
                .buttonStyle(.plain)
                .background(
                    RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                        .fill(model.eyedropperActive ? OCDesignTokens.Color.accentMuted : Color.clear)
                )
                .help(EditorStrings.toolEyedropper)
                .accessibilityLabel(EditorStrings.toolEyedropper)
                // Selected state is never color alone (§3.7); matches
                // the tool buttons' trait.
                .accessibilityAddTraits(model.eyedropperActive ? .isSelected : [])
                Button {
                    onBackground()
                } label: {
                    Image(systemName: "photo")
                        .font(OCDesignTokens.Font.editorTool)
                        .frame(
                            width: OCDesignTokens.Geometry.hitTarget,
                            height: OCDesignTokens.Geometry.hitTarget)
                }
                .buttonStyle(.plain)
                .background(
                    RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                        .fill(backgroundVisible ? OCDesignTokens.Color.accentMuted : Color.clear)
                )
                .help(EditorStrings.toolBackground)
                .accessibilityLabel(EditorStrings.toolBackground)
                .accessibilityIdentifier("editor.toolbar.background")
                .accessibilityAddTraits(backgroundVisible ? .isSelected : [])
                .editorLayoutRegion("editor.toolbar.background")
                Button {
                    onCombine()
                } label: {
                    Image(systemName: "photo.on.rectangle")
                        .font(OCDesignTokens.Font.editorTool)
                        .frame(
                            width: OCDesignTokens.Geometry.hitTarget,
                            height: OCDesignTokens.Geometry.hitTarget)
                }
                .buttonStyle(.plain)
                .help(EditorStrings.toolCombine)
                .accessibilityLabel(EditorStrings.toolCombine)
            }
            Text(EditorStrings.groupStyle)
                .font(OCDesignTokens.Font.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var inspectorToggle: some View {
        Button {
            if backgroundVisible {
                backgroundVisible = false
                inspectorVisible = false
            } else {
                inspectorVisible.toggle()
            }
        } label: {
            Image(systemName: "sidebar.right")
                .font(OCDesignTokens.Font.editorAction)
                .frame(
                    width: OCDesignTokens.Geometry.hitTarget,
                    height: OCDesignTokens.Geometry.hitTarget)
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: OCDesignTokens.Geometry.radiusS)
                .fill(inspectorVisible || backgroundVisible ? OCDesignTokens.Color.accentMuted : Color.clear)
        )
        .foregroundStyle(
            inspectorVisible || backgroundVisible ? OCDesignTokens.Color.accentPrimary : Color.primary
        )
        .help(EditorStrings.inspectorStyle)
        .accessibilityLabel(EditorStrings.inspectorStyle)
        .accessibilityIdentifier("editor.toolbar.inspector")
        .accessibilityAddTraits(inspectorVisible || backgroundVisible ? .isSelected : [])
        .editorLayoutRegion("editor.toolbar.inspector")
    }
}

/// SF Symbols per tool. Custom glyphs only where Symbols lacks the
/// concept; all names here ship on the minimum OS.
enum ToolIcons {
    /// Tests pin coverage of every tool, so the table stays total.
    static let names: [EditorToolID: String] = [
        .select: "arrow.up.and.down.and.arrow.left.and.right",
        .arrow: "arrow.up.right",
        .line: "line.diagonal",
        .rectangle: "rectangle",
        .filledRectangle: "rectangle.fill",
        .ellipse: "oval",
        .pencil: "pencil.line",
        .highlighter: "highlighter",
        .text: "textformat",
        .counter: "number.circle",
        .spotlight: "light.max",
        .pixelate: "squareshape.dotted.split.2x2",
        .blur: "drop",
        .opaqueFill: "square.fill",
        .crop: "crop",
    ]

    static func name(for tool: EditorToolID) -> String {
        names[tool] ?? "questionmark.square"
    }
}

/// Display titles per tool, resolved from this module's catalog.
enum ToolTitles {
    /// Tests pin coverage of every tool, so the table stays total.
    static func title(for tool: EditorToolID) -> String {
        titles[tool] ?? tool.rawValue
    }

    private static let titles: [EditorToolID: String] = [
        .select: EditorStrings.toolSelect,
        .arrow: EditorStrings.toolArrow,
        .line: EditorStrings.toolLine,
        .rectangle: EditorStrings.toolRectangle,
        .filledRectangle: EditorStrings.toolFilledRectangle,
        .ellipse: EditorStrings.toolEllipse,
        .pencil: EditorStrings.toolPencil,
        .highlighter: EditorStrings.toolHighlighter,
        .text: EditorStrings.toolText,
        .counter: EditorStrings.toolCounter,
        .spotlight: EditorStrings.toolSpotlight,
        .pixelate: EditorStrings.toolPixelate,
        .blur: EditorStrings.toolBlur,
        .opaqueFill: EditorStrings.toolOpaqueFill,
        .crop: EditorStrings.toolCrop,
    ]
}

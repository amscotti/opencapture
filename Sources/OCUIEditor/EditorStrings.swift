import Foundation

/// Public access to this module's resource bundle (String Catalogs).
public enum OCUIEditorBundle {
    public static var bundle: Bundle {
        Bundle.module
    }
}

/// Localized editor strings. Views resolve through this table; tests
/// pin the key list against the shipped catalog.
public enum EditorStrings {
    public static func text(_ key: String) -> String {
        OCUIEditorBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    // MARK: - Toolbar groups

    public static var groupAnnotate: String { text("editor.group.annotate") }
    public static var groupObscure: String { text("editor.group.obscure") }
    public static var groupTransform: String { text("editor.group.transform") }
    public static var groupStyle: String { text("editor.group.style") }

    // MARK: - Tools (tooltips carry shortcuts)

    public static var toolSelect: String { text("editor.tool.select") }
    public static var toolArrow: String { text("editor.tool.arrow") }
    public static var toolLine: String { text("editor.tool.line") }
    public static var toolRectangle: String { text("editor.tool.rectangle") }
    public static var toolFilledRectangle: String { text("editor.tool.filledRectangle") }
    public static var toolEllipse: String { text("editor.tool.ellipse") }
    public static var toolPencil: String { text("editor.tool.pencil") }
    public static var toolHighlighter: String { text("editor.tool.highlighter") }
    public static var toolText: String { text("editor.tool.text") }
    public static var toolCounter: String { text("editor.tool.counter") }
    public static var toolSpotlight: String { text("editor.tool.spotlight") }
    public static var toolPixelate: String { text("editor.tool.pixelate") }
    public static var toolBlur: String { text("editor.tool.blur") }
    public static var toolOpaqueFill: String { text("editor.tool.opaqueFill") }
    public static var toolCrop: String { text("editor.tool.crop") }
    public static var toolEyedropper: String { text("editor.tool.eyedropper") }
    public static var toolBackground: String { text("editor.tool.background") }
    public static var toolCombine: String { text("editor.tool.combine") }

    // MARK: - Inspector

    public static var inspectorColor: String { text("editor.inspector.color") }
    public static var inspectorStrokeWidth: String { text("editor.inspector.strokeWidth") }
    public static var inspectorFontSize: String { text("editor.inspector.fontSize") }
    public static var inspectorIntensity: String { text("editor.inspector.intensity") }
    public static var inspectorDim: String { text("editor.inspector.dim") }
    public static var inspectorCorner: String { text("editor.inspector.corner") }
    public static var inspectorOpacity: String { text("editor.inspector.opacity") }
    public static var inspectorLockAspectRatio: String { text("editor.inspector.lockAspectRatio") }
    public static var inspectorStyle: String { text("editor.inspector.style") }
    public static var inspectorCurve: String { text("editor.inspector.curve") }
    public static var inspectorNumber: String { text("editor.inspector.number") }
    public static var inspectorArrange: String { text("editor.inspector.arrange") }
    public static var inspectorBringFront: String { text("editor.inspector.bringFront") }
    public static var inspectorSendBack: String { text("editor.inspector.sendBack") }
    public static var inspectorForward: String { text("editor.inspector.forward") }
    public static var inspectorBackward: String { text("editor.inspector.backward") }
    public static var inspectorSavePreset: String { text("editor.inspector.savePreset") }
    public static var inspectorApplyPreset: String { text("editor.inspector.applyPreset") }
    public static var inspectorPresetName: String { text("editor.inspector.presetName") }
    public static var inspectorSave: String { text("editor.inspector.save") }
    public static var inspectorCancel: String { text("editor.inspector.cancel") }
    public static var inspectorSwatch: String { text("editor.inspector.swatch") }
    public static var obscureHonestyNote: String { text("editor.inspector.obscureNote") }
    public static var redactHonestyNote: String { text("editor.inspector.redactNote") }

    // MARK: - Style titles (never raw IDs)

    public static var styleArrowStraight: String { text("editor.style.arrow.straight") }
    public static var styleArrowDoubleHeaded: String { text("editor.style.arrow.doubleHeaded") }
    public static var styleArrowCurved: String { text("editor.style.arrow.curved") }
    public static var styleArrowElbow: String { text("editor.style.arrow.elbow") }
    public static var styleTextTitle: String { text("editor.style.text.title") }
    public static var styleTextHeading: String { text("editor.style.text.heading") }
    public static var styleTextBody: String { text("editor.style.text.body") }
    public static var styleTextCaption: String { text("editor.style.text.caption") }
    public static var styleTextQuote: String { text("editor.style.text.quote") }
    public static var styleTextCode: String { text("editor.style.text.code") }
    public static var styleTextMarker: String { text("editor.style.text.marker") }
    public static var styleCounterFilledCircle: String { text("editor.style.counter.filledCircle") }
    public static var styleCounterRing: String { text("editor.style.counter.ring") }
    public static var styleCounterRoundedSquare: String { text("editor.style.counter.roundedSquare") }

    // MARK: - Canvas accessibility

    public static var canvasLabel: String { text("editor.canvas.label") }
    public static var canvasHint: String { text("editor.canvas.hint") }
    public static var canvasSummary: String { text("editor.canvas.summary") }
    public static var canvasSelected: String { text("editor.canvas.selected") }
    public static var canvasMultiSelected: String { text("editor.canvas.multiSelected") }
    public static var canvasSelectionCleared: String { text("editor.canvas.selectionCleared") }
    public static var objectArrow: String { text("editor.object.arrow") }
    public static var objectLine: String { text("editor.object.line") }
    public static var objectShape: String { text("editor.object.shape") }
    public static var objectPencil: String { text("editor.object.pencil") }
    public static var objectHighlighter: String { text("editor.object.highlighter") }
    public static var objectText: String { text("editor.object.text") }
    public static var objectCounter: String { text("editor.object.counter") }
    public static var objectSpotlight: String { text("editor.object.spotlight") }
    public static var objectObscure: String { text("editor.object.obscure") }
    public static var objectImage: String { text("editor.object.image") }
    public static var objectUnknown: String { text("editor.object.unknown") }

    // MARK: - Transform

    public static var transformCrop: String { text("editor.transform.crop") }
    public static var transformResize: String { text("editor.transform.resize") }
    public static var transformRotateLeft: String { text("editor.transform.rotateLeft") }
    public static var transformRotateRight: String { text("editor.transform.rotateRight") }
    public static var transformFlipH: String { text("editor.transform.flipH") }
    public static var transformFlipV: String { text("editor.transform.flipV") }
    public static var resizeWidth: String { text("editor.transform.resizeWidth") }
    public static var resizeHeight: String { text("editor.transform.resizeHeight") }
    public static var resizeApply: String { text("editor.transform.resizeApply") }
    public static var resizeHalf: String { text("editor.transform.resizeHalf") }
    public static var resizeTitle: String { text("editor.transform.resizeTitle") }
    public static var cropApply: String { text("editor.transform.cropApply") }
    public static var cropCancel: String { text("editor.transform.cropCancel") }
    public static var cropAspect: String { text("editor.transform.cropAspect") }
    public static var cropFree: String { text("editor.transform.cropFree") }

    // MARK: - Bottom bar

    public static var zoomFit: String { text("editor.bottom.fit") }
    public static var zoomOut: String { text("editor.bottom.zoomOut") }
    public static var zoomIn: String { text("editor.bottom.zoomIn") }
    public static var dragMe: String { text("editor.bottom.dragMe") }
    public static var copy: String { text("editor.bottom.copy") }
    public static var exportImage: String { text("editor.bottom.export") }
    public static var share: String { text("editor.bottom.share") }
    public static var done: String { text("editor.bottom.done") }
    public static var alwaysOnTop: String { text("editor.bottom.alwaysOnTop") }
    public static var previewScaled: String { text("editor.bottom.previewScaled") }

    // MARK: - Background panel

    public static var backgroundTitle: String { text("editor.background.title") }
    public static var backgroundDesigns: String { text("editor.background.designs") }
    public static var backgroundCustom: String { text("editor.background.custom") }
    public static var backgroundPlainColor: String { text("editor.background.plainColor") }
    public static var backgroundUseDefault: String { text("editor.background.useDefault") }
    public static var backgroundUseDefaultHelp: String { text("editor.background.useDefault.help") }
    public static var paletteAddCurrent: String { text("editor.palette.addCurrent") }
    public static var moveObjects: String { text("editor.edit.move") }
    public static var arrowDirection: String { text("editor.arrow.direction") }
    public static var arrowHeadStart: String { text("editor.arrow.direction.start") }
    public static var arrowHeadEnd: String { text("editor.arrow.direction.end") }
    public static var arrowHeadBoth: String { text("editor.arrow.direction.both") }
    public static var backgroundRemove: String { text("editor.background.remove") }
    public static var backgroundSpacing: String { text("editor.background.spacing") }
    public static var backgroundPadding: String { text("editor.background.padding") }
    public static var backgroundAutoBalance: String { text("editor.background.autoBalance") }
    public static var backgroundLayout: String { text("editor.background.layout") }
    public static var backgroundAspect: String { text("editor.background.aspect") }
    public static var backgroundAspectContent: String { text("editor.background.aspect.content") }
    public static var backgroundStyle: String { text("editor.background.style") }
    public static var backgroundCorner: String { text("editor.background.corner") }
    public static var backgroundShadow: String { text("editor.background.shadow") }
    public static var backgroundShadowOpacity: String { text("editor.background.shadowOpacity") }
    public static var backgroundPresets: String { text("editor.background.presets") }
    public static var backgroundPresetSave: String { text("editor.background.presetSave") }
    public static var backgroundPresetCustomImageDisabled: String {
        text("editor.background.presetCustomImageDisabled")
    }
    public static var backgroundAlignTopLeft: String { text("editor.background.align.topLeft") }
    public static var backgroundAlignTopCenter: String { text("editor.background.align.topCenter") }
    public static var backgroundAlignTopRight: String { text("editor.background.align.topRight") }
    public static var backgroundAlignMiddleLeft: String { text("editor.background.align.middleLeft") }
    public static var backgroundAlignCenter: String { text("editor.background.align.center") }
    public static var backgroundAlignMiddleRight: String { text("editor.background.align.middleRight") }
    public static var backgroundAlignBottomLeft: String { text("editor.background.align.bottomLeft") }
    public static var backgroundAlignBottomCenter: String { text("editor.background.align.bottomCenter") }
    public static var backgroundAlignBottomRight: String { text("editor.background.align.bottomRight") }

    // MARK: - Document

    public static var saveProject: String { text("editor.document.saveProject") }
    public static var exportImageTitle: String { text("editor.document.exportImage") }
    public static var unsavedTitle: String { text("editor.document.unsavedTitle") }
    public static var unsavedMessage: String { text("editor.document.unsavedMessage") }
    public static var unsavedSave: String { text("editor.document.unsavedSave") }
    public static var unsavedDiscard: String { text("editor.document.unsavedDiscard") }
    public static var unsavedCancel: String { text("editor.document.unsavedCancel") }
    public static var recoveredPrefix: String { text("editor.document.recoveredPrefix") }
    public static var externalChangeTitle: String { text("editor.document.externalChangeTitle") }
    public static var externalChangeMessage: String { text("editor.document.externalChangeMessage") }
    public static var externalChangeReload: String { text("editor.document.externalChangeReload") }
    public static var externalChangeKeep: String { text("editor.document.externalChangeKeep") }

    // MARK: - Notices

    public static var autoBalanceApplied: String { text("editor.notice.autoBalance") }
    public static var presetSaved: String { text("editor.notice.presetSaved") }
    public static var copiedNotice: String { text("editor.notice.copied") }
    public static var exportedNotice: String { text("editor.notice.exported") }
    public static var dropImagesHere: String { text("editor.notice.dropImages") }

    /// Every key the UI resolves. Tests assert each exists in the catalog.
    public static var allKeys: [String] {
        [
            "editor.group.annotate", "editor.group.obscure", "editor.group.transform", "editor.group.style",
            "editor.background.useDefault", "editor.background.useDefault.help", "editor.palette.addCurrent",
            "editor.edit.move", "editor.arrow.direction", "editor.arrow.direction.start",
            "editor.arrow.direction.end", "editor.arrow.direction.both",
            "editor.tool.select", "editor.tool.arrow", "editor.tool.line",
            "editor.tool.rectangle", "editor.tool.filledRectangle", "editor.tool.ellipse",
            "editor.tool.pencil", "editor.tool.highlighter", "editor.tool.text",
            "editor.tool.counter", "editor.tool.spotlight", "editor.tool.pixelate",
            "editor.tool.blur", "editor.tool.opaqueFill", "editor.tool.crop",
            "editor.tool.eyedropper", "editor.tool.background", "editor.tool.combine",
            "editor.inspector.color", "editor.inspector.strokeWidth", "editor.inspector.fontSize",
            "editor.inspector.intensity", "editor.inspector.dim", "editor.inspector.corner",
            "editor.inspector.opacity", "editor.inspector.lockAspectRatio",
            "editor.inspector.style", "editor.inspector.curve", "editor.inspector.number",
            "editor.inspector.arrange", "editor.inspector.bringFront", "editor.inspector.sendBack",
            "editor.inspector.forward", "editor.inspector.backward", "editor.inspector.savePreset",
            "editor.inspector.applyPreset", "editor.inspector.presetName", "editor.inspector.save",
            "editor.inspector.cancel", "editor.inspector.swatch",
            "editor.style.arrow.straight", "editor.style.arrow.doubleHeaded",
            "editor.style.arrow.curved", "editor.style.arrow.elbow",
            "editor.style.text.title", "editor.style.text.heading", "editor.style.text.body",
            "editor.style.text.caption", "editor.style.text.quote", "editor.style.text.code",
            "editor.style.text.marker",
            "editor.style.counter.filledCircle", "editor.style.counter.ring",
            "editor.style.counter.roundedSquare",
            "editor.canvas.label", "editor.canvas.hint", "editor.canvas.summary",
            "editor.canvas.selected", "editor.canvas.multiSelected", "editor.canvas.selectionCleared",
            "editor.object.arrow", "editor.object.line", "editor.object.shape",
            "editor.object.pencil", "editor.object.highlighter", "editor.object.text",
            "editor.object.counter", "editor.object.spotlight", "editor.object.obscure",
            "editor.object.image", "editor.object.unknown",
            "editor.inspector.obscureNote", "editor.inspector.redactNote",
            "editor.transform.crop", "editor.transform.resize", "editor.transform.rotateLeft",
            "editor.transform.rotateRight", "editor.transform.flipH", "editor.transform.flipV",
            "editor.transform.resizeWidth", "editor.transform.resizeHeight", "editor.transform.resizeApply",
            "editor.transform.resizeHalf", "editor.transform.resizeTitle",
            "editor.transform.cropApply", "editor.transform.cropCancel", "editor.transform.cropAspect",
            "editor.transform.cropFree",
            "editor.bottom.fit", "editor.bottom.zoomOut", "editor.bottom.zoomIn",
            "editor.bottom.dragMe", "editor.bottom.copy",
            "editor.bottom.export", "editor.bottom.share", "editor.bottom.done",
            "editor.bottom.alwaysOnTop", "editor.bottom.previewScaled",
            "editor.background.title", "editor.background.designs", "editor.background.custom",
            "editor.background.plainColor", "editor.background.remove",
            "editor.background.align.topLeft", "editor.background.align.topCenter",
            "editor.background.align.topRight", "editor.background.align.middleLeft",
            "editor.background.align.center", "editor.background.align.middleRight",
            "editor.background.align.bottomLeft", "editor.background.align.bottomCenter",
            "editor.background.align.bottomRight",
            "editor.background.design.solid-graphite", "editor.background.design.solid-fog",
            "editor.background.design.solid-ink", "editor.background.design.solid-moss",
            "editor.background.design.solid-clay", "editor.background.design.solid-sand",
            "editor.background.design.linear-dusk", "editor.background.design.linear-tide",
            "editor.background.design.linear-ember", "editor.background.design.linear-meadow",
            "editor.background.design.linear-frost", "editor.background.design.linear-plum",
            "editor.background.design.radial-lantern", "editor.background.design.radial-abyss",
            "editor.background.design.radial-bloom",
            "editor.background.design.waves-harbor", "editor.background.design.waves-dune",
            "editor.background.design.waves-aurora", "editor.background.design.waves-coral",
            "editor.background.design.mesh-orchard", "editor.background.design.mesh-harbor-night",
            "editor.background.design.mesh-ember-field", "editor.background.design.mesh-glacier",
            "editor.background.design.mesh-ink-rose",
            "editor.background.spacing", "editor.background.padding", "editor.background.autoBalance",
            "editor.background.layout", "editor.background.aspect", "editor.background.aspect.content",
            "editor.background.style", "editor.background.corner", "editor.background.shadow",
            "editor.background.shadowOpacity", "editor.background.presets", "editor.background.presetSave",
            "editor.background.presetCustomImageDisabled",
            "editor.document.saveProject", "editor.document.exportImage",
            "editor.document.unsavedTitle", "editor.document.unsavedMessage",
            "editor.document.unsavedSave", "editor.document.unsavedDiscard", "editor.document.unsavedCancel",
            "editor.document.recoveredPrefix",
            "editor.document.externalChangeTitle", "editor.document.externalChangeMessage",
            "editor.document.externalChangeReload", "editor.document.externalChangeKeep",
            "editor.notice.autoBalance", "editor.notice.presetSaved", "editor.notice.copied",
            "editor.notice.exported", "editor.notice.dropImages",
        ]
    }
}

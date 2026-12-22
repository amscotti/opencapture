import Foundation

/// Public access to this module's resource bundle (String Catalogs).
public enum OCUIStudioBundle {
    public static var bundle: Bundle {
        Bundle.module
    }
}

/// Localized Studio strings. Views resolve through this table; tests
/// pin the key list against the shipped catalog.
public enum StudioStrings {
    public static func text(_ key: String) -> String {
        OCUIStudioBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    // Window chrome
    public static var windowTitle: String { text("studio.window.title") }
    public static var export: String { text("studio.window.export") }
    public static var save: String { text("studio.window.save") }
    public static var closeWithoutSaving: String { text("studio.window.closeWithoutSaving") }
    public static var cancel: String { text("studio.window.cancel") }
    public static var guides: String { text("studio.window.guides") }
    public static var unsavedTitle: String { text("studio.window.unsavedTitle") }
    public static var unsavedMessage: String { text("studio.window.unsavedMessage") }

    // Rail sections
    public static var sectionCursor: String { text("studio.section.cursor") }
    public static var sectionClicks: String { text("studio.section.clicks") }
    public static var sectionKeys: String { text("studio.section.keys") }
    public static var sectionCamera: String { text("studio.section.camera") }
    public static var sectionBackground: String { text("studio.section.background") }
    public static var sectionZoom: String { text("studio.section.zoom") }
    public static var sectionCallouts: String { text("studio.section.callouts") }
    public static var sectionAudio: String { text("studio.section.audio") }

    // Cursor inspector
    public static var cursorShow: String { text("studio.cursor.show") }
    public static var cursorSize: String { text("studio.cursor.size") }
    public static var cursorSmooth: String { text("studio.cursor.smooth") }
    public static var cursorHighlight: String { text("studio.cursor.highlight") }

    // Clicks inspector
    public static var clicksShow: String { text("studio.clicks.show") }
    public static var clicksSize: String { text("studio.clicks.size") }
    public static var clicksAnimated: String { text("studio.clicks.animated") }
    public static var clicksFilled: String { text("studio.clicks.filled") }
    public static var clicksColor: String { text("studio.clicks.color") }

    // Keys inspector
    public static var keysShow: String { text("studio.keys.show") }
    public static var keysShortcutsOnly: String { text("studio.keys.shortcutsOnly") }

    // Camera inspector
    public static var cameraShow: String { text("studio.camera.show") }
    public static var cameraShape: String { text("studio.camera.shape") }
    public static var shapeCircle: String { text("studio.camera.shape.circle") }
    public static var shapeSquare: String { text("studio.camera.shape.square") }
    public static var shapeRectangle: String { text("studio.camera.shape.rectangle") }
    public static var cameraMirror: String { text("studio.camera.mirror") }
    public static var cameraFullscreen: String { text("studio.camera.fullscreen") }
    public static var cameraSize: String { text("studio.camera.size") }

    // Background inspector
    public static var backgroundNone: String { text("studio.background.none") }
    public static var backgroundFill: String { text("studio.background.fill") }
    public static var backgroundFillLibrary: String { text("studio.background.fill.library") }
    public static var backgroundFillColor: String { text("studio.background.fill.color") }
    public static var backgroundFillImage: String { text("studio.background.fill.image") }
    public static var backgroundColor: String { text("studio.background.color") }
    public static var backgroundChooseImage: String { text("studio.background.chooseImage") }
    public static var backgroundPadding: String { text("studio.background.padding") }
    public static var backgroundCornerRadius: String { text("studio.background.cornerRadius") }
    public static var backgroundShadow: String { text("studio.background.shadow") }

    // Zoom inspector
    public static var zoomSmart: String { text("studio.zoom.smart") }
    public static var zoomGenerate: String { text("studio.zoom.generate") }
    public static var zoomClear: String { text("studio.zoom.clear") }
    public static var zoomScale: String { text("studio.zoom.scale") }
    public static var zoomAddKey: String { text("studio.zoom.addKey") }
    public static var zoomKeys: String { text("studio.zoom.keys") }

    // Callouts / Notes inspector
    public static var calloutsAddText: String { text("studio.callouts.addText") }
    public static var calloutsAddArrow: String { text("studio.callouts.addArrow") }
    public static var calloutsAddBox: String { text("studio.callouts.addBox") }
    public static var calloutsClear: String { text("studio.callouts.clear") }
    public static var calloutsEmpty: String { text("studio.callouts.empty") }
    public static var calloutsKind: String { text("studio.callouts.kind") }
    public static var calloutsKindText: String { text("studio.callouts.kind.text") }
    public static var calloutsKindArrow: String { text("studio.callouts.kind.arrow") }
    public static var calloutsKindBox: String { text("studio.callouts.kind.box") }
    public static var calloutsText: String { text("studio.callouts.text") }
    public static var calloutsStart: String { text("studio.callouts.start") }
    public static var calloutsEnd: String { text("studio.callouts.end") }
    public static var calloutsFade: String { text("studio.callouts.fade") }
    public static var calloutsColor: String { text("studio.callouts.color") }
    public static var calloutsFontSize: String { text("studio.callouts.fontSize") }
    public static var calloutsStrokeWidth: String { text("studio.callouts.strokeWidth") }
    public static var calloutsCurved: String { text("studio.callouts.curved") }
    public static var calloutsFillOpacity: String { text("studio.callouts.fillOpacity") }
    public static var calloutsPositionX: String { text("studio.callouts.positionX") }
    public static var calloutsPositionY: String { text("studio.callouts.positionY") }
    public static var calloutsEndX: String { text("studio.callouts.endX") }
    public static var calloutsEndY: String { text("studio.callouts.endY") }
    public static var calloutsWidth: String { text("studio.callouts.width") }
    public static var calloutsHeight: String { text("studio.callouts.height") }
    public static var calloutsDelete: String { text("studio.callouts.delete") }
    public static var calloutsJump: String { text("studio.callouts.jump") }
    public static var calloutsDefaultNote: String { text("studio.callouts.defaultNote") }
    public static var calloutsAddUndo: String { text("studio.callouts.undo.add") }
    public static var calloutsEditUndo: String { text("studio.callouts.undo.edit") }
    public static var calloutsRemoveUndo: String { text("studio.callouts.undo.remove") }
    public static var a11yCalloutBar: String { text("studio.a11y.calloutBar") }

    // Audio inspector
    public static var audioMic: String { text("studio.audio.mic") }
    public static var audioSystem: String { text("studio.audio.system") }
    public static var audioMixed: String { text("studio.audio.mixed") }
    public static var audioMute: String { text("studio.audio.mute") }
    public static var audioVolume: String { text("studio.audio.volume") }
    public static var audioMono: String { text("studio.audio.mono") }

    // Blur (zoom section footer)
    public static var blurIntensity: String { text("studio.blur.intensity") }

    // Timeline
    public static var timelineSplit: String { text("studio.timeline.split") }
    public static var timelineCut: String { text("studio.timeline.cut") }
    public static var timelineTrim: String { text("studio.timeline.trim") }
    public static var timelineSpeed: String { text("studio.timeline.speed") }
    public static var timelineZoomIn: String { text("studio.timeline.zoomIn") }
    public static var timelineZoomOut: String { text("studio.timeline.zoomOut") }
    public static var play: String { text("studio.transport.play") }
    public static var pause: String { text("studio.transport.pause") }
    public static var stepBack: String { text("studio.transport.stepBack") }
    public static var stepForward: String { text("studio.transport.stepForward") }
    public static var shortcutSpace: String { text("studio.transport.shortcutSpace") }

    // Export sheet
    public static var exportTitle: String { text("studio.export.title") }
    public static var exportPreset: String { text("studio.export.preset") }
    public static var exportDestination: String { text("studio.export.destination") }
    public static var exportChoose: String { text("studio.export.choose") }
    public static var exportStart: String { text("studio.export.start") }
    public static var exportCancel: String { text("studio.export.cancel") }
    public static var exportContinueEditing: String { text("studio.export.continueEditing") }
    public static var exportRendering: String { text("studio.export.rendering") }
    public static var exportDone: String { text("studio.export.done") }
    public static var exportFailed: String { text("studio.export.failed") }

    // Empty / disabled states
    public static var emptyTitle: String { text("studio.empty.title") }
    public static var emptyMessage: String { text("studio.empty.message") }

    // Accessibility
    public static var a11yPreview: String { text("studio.a11y.preview") }
    public static var a11yLoading: String { text("studio.a11y.loading") }
    public static var a11yPlayhead: String { text("studio.a11y.playhead") }
    public static var a11ySegment: String { text("studio.a11y.segment") }
    public static var a11ySegmentSpeed: String { text("studio.a11y.segmentSpeed") }
    public static var a11yRail: String { text("studio.a11y.rail") }
    /// "Playback position %1$@ of %2$@" format (positional so
    /// localizations can reorder the two times).
    public static var a11yPlaybackPosition: String { text("studio.a11y.playbackPosition") }
    public static var a11yTrimStart: String { text("studio.a11y.trimStart") }
    public static var a11yTrimEnd: String { text("studio.a11y.trimEnd") }

    /// Every key the catalog must contain (pinned by tests).
    public static let allKeys: [String] = [
        "studio.clicks.filled", "studio.clicks.color",
        "studio.window.title", "studio.window.export", "studio.window.save",
        "studio.window.closeWithoutSaving", "studio.window.cancel", "studio.window.guides",
        "studio.window.unsavedTitle",
        "studio.window.unsavedMessage",
        "studio.section.cursor", "studio.section.clicks", "studio.section.keys", "studio.section.camera",
        "studio.section.background", "studio.section.zoom", "studio.section.callouts", "studio.section.audio",
        "studio.cursor.show", "studio.cursor.size", "studio.cursor.smooth", "studio.cursor.highlight",
        "studio.clicks.show", "studio.clicks.size", "studio.clicks.animated",
        "studio.keys.show", "studio.keys.shortcutsOnly",
        "studio.camera.show", "studio.camera.shape", "studio.camera.shape.circle", "studio.camera.shape.square",
        "studio.camera.shape.rectangle", "studio.camera.mirror", "studio.camera.fullscreen", "studio.camera.size",
        "studio.background.none", "studio.background.fill", "studio.background.fill.library",
        "studio.background.fill.color", "studio.background.fill.image", "studio.background.color",
        "studio.background.chooseImage", "studio.background.padding", "studio.background.cornerRadius",
        "studio.background.shadow",
        "studio.zoom.smart", "studio.zoom.generate", "studio.zoom.clear", "studio.zoom.scale",
        "studio.zoom.addKey", "studio.zoom.keys",
        "studio.callouts.addText", "studio.callouts.addArrow", "studio.callouts.addBox",
        "studio.callouts.clear", "studio.callouts.empty", "studio.callouts.kind",
        "studio.callouts.kind.text", "studio.callouts.kind.arrow", "studio.callouts.kind.box",
        "studio.callouts.text", "studio.callouts.start", "studio.callouts.end",
        "studio.callouts.fade", "studio.callouts.color", "studio.callouts.fontSize",
        "studio.callouts.strokeWidth", "studio.callouts.curved", "studio.callouts.fillOpacity",
        "studio.callouts.positionX", "studio.callouts.positionY", "studio.callouts.endX",
        "studio.callouts.endY", "studio.callouts.width", "studio.callouts.height",
        "studio.callouts.delete", "studio.callouts.jump", "studio.callouts.defaultNote",
        "studio.callouts.undo.add", "studio.callouts.undo.edit", "studio.callouts.undo.remove",
        "studio.a11y.calloutBar",
        "studio.audio.mic", "studio.audio.system", "studio.audio.mixed", "studio.audio.mute",
        "studio.audio.volume", "studio.audio.mono",
        "studio.blur.intensity",
        "studio.timeline.split", "studio.timeline.cut", "studio.timeline.trim", "studio.timeline.speed",
        "studio.timeline.zoomIn",
        "studio.timeline.zoomOut", "studio.transport.shortcutSpace",
        "studio.transport.play", "studio.transport.pause", "studio.transport.stepBack", "studio.transport.stepForward",
        "studio.export.title", "studio.export.preset", "studio.export.destination", "studio.export.choose",
        "studio.export.start", "studio.export.cancel", "studio.export.rendering", "studio.export.done",
        "studio.export.failed", "studio.export.continueEditing",
        "studio.empty.title", "studio.empty.message",
        "studio.a11y.preview", "studio.a11y.loading", "studio.a11y.playhead", "studio.a11y.segment",
        "studio.a11y.segmentSpeed",
        "studio.a11y.rail", "studio.a11y.playbackPosition", "studio.a11y.trimStart", "studio.a11y.trimEnd",
    ]
}

import Foundation

/// Public access to this module's resource bundle (String Catalogs).
public enum OCUISettingsBundle {
    public static var bundle: Bundle {
        Bundle.module
    }
}

/// Localized UI strings. Every user-facing string in preferences and
/// onboarding resolves through this table; views never hardcode copy.
/// Tests pin the key list against the shipped catalog.
public enum OCUIStrings {
    public static func text(_ key: String) -> String {
        OCUISettingsBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    // MARK: - Preferences shell

    public static var preferencesTitle: String { text("prefs.title") }
    public static var searchPlaceholder: String { text("prefs.search.placeholder") }
    public static var searchEmpty: String { text("prefs.search.empty") }
    public static var searchReservedHelp: String { text("prefs.search.reservedHelp") }
    public static var generalTab: String { text("prefs.tab.general") }
    public static var screenshotsTab: String { text("prefs.tab.screenshots") }
    public static var recordingTab: String { text("prefs.tab.recording") }
    public static var annotateTab: String { text("prefs.tab.annotate") }
    public static var backgroundTab: String { text("prefs.tab.background") }
    public static var quickAccessTab: String { text("prefs.tab.quickAccess") }
    public static var shortcutsTab: String { text("prefs.tab.shortcuts") }
    public static var historyTab: String { text("prefs.tab.history") }
    public static var advancedTab: String { text("prefs.tab.advanced") }
    public static var aboutTab: String { text("prefs.tab.about") }
    public static var resetPane: String { text("prefs.resetPane") }
    public static func points(_ value: Double) -> String {
        String(format: text("prefs.value.points"), String(Int(value.rounded())))
    }

    // MARK: - Screenshots pane

    public static var screenshotsTitle: String { text("prefs.screenshots.title") }
    public static var imageFormat: String { text("prefs.screenshots.format") }
    public static var imageFormatHelp: String { text("prefs.screenshots.formatHelp") }
    public static var jpegQuality: String { text("prefs.screenshots.jpegQuality") }
    public static var heicQuality: String { text("prefs.screenshots.heicQuality") }
    public static var includeCursor: String { text("prefs.screenshots.cursor") }
    public static var retinaCaptures: String { text("prefs.screenshots.retina") }
    public static var retinaNative: String { text("prefs.screenshots.retina.native") }
    public static var retinaScaled: String { text("prefs.screenshots.retina.scaled") }
    public static var retinaSuffix2x: String { text("prefs.screenshots.suffix2x") }
    public static var colorChoice: String { text("prefs.screenshots.color") }
    public static var colorPreserve: String { text("prefs.screenshots.color.preserve") }
    public static var colorSRGB: String { text("prefs.screenshots.color.srgb") }
    public static var cropNotch: String { text("prefs.screenshots.cropNotch") }
    public static var freezeScreen: String { text("prefs.screenshots.freeze") }
    public static var freezeScreenHelp: String { text("prefs.screenshots.freezeHelp") }
    public static var dimOverlay: String { text("prefs.screenshots.dimOverlay") }
    public static var saveSection: String { text("prefs.screenshots.saveSection") }
    public static var saveFolder: String { text("prefs.screenshots.saveFolder") }
    public static var chooseFolder: String { text("prefs.screenshots.chooseFolder") }
    public static var useDesktop: String { text("prefs.screenshots.useDesktop") }
    public static var subfolders: String { text("prefs.screenshots.subfolders") }
    public static var namingSection: String { text("prefs.screenshots.namingSection") }
    public static var namingTemplate: String { text("prefs.screenshots.template") }
    public static var namingTemplateHelp: String { text("prefs.screenshots.templateHelp") }
    public static var customNamingText: String { text("prefs.screenshots.customText") }
    public static var counterStart: String { text("prefs.screenshots.counterStart") }
    public static var resetCounter: String { text("prefs.screenshots.resetCounter") }
    public static var askForName: String { text("prefs.screenshots.askForName") }
    public static var afterCaptureSection: String { text("prefs.screenshots.afterSection") }
    public static var autoSave: String { text("prefs.screenshots.autoSave") }
    public static var autoCopy: String { text("prefs.screenshots.autoCopy") }
    public static var autoPin: String { text("prefs.screenshots.autoPin") }
    public static var autoOpenEditor: String { text("prefs.screenshots.autoOpenEditor") }
    public static var afterCaptureReservedNote: String { text("prefs.screenshots.afterReservedNote") }
    public static var windowSection: String { text("prefs.screenshots.windowSection") }
    public static var windowShadow: String { text("prefs.screenshots.shadow") }
    public static var windowBackground: String { text("prefs.screenshots.background") }
    public static var backgroundTransparent: String { text("prefs.screenshots.bg.transparent") }
    public static var backgroundColor: String { text("prefs.screenshots.bg.color") }
    public static var backgroundWallpaper: String { text("prefs.screenshots.bg.wallpaper") }
    public static var backgroundCustom: String { text("prefs.screenshots.bg.custom") }
    public static var framingPadding: String { text("prefs.screenshots.padding") }
    public static var scrollSection: String { text("prefs.screenshots.scrollSection") }
    public static var scrollDirection: String { text("prefs.screenshots.scrollDirection") }
    public static var scrollVertical: String { text("prefs.screenshots.scroll.vertical") }
    public static var scrollHorizontal: String { text("prefs.screenshots.scroll.horizontal") }
    public static var scrollMode: String { text("prefs.screenshots.scrollMode") }
    public static var scrollManual: String { text("prefs.screenshots.scroll.manual") }
    public static var scrollAutomatic: String { text("prefs.screenshots.scroll.automatic") }
    public static var scrollSpeed: String { text("prefs.screenshots.scrollSpeed") }
    public static var scrollWarnEnable: String { text("prefs.screenshots.scrollWarn") }
    public static var scrollWarnPixels: String { text("prefs.screenshots.scrollWarnPixels") }
    public static var aioSection: String { text("prefs.screenshots.aioSection") }
    public static var aioDefault: String { text("prefs.screenshots.aioDefault") }
    public static var aioArea: String { text("prefs.screenshots.aio.area") }
    public static var aioWindow: String { text("prefs.screenshots.aio.window") }
    public static var aioDisplay: String { text("prefs.screenshots.aio.display") }
    public static var aioScroll: String { text("prefs.screenshots.aio.scroll") }
    public static var aioText: String { text("prefs.screenshots.aio.text") }
    public static var aioRemember: String { text("prefs.screenshots.aioRemember") }
    public static var timerSection: String { text("prefs.screenshots.timerSection") }
    public static var timerDelay: String { text("prefs.screenshots.timerDelay") }
    public static var timerOff: String { text("prefs.screenshots.timer.off") }
    public static var timer3: String { text("prefs.screenshots.timer.3") }
    public static var timer5: String { text("prefs.screenshots.timer.5") }
    public static var timer10: String { text("prefs.screenshots.timer.10") }
    public static var envSection: String { text("prefs.screenshots.envSection") }
    public static var envHideIcons: String { text("prefs.screenshots.hideIcons") }
    public static var envHideIconsHelp: String { text("prefs.screenshots.hideIconsHelp") }
    public static var textSection: String { text("prefs.screenshots.textSection") }
    public static var textKeepBreaks: String { text("prefs.screenshots.keepBreaks") }
    public static var textLinks: String { text("prefs.screenshots.linkDetection") }
    public static var presetSection: String { text("prefs.screenshots.presetSection") }
    public static var presetExplainer: String { text("prefs.screenshots.presetExplainer") }
    public static var presetName: String { text("prefs.screenshots.presetName") }
    public static var presetSave: String { text("prefs.screenshots.presetSave") }
    public static var presetActive: String { text("prefs.screenshots.presetActive") }
    public static var presetNone: String { text("prefs.screenshots.presetNone") }
    public static var presetEmpty: String { text("prefs.screenshots.presetEmpty") }
    public static var presetDelete: String { text("prefs.screenshots.presetDelete") }

    // MARK: - Quick Access pane

    public static var quickAccessTitle: String { text("prefs.quickAccess.title") }
    public static var qaoCorner: String { text("prefs.quickAccess.corner") }
    public static var qaoCornerTopLeft: String { text("prefs.quickAccess.corner.topLeft") }
    public static var qaoCornerTopRight: String { text("prefs.quickAccess.corner.topRight") }
    public static var qaoCornerBottomLeft: String { text("prefs.quickAccess.corner.bottomLeft") }
    public static var qaoCornerBottomRight: String { text("prefs.quickAccess.corner.bottomRight") }
    public static var qaoAutoClose: String { text("prefs.quickAccess.autoClose") }
    public static var qaoAutoCloseNever: String { text("prefs.quickAccess.autoClose.never") }
    public static var qaoAutoCloseSeconds: String { text("prefs.quickAccess.autoClose.seconds") }
    public static var qaoAutoCloseMinutes: String { text("prefs.quickAccess.autoClose.minutes") }
    public static var qaoActiveDisplay: String { text("prefs.quickAccess.activeDisplay") }
    public static var qaoCardSize: String { text("prefs.quickAccess.cardSize") }
    public static var qaoCardSizeCompact: String { text("prefs.quickAccess.cardSize.compact") }
    public static var qaoCardSizeRegular: String { text("prefs.quickAccess.cardSize.regular") }
    public static var qaoCardSizeLarge: String { text("prefs.quickAccess.cardSize.large") }
    public static var pinSection: String { text("prefs.quickAccess.pinSection") }
    public static var pinBorder: String { text("prefs.quickAccess.pinBorder") }
    public static var pinShadow: String { text("prefs.quickAccess.pinShadow") }
    public static var pinCorners: String { text("prefs.quickAccess.pinCorners") }

    // MARK: - Annotate pane

    public static var annotateTitle: String { text("prefs.annotate.title") }
    public static var annotateDefaultTool: String { text("prefs.annotate.defaultTool") }
    public static var annotateCloseAfterExport: String { text("prefs.annotate.closeAfterExport") }
    public static var annotateCloseAfterExportHelp: String { text("prefs.annotate.closeAfterExportHelp") }
    public static var annotateProjectRetention: String { text("prefs.annotate.projectRetention") }
    public static var annotatePaletteSection: String { text("prefs.annotate.paletteSection") }
    public static var annotatePaletteSlot: String { text("prefs.annotate.paletteSlot") }
    public static var annotatePaletteReset: String { text("prefs.annotate.paletteReset") }
    public static var annotateHighlighterSection: String { text("prefs.annotate.highlighterSection") }
    public static var annotateHighlighterSnap: String { text("prefs.annotate.highlighterSnap") }
    public static var annotateBrushHeight: String { text("prefs.annotate.brushHeight") }
    public static var annotateStylesSection: String { text("prefs.annotate.stylesSection") }
    public static var annotateCounterStart: String { text("prefs.annotate.counterStart") }
    public static var annotateDefaultArrow: String { text("prefs.annotate.defaultArrow") }
    public static var annotateDefaultText: String { text("prefs.annotate.defaultText") }
    public static var annotateDefaultCounter: String { text("prefs.annotate.defaultCounter") }
    public static var annotateStyleArrowStraight: String { text("prefs.annotate.style.arrow.straight") }
    public static var annotateStyleArrowDoubleHeaded: String { text("prefs.annotate.style.arrow.doubleHeaded") }
    public static var annotateStyleArrowCurved: String { text("prefs.annotate.style.arrow.curved") }
    public static var annotateStyleArrowElbow: String { text("prefs.annotate.style.arrow.elbow") }
    public static var annotateStyleTextTitle: String { text("prefs.annotate.style.text.title") }
    public static var annotateStyleTextHeading: String { text("prefs.annotate.style.text.heading") }
    public static var annotateStyleTextBody: String { text("prefs.annotate.style.text.body") }
    public static var annotateStyleTextCaption: String { text("prefs.annotate.style.text.caption") }
    public static var annotateStyleTextQuote: String { text("prefs.annotate.style.text.quote") }
    public static var annotateStyleTextCode: String { text("prefs.annotate.style.text.code") }
    public static var annotateStyleTextMarker: String { text("prefs.annotate.style.text.marker") }
    public static var annotateStyleCounterFilledCircle: String {
        text("prefs.annotate.style.counter.filledCircle")
    }
    public static var annotateStyleCounterRing: String { text("prefs.annotate.style.counter.ring") }
    public static var annotateStyleCounterRoundedSquare: String {
        text("prefs.annotate.style.counter.roundedSquare")
    }

    // MARK: - Editor tool titles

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

    // MARK: - Background pane

    public static var backgroundTitle: String { text("prefs.background.title") }
    public static var backgroundDefaultDesign: String { text("prefs.background.defaultDesign") }
    public static var backgroundDesignHelp: String { text("prefs.background.designHelp") }
    public static var backgroundPresetsSection: String { text("prefs.background.presetsSection") }
    public static var backgroundPresetsNote: String { text("prefs.background.presetsNote") }

    // MARK: - General pane

    public static var generalTitle: String { text("prefs.general.title") }
    public static var launchAtLogin: String { text("prefs.general.launchAtLogin") }
    public static var launchAtLoginHelp: String { text("prefs.general.launchAtLoginHelp") }
    public static var loginStateEnabled: String { text("prefs.general.loginState.enabled") }
    public static var loginStateDisabled: String { text("prefs.general.loginState.disabled") }
    public static var loginStateUnknown: String { text("prefs.general.loginState.unknown") }
    public static var hideMenuBarIcon: String { text("prefs.general.hideMenuBarIcon") }
    public static var hideMenuBarIconHelp: String { text("prefs.general.hideMenuBarIconHelp") }
    public static var soundsEnabled: String { text("prefs.general.sounds") }
    public static var soundsHelp: String { text("prefs.general.soundsHelp") }
    public static var dataSection: String { text("prefs.general.dataSection") }
    public static var dataHelp: String { text("prefs.general.dataHelp") }
    public static var revealHistory: String { text("prefs.general.reveal.history") }
    public static var revealProjects: String { text("prefs.general.reveal.projects") }
    public static var revealPins: String { text("prefs.general.reveal.pins") }
    public static var revealTemp: String { text("prefs.general.reveal.temp") }
    public static var permissionsSection: String { text("prefs.general.permissionsSection") }

    // MARK: - Shortcuts pane

    public static var shortcutsTitle: String { text("prefs.shortcuts.title") }
    public static var shortcutsHelp: String { text("prefs.shortcuts.help") }
    public static var shortcutsFutureNote: String { text("prefs.shortcuts.futureNote") }
    public static var recorderPlaceholder: String { text("prefs.shortcuts.recorder.placeholder") }
    public static var recorderRecording: String { text("prefs.shortcuts.recorder.recording") }
    public static var recorderClear: String { text("prefs.shortcuts.recorder.clear") }
    public static var noticeApplied: String { text("prefs.shortcuts.notice.applied") }
    public static var noticeCleared: String { text("prefs.shortcuts.notice.cleared") }
    public static var noticeDuplicate: String { text("prefs.shortcuts.notice.duplicate") }
    public static var noticeReserved: String { text("prefs.shortcuts.notice.reserved") }
    public static var noticePolicy: String { text("prefs.shortcuts.notice.policy") }
    public static var noticeOccupied: String { text("prefs.shortcuts.notice.occupied") }
    public static var noticeFailed: String { text("prefs.shortcuts.notice.failed") }
    public static var noticeOccupiedUnbound: String { text("prefs.shortcuts.notice.occupiedUnbound") }
    public static var noticeFailedUnbound: String { text("prefs.shortcuts.notice.failedUnbound") }
    public static var noticeNotSaved: String { text("prefs.shortcuts.notice.notSaved") }
    public static var remapInSystemSettings: String { text("prefs.shortcuts.remapInSystemSettings") }

    // MARK: - Onboarding

    public static var onboardingTitle: String { text("onboarding.title") }
    public static var onboardingSubtitle: String { text("onboarding.subtitle") }
    public static var onboardingFast: String { text("onboarding.promise.fast") }
    public static var onboardingLocal: String { text("onboarding.promise.local") }
    public static var onboardingFree: String { text("onboarding.promise.free") }
    public static var onboardingContinue: String { text("onboarding.continue") }
    public static var onboardingOpenSettings: String { text("onboarding.openSettings") }
    public static var onboardingPartialNote: String { text("onboarding.partialNote") }
    public static var grantAccess: String { text("onboarding.grant") }
    public static var openSystemSettings: String { text("onboarding.openSystemSettings") }
    public static var statusGranted: String { text("onboarding.status.granted") }
    public static var statusDenied: String { text("onboarding.status.denied") }
    public static var statusNeeded: String { text("onboarding.status.needed") }
    public static var statusUnknown: String { text("onboarding.status.unknown") }
    public static var statusUnavailable: String { text("onboarding.status.unavailable") }
    public static var screenTitle: String { text("onboarding.screen.title") }
    public static var screenWhy: String { text("onboarding.screen.why") }
    public static var micTitle: String { text("onboarding.mic.title") }
    public static var micWhy: String { text("onboarding.mic.why") }
    public static var cameraTitle: String { text("onboarding.camera.title") }
    public static var cameraWhy: String { text("onboarding.camera.why") }
    public static var inputMonitoringTitle: String { text("onboarding.inputMonitoring.title") }
    public static var inputMonitoringWhy: String { text("onboarding.inputMonitoring.why") }
    public static var accessibilityTitle: String { text("onboarding.accessibility.title") }
    public static var accessibilityWhy: String { text("onboarding.accessibility.why") }
    public static var permissionRequired: String { text("onboarding.required") }
    public static var permissionOptional: String { text("onboarding.optional") }
    public static var permissionsHeader: String { text("onboarding.permissionsHeader") }
    public static var refreshPermissions: String { text("onboarding.refresh") }
    public static var relaunchNote: String { text("onboarding.relaunchNote") }
    public static var dragAppTitle: String { text("onboarding.drag.title") }
    public static var dragAppHelp: String { text("onboarding.drag.help") }
    public static var revealAppInFinder: String { text("onboarding.revealInFinder") }
    public static var copyAppPath: String { text("onboarding.copyPath") }
    public static var appPathCopied: String { text("onboarding.pathCopied") }
    public static var optionalPermissionsNote: String { text("onboarding.optionalNote") }
}

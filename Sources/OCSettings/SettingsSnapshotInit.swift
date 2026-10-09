import Foundation
import OCCore

/// Memberwise defaults initializer for the settings snapshot.
extension OCSettingsSnapshot {
    public init(
        schemaVersion: Int = SettingsSchemaVersion.current,
        launchAtLogin: Bool = false,
        menuBarIconHidden: Bool = false,
        soundsEnabled: Bool = true,
        hasCompletedOnboarding: Bool = false,
        hotkeys: [String: StoredHotkey] = [:],
        imageFormat: ExportImageFormat = .png,
        jpegQuality: Double = 0.9,
        heicQuality: Double = 0.9,
        includeCursor: Bool = false,
        retinaMode: ScreenshotRetinaMode = .native,
        retinaSuffix2x: Bool = true,
        colorPolicy: ScreenshotColorPolicy = .preserve,
        cropNotchOnFullscreen: Bool = false,
        freezeScreen: Bool = true,
        saveFolderPath: String? = nil,
        organizeIntoSubfolders: Bool = false,
        namingTemplate: String = NamingTemplates.defaultTemplate,
        customNamingText: String = "",
        counterStart: Int = 1,
        counterNext: Int = 1,
        askForNameAfterCapture: Bool = false,
        afterCapture: AfterCaptureRules = AfterCaptureRules(),
        windowFraming: WindowFramingPrefs = WindowFramingPrefs(),
        overlayDimOpacity: Double = 0.45,
        qaoCorner: QAOCorner = .bottomRight,
        qaoAutoCloseSeconds: Double? = 8,
        qaoShowOnActiveDisplay: Bool = true,
        qaoCardSize: QAOCardSize = .regular,
        defaultTool: EditorToolID = .select,
        closeAfterExport: Bool = false,
        paletteColors: [StoredColor] = StoredColor.factoryPalette,
        annotationPresets: [PresetEnvelope] = [],
        highlighterBrushHeight: Double = 28,
        highlighterSnapEnabled: Bool = true,
        counterStartNumber: Int = 1,
        defaultArrowStyle: String = "straight",
        defaultTextStyle: String = "body",
        defaultCounterStyle: String = "filledCircle",
        recentProjects: [String] = [],
        backgroundPresets: [PresetEnvelope] = [],
        defaultBackgroundDesignID: String = "linear-dusk",
        scrollDirection: ScrollDirection = .vertical,
        scrollMode: ScrollCaptureMode = .manual,
        scrollSpeed: Double = 1,
        scrollWarningLengthPixels: Int? = nil,
        aioDefaultMode: AIODefaultMode = .area,
        aioRememberSelection: Bool = true,
        lastCaptureArea: StoredArea? = nil,
        selfTimerSeconds: Int = 0,
        excludeDesktopIcons: Bool = false,
        capturePresets: [PresetEnvelope] = [],
        activeCapturePresetName: String? = nil,
        ocrKeepLineBreaks: Bool = true,
        ocrLinkDetection: Bool = true,
        historyRetention: HistoryRetention = .oneWeek,
        pinAppearance: PinAppearancePrefs = PinAppearancePrefs(),
        urlsEnabled: Bool = true,
        recording: RecordingPrefs = RecordingPrefs()
    ) {
        (self.schemaVersion, self.launchAtLogin) = (schemaVersion, launchAtLogin)
        (self.menuBarIconHidden, self.soundsEnabled) = (menuBarIconHidden, soundsEnabled)
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.hotkeys = hotkeys
        self.imageFormat = imageFormat
        self.jpegQuality = jpegQuality
        self.heicQuality = heicQuality
        self.includeCursor = includeCursor
        self.retinaMode = retinaMode
        self.retinaSuffix2x = retinaSuffix2x
        self.colorPolicy = colorPolicy
        self.cropNotchOnFullscreen = cropNotchOnFullscreen
        self.freezeScreen = freezeScreen
        self.saveFolderPath = saveFolderPath
        self.organizeIntoSubfolders = organizeIntoSubfolders
        self.namingTemplate = namingTemplate
        self.customNamingText = customNamingText
        self.counterStart = counterStart
        self.counterNext = counterNext
        self.askForNameAfterCapture = askForNameAfterCapture
        self.afterCapture = afterCapture
        self.windowFraming = windowFraming
        self.overlayDimOpacity = overlayDimOpacity
        self.qaoCorner = qaoCorner
        self.qaoAutoCloseSeconds = qaoAutoCloseSeconds
        self.qaoShowOnActiveDisplay = qaoShowOnActiveDisplay
        self.qaoCardSize = qaoCardSize
        self.defaultTool = defaultTool
        self.closeAfterExport = closeAfterExport
        self.paletteColors = paletteColors
        self.annotationPresets = annotationPresets
        self.highlighterBrushHeight = highlighterBrushHeight
        self.highlighterSnapEnabled = highlighterSnapEnabled
        self.counterStartNumber = counterStartNumber
        self.defaultArrowStyle = defaultArrowStyle
        self.defaultTextStyle = defaultTextStyle
        self.defaultCounterStyle = defaultCounterStyle
        self.recentProjects = recentProjects
        self.backgroundPresets = backgroundPresets
        self.defaultBackgroundDesignID = defaultBackgroundDesignID
        // Paired assignment: helpers cannot run before every stored
        // property is initialized, so related keys share lines.
        (self.scrollDirection, self.scrollMode) = (scrollDirection, scrollMode)
        (self.scrollSpeed, self.scrollWarningLengthPixels) = (scrollSpeed, scrollWarningLengthPixels)
        (self.aioDefaultMode, self.aioRememberSelection) = (aioDefaultMode, aioRememberSelection)
        (self.lastCaptureArea, self.selfTimerSeconds) = (lastCaptureArea, selfTimerSeconds)
        (self.excludeDesktopIcons, self.capturePresets) = (excludeDesktopIcons, capturePresets)
        (self.activeCapturePresetName, self.ocrKeepLineBreaks) =
            (activeCapturePresetName, ocrKeepLineBreaks)
        (self.ocrLinkDetection, self.historyRetention) = (ocrLinkDetection, historyRetention)
        (self.pinAppearance, self.urlsEnabled) = (pinAppearance, urlsEnabled)
        self.recording = recording
    }
}

import AppKit
import OCCore
import OCDesign

/// Localized app-shell strings (menus, tooltips). Resolved from the app
/// bundle's compiled String Catalog; the key itself is the fallback so a
/// missing entry is visible rather than blank.
enum OCAppStrings {
    static func text(_ key: String) -> String {
        let resolved = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        return resolved.isEmpty ? key : resolved
    }

    static var captureArea: String { text("menu.captureArea") }
    static var recordingRecoveredOne: String { text("app.recovery.recoveredOne") }
    static var recordingRecoveredMany: String { text("app.recovery.recoveredMany") }
    static var captureWindow: String { text("menu.captureWindow") }
    static var captureDisplay: String { text("menu.captureDisplay") }
    static var captureScroll: String { text("menu.captureScroll") }
    static var captureAllInOne: String { text("menu.captureAllInOne") }
    static var captureRetake: String { text("menu.captureRetake") }
    static var textCapture: String { text("menu.textCapture") }
    static var textFromFile: String { text("menu.textFromFile") }
    static var textFromClipboard: String { text("menu.textFromClipboard") }
    static var countdownTitle: String { text("timer.countdownTitle") }
    static var environmentDegraded: String { text("env.degraded") }
    static var captureDisabledTip: String { text("menu.captureDisabledTip") }
    static var focusOverlays: String { text("menu.focusOverlays") }
    static var restoreLastClosed: String { text("menu.restoreLastClosed") }
    static var openFile: String { text("menu.openFile") }
    static var annotateLastCapture: String { text("menu.annotateLastCapture") }
    static var showHistory: String { text("menu.showHistory") }
    static var hideOverlays: String { text("menu.hideOverlays") }
    static var showOverlays: String { text("menu.showOverlays") }
    static var pinsShowAll: String { text("menu.pinsShowAll") }
    static var pinsHideAll: String { text("menu.pinsHideAll") }
    static var pinsCloseAll: String { text("menu.pinsCloseAll") }
    static var pinsUnlockAll: String { text("menu.pinsUnlockAll") }
    static var pinImage: String { text("menu.pinImage") }
    static var printImage: String { text("menu.printImage") }
    static var settings: String { text("menu.settings") }
    static var showSettings: String { text("menu.showSettings") }
    static var showSettingsUnboundTip: String { text("menu.showSettingsUnboundTip") }
    static var showSettingsBoundTip: String { text("menu.showSettingsBoundTip") }
    static var showOnboarding: String { text("menu.showOnboarding") }
    static var about: String { text("menu.about") }
    static var quit: String { text("menu.quit") }
    static var editMenu: String { text("menu.edit") }
    static var fileMenu: String { text("menu.file") }
    static var save: String { text("menu.save") }
    static var saveAs: String { text("menu.saveAs") }
    static var exportImage: String { text("menu.exportImage") }
    static var exportMovie: String { text("menu.exportMovie") }
    static var studioMenu: String { text("menu.studio") }
    static var studioSplit: String { text("menu.studioSplit") }
    static var studioPlayPause: String { text("menu.studioPlayPause") }
    static var studioStepBack: String { text("menu.studioStepBack") }
    static var studioStepForward: String { text("menu.studioStepForward") }
    static var openRecent: String { text("menu.openRecent") }
    static var noRecentProjects: String { text("menu.noRecentProjects") }
    static var clearRecent: String { text("menu.clearRecent") }
    static var windowMenu: String { text("menu.window") }
    static var undo: String { text("menu.undo") }
    static var redo: String { text("menu.redo") }
    static var cut: String { text("menu.cut") }
    static var copy: String { text("menu.copy") }
    static var paste: String { text("menu.paste") }
    static var selectAll: String { text("menu.selectAll") }
    static var delete: String { text("menu.delete") }
    static var minimize: String { text("menu.minimize") }
    static var zoom: String { text("menu.zoom") }
    static var closeWindow: String { text("menu.closeWindow") }
    static var bringAllToFront: String { text("menu.bringAllToFront") }
    /// Shared Cancel resolves from the OCDesign catalog with the other
    /// `common.*` alert buttons (see `SessionFeedback`), not the app
    /// catalog, so the key has one authoritative definition.
    static var cancel: String {
        OCDesignBundle.bundle.localizedString(forKey: "common.cancel", value: "Cancel", table: nil)
    }
    static var recordingSetupTitle: String { text("recording.setupTitle") }
    static var recordingCountdownTitle: String { text("recording.countdownTitle") }
    static var recordingMicSilent: String { text("recording.micSilent") }
    static var recordingNotRecording: String { text("recording.notRecording") }
    static var recordingDiscardTitle: String { text("recording.discardTitle") }
    static var recordingDiscardMessage: String { text("recording.discardMessage") }
    static var recordingDiscardConfirm: String { text("recording.discardConfirm") }
    static var recordArea: String { text("menu.recordArea") }
    static var recordWindow: String { text("menu.recordWindow") }
    static var recordDisplay: String { text("menu.recordDisplay") }
    static var recordStop: String { text("menu.recordStop") }
    static var recordPauseResume: String { text("menu.recordPauseResume") }
    static var recordRestart: String { text("menu.recordRestart") }
    static var recordMuteMic: String { text("menu.recordMuteMic") }
    static var recordDiscard: String { text("menu.recordDiscard") }
    static var recordToggleCamera: String { text("menu.recordToggleCamera") }
    static var recordCameraFullscreen: String { text("menu.recordCameraFullscreen") }
    static var captureAndCopy: String { text("menu.captureAndCopy") }
    static var pinLastCapture: String { text("menu.pinLastCapture") }
    static var trimTitle: String { text("recording.trimTitle") }
    static var trimImportTitle: String { text("recording.trimImportTitle") }
}

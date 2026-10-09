import Foundation
import OCCore

/// A preferences pane, for scoped reset. Every persisted key belongs to
/// exactly one pane; adding a key requires assigning its pane here.
public enum SettingsPane: String, Sendable, CaseIterable {
    case general
    case screenshots
    case recording
    case annotate
    case background
    case quickAccess
    case shortcuts
    case history
    case advanced
    case about

    /// Returns `snapshot` with this pane's keys restored to defaults.
    public func reset(in snapshot: OCSettingsSnapshot) -> OCSettingsSnapshot {
        var next = snapshot
        let defaults = OCSettingsSnapshot.defaults
        switch self {
        case .general:
            Self.resetGeneral(&next, defaults)
        case .screenshots:
            Self.resetScreenshots(&next, defaults)
        case .recording:
            Self.resetRecording(&next, defaults)
        case .annotate:
            Self.resetAnnotate(&next, defaults)
        case .background:
            Self.resetBackground(&next, defaults)
        case .quickAccess:
            Self.resetQuickAccess(&next, defaults)
        case .shortcuts:
            Self.resetShortcuts(&next, defaults)
        case .history:
            Self.resetHistory(&next, defaults)
        case .advanced:
            Self.resetAdvanced(&next, defaults)
        case .about:
            break
        }
        return next
    }

    private static func resetGeneral(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.launchAtLogin = defaults.launchAtLogin
        next.menuBarIconHidden = defaults.menuBarIconHidden
        next.soundsEnabled = defaults.soundsEnabled
        next.recentProjects = defaults.recentProjects
    }

    private static func resetScreenshots(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.imageFormat = defaults.imageFormat
        next.jpegQuality = defaults.jpegQuality
        next.heicQuality = defaults.heicQuality
        next.includeCursor = defaults.includeCursor
        next.retinaMode = defaults.retinaMode
        next.retinaSuffix2x = defaults.retinaSuffix2x
        next.colorPolicy = defaults.colorPolicy
        next.cropNotchOnFullscreen = defaults.cropNotchOnFullscreen
        next.freezeScreen = defaults.freezeScreen
        next.saveFolderPath = defaults.saveFolderPath
        next.organizeIntoSubfolders = defaults.organizeIntoSubfolders
        next.namingTemplate = defaults.namingTemplate
        next.customNamingText = defaults.customNamingText
        next.counterStart = defaults.counterStart
        next.counterNext = defaults.counterNext
        next.askForNameAfterCapture = defaults.askForNameAfterCapture
        next.afterCapture = defaults.afterCapture
        next.windowFraming = defaults.windowFraming
        next.overlayDimOpacity = defaults.overlayDimOpacity
        next.scrollDirection = defaults.scrollDirection
        next.scrollMode = defaults.scrollMode
        next.scrollSpeed = defaults.scrollSpeed
        next.scrollWarningLengthPixels = defaults.scrollWarningLengthPixels
        next.aioDefaultMode = defaults.aioDefaultMode
        next.aioRememberSelection = defaults.aioRememberSelection
        next.lastCaptureArea = defaults.lastCaptureArea
        next.selfTimerSeconds = defaults.selfTimerSeconds
        next.excludeDesktopIcons = defaults.excludeDesktopIcons
        next.capturePresets = defaults.capturePresets
        next.activeCapturePresetName = defaults.activeCapturePresetName
        next.ocrKeepLineBreaks = defaults.ocrKeepLineBreaks
        next.ocrLinkDetection = defaults.ocrLinkDetection
    }

    private static func resetAnnotate(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.defaultTool = defaults.defaultTool
        next.closeAfterExport = defaults.closeAfterExport
        next.paletteColors = defaults.paletteColors
        next.annotationPresets = defaults.annotationPresets
        next.highlighterBrushHeight = defaults.highlighterBrushHeight
        next.highlighterSnapEnabled = defaults.highlighterSnapEnabled
        next.counterStartNumber = defaults.counterStartNumber
        next.defaultArrowStyle = defaults.defaultArrowStyle
        next.defaultTextStyle = defaults.defaultTextStyle
        next.defaultCounterStyle = defaults.defaultCounterStyle
    }

    private static func resetBackground(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.backgroundPresets = defaults.backgroundPresets
        next.defaultBackgroundDesignID = defaults.defaultBackgroundDesignID
    }

    private static func resetQuickAccess(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.qaoCorner = defaults.qaoCorner
        next.qaoAutoCloseSeconds = defaults.qaoAutoCloseSeconds
        next.qaoShowOnActiveDisplay = defaults.qaoShowOnActiveDisplay
        next.qaoCardSize = defaults.qaoCardSize
        next.pinAppearance = defaults.pinAppearance
    }

    private static func resetRecording(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.recording = defaults.recording
        next.afterCapture.recording = defaults.afterCapture.recording
    }

    private static func resetHistory(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.historyRetention = defaults.historyRetention
    }

    private static func resetAdvanced(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.urlsEnabled = defaults.urlsEnabled
    }

    private static func resetShortcuts(_ next: inout OCSettingsSnapshot, _ defaults: OCSettingsSnapshot) {
        next.hotkeys = defaults.hotkeys
    }
}

/// Migration from stored data to a snapshot.
///
/// Rules: missing data means first launch (defaults); a version newer than
/// this build is refused without touching the stored bytes; corrupt data is
/// refused and the caller decides whether to keep or discard it.
public enum SettingsMigration {
    public static func migrate(_ data: Data?) throws -> OCSettingsSnapshot {
        guard let data else {
            return OCSettingsSnapshot.defaults
        }
        let decoder = JSONDecoder()
        let stored: StoredSettings
        do {
            stored = try decoder.decode(StoredSettings.self, from: data)
        } catch {
            throw SettingsError.corrupt(details: String(describing: error))
        }
        if stored.schemaVersion > SettingsSchemaVersion.current {
            throw SettingsError.newerSchema(version: stored.schemaVersion)
        }
        var snapshot = stored.snapshot
        snapshot.schemaVersion = SettingsSchemaVersion.current
        return snapshot
    }

    public static func encode(_ snapshot: OCSettingsSnapshot) throws -> Data {
        var snapshot = snapshot
        snapshot.schemaVersion = SettingsSchemaVersion.current
        return try JSONEncoder().encode(StoredSettings(snapshot: snapshot))
    }
}

private struct StoredSettings: Codable {
    var snapshot: OCSettingsSnapshot

    var schemaVersion: Int {
        snapshot.schemaVersion
    }
}

/// Settings-layer failures. Stored bytes are never overwritten on failure.
public enum SettingsError: Error, Sendable, Equatable {
    case corrupt(details: String)
    case newerSchema(version: Int)
    case backendFailure(details: String)
}

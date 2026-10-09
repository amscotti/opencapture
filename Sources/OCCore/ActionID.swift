import Foundation

/// Stable identifier for a user-invocable command.
///
/// Action IDs are shared vocabulary: menus, hotkeys, URL commands, and UI
/// actions all route through the same dispatcher keyed by these values.
/// Global eligibility and any default binding are independent properties
/// owned by the dispatcher, not by the ID itself.
public struct ActionID: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String {
        rawValue
    }

    // MARK: - Application actions (available from the first launch)

    public static let about = ActionID("app.about")
    public static let quit = ActionID("app.quit")
    public static let openSettings = ActionID("app.openSettings")
    public static let showOnboarding = ActionID("app.showOnboarding")
    public static let showSettingsHotkey = ActionID("settings.show")

    // MARK: - Capture actions

    public static let captureArea = ActionID("capture.area")
    public static let captureWindow = ActionID("capture.window")
    public static let captureDisplay = ActionID("capture.display")
    public static let captureAllInOne = ActionID("capture.allInOne")
    public static let captureRetake = ActionID("capture.retake")
    public static let captureScroll = ActionID("capture.scroll")
    /// Area capture with the result copied to the clipboard (WF-02).
    public static let captureAndCopy = ActionID("capture.area.copy")
    public static let focusOverlays = ActionID("overlay.focusOverlays")
    public static let restoreLastClosed = ActionID("overlay.restoreLastClosed")

    // MARK: - Text recognition actions

    /// Opens the selection overlay in text mode: region to clipboard.
    public static let textCapture = ActionID("text.capture")
    /// Recognizes text in a user-chosen image file.
    public static let textFromFile = ActionID("text.fromFile")
    /// Recognizes text in the clipboard image.
    public static let textFromClipboard = ActionID("text.fromClipboard")

    // MARK: - Editor actions

    /// Opens the most recent capture in the annotation editor.
    public static let annotateLastCapture = ActionID("annotate.last")
    /// Opens an image or project file through the import router.
    public static let openFile = ActionID("app.openFile")

    // MARK: - History actions

    /// Opens the history browser.
    public static let showHistory = ActionID("history.show")

    // MARK: - Recording actions

    /// Starts an area recording (region selection first).
    public static let recordArea = ActionID("record.area")
    /// Starts a window recording (window picker first).
    public static let recordWindow = ActionID("record.window")
    /// Starts a full-display recording.
    public static let recordDisplay = ActionID("record.display")
    /// Stops the live recording and finalizes output.
    public static let recordStop = ActionID("record.stop")
    /// Pauses or resumes the live recording.
    public static let recordPauseResume = ActionID("record.pauseResume")
    /// Discards staged work and restarts the live recording.
    public static let recordRestart = ActionID("record.restart")
    /// Toggles microphone mute on the live recording.
    public static let recordMuteMic = ActionID("record.muteMic")
    /// Discards the live recording after confirmation.
    public static let recordDiscard = ActionID("record.discard")
    /// Toggles the live recording's camera bubble visibility.
    public static let recordToggleCamera = ActionID("record.toggleCamera")
    /// Toggles the live recording's camera fullscreen framing.
    public static let recordCameraFullscreen = ActionID("record.cameraFullscreen")
    /// Opens a movie or GIF file for import/trim.
    public static let openMovie = ActionID("movie.open")

    // MARK: - Overlay and pin actions

    /// Pins the most recent capture to the screen (WF-02).
    public static let pinLastCapture = ActionID("pins.pinLast")
    /// Temporarily hides (or re-shows) every overlay card.
    public static let hideOverlays = ActionID("overlay.hideAll")
    /// Shows every pinned screenshot.
    public static let pinsShowAll = ActionID("pins.showAll")
    /// Hides every pinned screenshot.
    public static let pinsHideAll = ActionID("pins.hideAll")
    /// Closes every pinned screenshot, removing their records.
    public static let pinsCloseAll = ActionID("pins.closeAll")
    /// Unlocks every click-through pin.
    public static let pinsUnlockAll = ActionID("pins.unlockAll")
}

/// Where a command invocation originated.
public enum CommandSource: String, Sendable, Codable {
    case menu
    case hotkey
    case url
    case automation
    case userInterface
}

/// A request to run one command through the shared dispatcher.
public struct CommandRequest: Sendable, Equatable {
    public let action: ActionID
    public let source: CommandSource
    public let issuedAt: Date

    public init(action: ActionID, source: CommandSource, issuedAt: Date = Date()) {
        self.action = action
        self.source = source
        self.issuedAt = issuedAt
    }
}

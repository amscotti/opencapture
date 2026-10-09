import AppKit
import OCCore
import OCHotkeys

/// One registered command: its identity, presentation, and policy.
struct CommandMetadata: Sendable {
    let action: ActionID
    /// Resolved display title (menus and shortcut rows).
    let title: String
    /// Tooltip or help text explaining unavailability. Nil when available.
    let disabledReason: String?
    /// Whether this command may receive a global hotkey binding.
    let globallyEligible: Bool
    /// Default global binding. Nil means unbound, which is valid.
    let defaultBinding: Shortcut?
    /// False for future commands shown disabled until they ship.
    let available: Bool

    var enabled: Bool {
        available && disabledReason == nil
    }
}

/// How a dispatch attempt resolved.
enum DispatchOutcome: Sendable, Equatable {
    /// The handler ran.
    case performed
    /// The command is not implemented yet or is otherwise unavailable.
    case unavailable(reason: String?)
    /// A live session owns the command path; only conflicting live
    /// commands report this.
    case busy
}

/// The shared command registry and dispatcher. Menus, hotkeys, and UI
/// actions route through `dispatch`; global eligibility and availability
/// live here so every surface agrees.
final class CommandCenter {
    private let entries: [ActionID: CommandMetadata]
    private var handlers: [ActionID: (CommandRequest) -> Void] = [:]

    /// True while a live capture/recording session owns platform
    /// resources. Mirrors the session owner's busy state; dispatch reports
    /// busy for conflicting live commands while set.
    var isBusy = false

    init(entries: [CommandMetadata]) {
        var map: [ActionID: CommandMetadata] = [:]
        for entry in entries {
            map[entry.action] = entry
        }
        self.entries = map
    }

    /// The default registry: implemented commands plus future capture
    /// commands shown visibly disabled until they ship.
    static func standard() -> CommandCenter {
        CommandCenter(
            entries: appEntries + captureEntries + recordingEntries + textEntries + overlayEntries
                + workflowEntries)
    }

    private static var appEntries: [CommandMetadata] {
        [
            CommandMetadata(
                action: .showSettingsHotkey, title: OCAppStrings.showSettings,
                disabledReason: nil, globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .openSettings, title: OCAppStrings.settings,
                disabledReason: nil, globallyEligible: false, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .showOnboarding, title: OCAppStrings.showOnboarding,
                disabledReason: nil, globallyEligible: false, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .about, title: OCAppStrings.about,
                disabledReason: nil, globallyEligible: false, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .quit, title: OCAppStrings.quit,
                disabledReason: nil, globallyEligible: false, defaultBinding: nil, available: true),
        ]
    }

    private static var captureEntries: [CommandMetadata] {
        [
            CommandMetadata(
                action: .captureArea, title: OCAppStrings.captureArea,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .captureWindow, title: OCAppStrings.captureWindow,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .captureDisplay, title: OCAppStrings.captureDisplay,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .captureScroll, title: OCAppStrings.captureScroll,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .captureAllInOne, title: OCAppStrings.captureAllInOne,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .captureRetake, title: OCAppStrings.captureRetake,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .captureAndCopy, title: OCAppStrings.captureAndCopy,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
        ]
    }

    private static var recordingEntries: [CommandMetadata] {
        [
            CommandMetadata(
                action: .recordArea, title: OCAppStrings.recordArea,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordWindow, title: OCAppStrings.recordWindow,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordDisplay, title: OCAppStrings.recordDisplay,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordStop, title: OCAppStrings.recordStop,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordPauseResume, title: OCAppStrings.recordPauseResume,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordRestart, title: OCAppStrings.recordRestart,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordMuteMic, title: OCAppStrings.recordMuteMic,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordDiscard, title: OCAppStrings.recordDiscard,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordToggleCamera, title: OCAppStrings.recordToggleCamera,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .recordCameraFullscreen, title: OCAppStrings.recordCameraFullscreen,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
        ]
    }

    private static var textEntries: [CommandMetadata] {
        [
            CommandMetadata(
                action: .textCapture, title: OCAppStrings.textCapture,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .textFromFile, title: OCAppStrings.textFromFile,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .textFromClipboard, title: OCAppStrings.textFromClipboard,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
        ]
    }

    private static var overlayEntries: [CommandMetadata] {
        [
            CommandMetadata(
                action: .focusOverlays, title: OCAppStrings.focusOverlays,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .restoreLastClosed, title: OCAppStrings.restoreLastClosed,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .annotateLastCapture, title: OCAppStrings.annotateLastCapture,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .openFile, title: OCAppStrings.openFile,
                disabledReason: nil,
                globallyEligible: false, defaultBinding: nil, available: true),
        ]
    }

    private static var workflowEntries: [CommandMetadata] {
        [
            CommandMetadata(
                action: .showHistory, title: OCAppStrings.showHistory,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .hideOverlays, title: OCAppStrings.hideOverlays,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .pinsShowAll, title: OCAppStrings.pinsShowAll,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .pinsHideAll, title: OCAppStrings.pinsHideAll,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .pinsCloseAll, title: OCAppStrings.pinsCloseAll,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .pinsUnlockAll, title: OCAppStrings.pinsUnlockAll,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
            CommandMetadata(
                action: .pinLastCapture, title: OCAppStrings.pinLastCapture,
                disabledReason: nil,
                globallyEligible: true, defaultBinding: nil, available: true),
        ]
    }

    func metadata(for action: ActionID) -> CommandMetadata? {
        entries[action]
    }

    /// Actions eligible for global hotkeys, for the Shortcuts pane and
    /// hotkey activation.
    var globallyEligibleActions: [ActionID] {
        entries.values.filter { $0.globallyEligible && $0.available }.map { $0.action }
    }

    func on(_ action: ActionID, perform handler: @escaping (CommandRequest) -> Void) {
        handlers[action] = handler
    }

    /// Routes one command request. Conflicting live commands report busy
    /// while a session owns the path; independent commands stay usable.
    func dispatch(_ request: CommandRequest) -> DispatchOutcome {
        guard let entry = entries[request.action], entry.enabled else {
            return .unavailable(reason: entries[request.action]?.disabledReason)
        }
        if isBusy && isLiveCommand(request.action) {
            return .busy
        }
        guard let handler = handlers[request.action] else {
            return .unavailable(reason: nil)
        }
        handler(request)
        return .performed
    }

    /// Live commands conflict with an owned session: only one
    /// capture selection runs at a time. Overlay focus and restore are
    /// independent and stay usable during a session, as are the
    /// recording transport commands — they operate on the live run
    /// rather than starting a conflicting one.
    private func isLiveCommand(_ action: ActionID) -> Bool {
        action == .captureArea || action == .captureWindow || action == .captureDisplay
            || action == .captureScroll || action == .captureAllInOne || action == .captureRetake
            || action == .captureAndCopy
            || action == .textCapture || action == .textFromFile || action == .textFromClipboard
            || action == .recordArea || action == .recordWindow || action == .recordDisplay
    }
}

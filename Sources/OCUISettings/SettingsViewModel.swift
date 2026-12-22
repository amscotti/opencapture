import AppKit
import Foundation
import OCCore
import OCDesign
import OCHotkeys
import OCPlatform
import OCSettings
import Observation
import UniformTypeIdentifiers

/// Notice level for shortcut diagnostics. Text is never color-alone: the
/// Shortcuts pane pairs each level with a distinct symbol.
public enum ShortcutNoticeLevel: Sendable, Equatable {
    case success
    case info
    case warning
    case error
}

/// One shortcut diagnostic bound to an action row. Reserved-system
/// notices offer a System Settings link for manual OS remapping; the app
/// never disables or remaps system shortcuts itself.
public struct ShortcutNotice: Sendable, Equatable {
    public let level: ShortcutNoticeLevel
    public let text: String
    public let showsSystemSettingsLink: Bool

    public init(level: ShortcutNoticeLevel, text: String, showsSystemSettingsLink: Bool = false) {
        self.level = level
        self.text = text
        self.showsSystemSettingsLink = showsSystemSettingsLink
    }
}

/// Display titles for globally rebindable commands. Known actions resolve
/// to catalog copy; unknown future actions fall back to their raw ID so a
/// registry addition never renders blank.
public enum ShortcutTitles {
    public static func title(for action: ActionID) -> String {
        titles[action] ?? action.rawValue
    }

    /// Resolved per call (locale changes apply without a restart).
    private static var titles: [ActionID: String] {
        [
            .showSettingsHotkey: OCUIStrings.showSettingsTitle,
            .captureArea: OCUIStrings.captureAreaTitle,
            .captureWindow: OCUIStrings.captureWindowTitle,
            .captureDisplay: OCUIStrings.captureDisplayTitle,
            .captureAllInOne: OCUIStrings.captureAllInOneTitle,
            .captureRetake: OCUIStrings.captureRetakeTitle,
            .captureScroll: OCUIStrings.captureScrollTitle,
            .textCapture: OCUIStrings.textCaptureTitle,
            .textFromFile: OCUIStrings.textFromFileTitle,
            .textFromClipboard: OCUIStrings.textFromClipboardTitle,
            .focusOverlays: OCUIStrings.focusOverlaysTitle,
            .restoreLastClosed: OCUIStrings.restoreLastClosedTitle,
            .annotateLastCapture: OCUIStrings.annotateLastTitle,
            .showHistory: OCUIStrings.showHistoryTitle,
            .hideOverlays: OCUIStrings.hideOverlaysTitle,
            .pinsShowAll: OCUIStrings.pinsShowAllTitle,
            .pinsHideAll: OCUIStrings.pinsHideAllTitle,
            .pinsCloseAll: OCUIStrings.pinsCloseAllTitle,
            .pinsUnlockAll: OCUIStrings.pinsUnlockAllTitle,
            .recordArea: OCUIStrings.recordAreaTitle,
            .recordWindow: OCUIStrings.recordWindowTitle,
            .recordDisplay: OCUIStrings.recordDisplayTitle,
            .recordStop: OCUIStrings.recordStopTitle,
            .recordPauseResume: OCUIStrings.recordPauseResumeTitle,
            .recordRestart: OCUIStrings.recordRestartTitle,
            .recordMuteMic: OCUIStrings.recordMuteMicTitle,
            .recordDiscard: OCUIStrings.recordDiscardTitle,
            .recordToggleCamera: OCUIStrings.recordToggleCameraTitle,
            .recordCameraFullscreen: OCUIStrings.recordCameraFullscreenTitle,
        ]
    }
}

/// Status-chip text and icon for each permission state (never color-alone).
public enum PermissionChipText {
    public static func text(for status: PermissionStatus) -> String {
        switch status {
        case .granted: return OCUIStrings.statusGranted
        case .denied: return OCUIStrings.statusDenied
        case .requestNeeded: return OCUIStrings.statusNeeded
        case .unknown: return OCUIStrings.statusUnknown
        case .unavailable: return OCUIStrings.statusUnavailable
        }
    }

    public static func symbol(for status: PermissionStatus) -> String {
        switch status {
        case .granted: return "checkmark.circle.fill"
        case .denied: return "xmark.circle.fill"
        case .requestNeeded: return "exclamationmark.circle.fill"
        case .unknown: return "questionmark.circle"
        case .unavailable: return "minus.circle"
        }
    }
}

/// Titles, explanations, icons, and requirements for permission cards.
public enum PermissionCardText {
    public static func title(for kind: PermissionKind) -> String {
        switch kind {
        case .screenRecording: return OCUIStrings.screenTitle
        case .microphone: return OCUIStrings.micTitle
        case .camera: return OCUIStrings.cameraTitle
        case .inputMonitoring: return OCUIStrings.inputMonitoringTitle
        case .accessibility: return OCUIStrings.accessibilityTitle
        }
    }

    public static func why(for kind: PermissionKind) -> String {
        switch kind {
        case .screenRecording: return OCUIStrings.screenWhy
        case .microphone: return OCUIStrings.micWhy
        case .camera: return OCUIStrings.cameraWhy
        case .inputMonitoring: return OCUIStrings.inputMonitoringWhy
        case .accessibility: return OCUIStrings.accessibilityWhy
        }
    }

    public static func symbol(for kind: PermissionKind) -> String {
        switch kind {
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .microphone: return "mic.fill"
        case .camera: return "camera.fill"
        case .inputMonitoring: return "keyboard"
        case .accessibility: return "accessibility"
        }
    }

    public static func isRequired(for kind: PermissionKind) -> Bool {
        kind == .screenRecording
    }

    public static func requirementLabel(for kind: PermissionKind) -> String {
        isRequired(for: kind) ? OCUIStrings.permissionRequired : OCUIStrings.permissionOptional
    }

    public static func settingsPane(for kind: PermissionKind) -> SystemSettingsPane {
        SystemSettingsPane.forPermission(kind)
    }
}

/// Builds drag payloads for dragging the app bundle into System Settings.
public enum PermissionDragPayload {
    public static func itemProvider(for bundleURL: URL) -> NSItemProvider {
        NSItemProvider(object: bundleURL as NSURL)
    }
}

/// View model behind preferences and onboarding. All service calls are
/// explicit user actions or appear/activation refreshes; nothing polls.
@Observable
@MainActor
public final class SettingsViewModel {
    public private(set) var snapshot: OCSettingsSnapshot
    public private(set) var permissions: PermissionSnapshot?
    public private(set) var bindings: [ActionID: Shortcut] = [:]
    public private(set) var loginState: LaunchAtLoginState = .unknown
    public private(set) var notices: [ActionID: ShortcutNotice] = [:]
    public var presentedError: PresentedError?
    public let toastCenter = ToastCenter()
    public let eligibleHotkeys: [ActionID]
    /// Background design listing injected by the app (the settings UI
    /// never imports the background engine). Empty until injected.
    public var backgroundDesigns: [BackgroundDesignChoice] = []
    /// History/Advanced pane actions injected by the app. Nil until
    /// the app wires the history and pin engines.
    public var workflowActions: WorkflowPaneActions?
    /// Pane requested from outside (local URL settings links). The
    /// root view selects it and clears the request.
    public var requestedPane: SettingsPane?

    private let settings: SettingsStore
    private let permissionService: PermissionService
    private let hotkeys: HotkeyController
    private let login: any LaunchAtLoginBackend

    public init(
        settings: SettingsStore,
        permissionService: PermissionService,
        hotkeys: HotkeyController,
        login: any LaunchAtLoginBackend,
        eligibleHotkeys: [ActionID] = [ActionID.showSettingsHotkey]
    ) {
        self.settings = settings
        self.permissionService = permissionService
        self.hotkeys = hotkeys
        self.login = login
        self.eligibleHotkeys = eligibleHotkeys
        self.snapshot = OCSettingsSnapshot.defaults
    }

    /// Consumes a pending pane request after the root view selects it.
    public func consumeRequestedPane() {
        requestedPane = nil
    }

    /// Reloads every mirrored value. Called on appear and on activation.
    public func refreshAll() async {
        snapshot = await settings.current()
        permissions = await permissionService.refresh()
        bindings = hotkeys.currentBindings()
        loginState = login.currentState()
    }

    // MARK: - General

    public func setLaunchAtLogin(_ enabled: Bool) async {
        do {
            try login.setEnabled(enabled)
        } catch let error as OCError {
            presentedError = ErrorPresentation.present(error)
            loginState = login.currentState()
            return
        } catch {
            presentedError = ErrorPresentation.present(
                OCError(code: .internalInvariant, details: ["underlying": String(describing: error)]))
            loginState = login.currentState()
            return
        }
        loginState = login.currentState()
        let observedEnabled = loginState == .enabled
        await persist { $0.launchAtLogin = observedEnabled }
    }

    public func setMenuBarIconHidden(_ hidden: Bool) async {
        await persist { $0.menuBarIconHidden = hidden }
    }

    public func setSoundsEnabled(_ enabled: Bool) async {
        await persist { $0.soundsEnabled = enabled }
    }

    public func resetPane(_ pane: SettingsPane) async {
        do {
            try await settings.resetPane(pane)
        } catch {
            presentedError = ErrorPresentation.present(
                OCError(code: .internalInvariant, details: ["underlying": String(describing: error)]))
            return
        }
        if pane == .shortcuts {
            do {
                try await hotkeys.resetAll()
            } catch {
                presentedError = ErrorPresentation.present(
                    OCError(code: .internalInvariant, details: ["underlying": String(describing: error)]))
            }
            notices = [:]
        }
        snapshot = await settings.current()
        bindings = hotkeys.currentBindings()
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Screenshots and Quick Access

    /// Applies a settings mutation through the normal persist path.
    public func update(_ mutate: @Sendable (inout OCSettingsSnapshot) -> Void) async {
        await persist(mutate)
    }

    public func resetCounter() async {
        await persist { $0.counterNext = $0.counterStart }
    }

    /// Opens a folder picker for the default save location. A chosen
    /// folder persists as a path; cancelling keeps the current value.
    public func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await persist { $0.saveFolderPath = url.path }
            }
        }
    }

    public func useDefaultSaveFolder() async {
        await persist { $0.saveFolderPath = nil }
    }

    /// Opens an image picker for the custom window background. The
    /// chosen file path persists; cancelling keeps the current value.
    public func chooseCustomBackground() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .bmp]
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await persist { $0.windowFraming.background = .customImage(path: url.path) }
            }
        }
    }

    // MARK: - Shortcuts

    public func rebind(action: ActionID, to candidate: Shortcut?) async {
        let outcome = await hotkeys.rebind(action: action, to: candidate)
        bindings = hotkeys.currentBindings()
        notices[action] = notice(for: outcome, action: action, candidate: candidate)
    }

    public func availability(of candidate: Shortcut, for action: ActionID) -> HotkeyAvailability {
        hotkeys.availability(of: candidate, for: action)
    }

    // MARK: - Onboarding and permissions

    public var appBundleURL: URL {
        Bundle.main.bundleURL
    }

    public func refreshPermissions() async {
        permissions = await permissionService.refresh()
    }

    public func requestPermission(_ kind: PermissionKind) async {
        permissions = await permissionService.request(kind)
    }

    public func openSystemSettings(_ pane: SystemSettingsPane) {
        SystemSettingsLinks.open(pane)
    }

    public func revealAppInFinder() {
        revealInFinder(appBundleURL)
    }

    public func copyAppPathToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(appBundleURL.path, forType: .string)
        toastCenter.show(OCUIStrings.appPathCopied)
    }

    /// Maps a presented error's stable ID to its System Settings recovery pane.
    public static func systemSettingsPane(forErrorID id: String) -> SystemSettingsPane {
        switch id {
        case OCError.Code.launchAtLoginFailed.rawValue:
            return .loginItems
        case OCError.Code.scrollDriverUnavailable.rawValue:
            return .accessibility
        default:
            return .screenRecording
        }
    }

    public func completeOnboarding() async {
        await persist { $0.hasCompletedOnboarding = true }
    }

    // MARK: - Private

    private func persist(_ mutate: @Sendable (inout OCSettingsSnapshot) -> Void) async {
        do {
            try await settings.update(mutate)
        } catch {
            presentedError = ErrorPresentation.present(
                OCError(code: .internalInvariant, details: ["underlying": String(describing: error)]))
            return
        }
        snapshot = await settings.current()
    }

    private func notice(for outcome: RebindOutcome, action: ActionID, candidate: Shortcut?) -> ShortcutNotice {
        switch outcome {
        case .applied:
            if candidate == nil {
                return ShortcutNotice(level: .info, text: OCUIStrings.noticeCleared)
            }
            return ShortcutNotice(
                level: .success,
                text: String(format: OCUIStrings.noticeApplied, candidate?.displayString ?? ""))
        case .rejected(let validation):
            switch validation {
            case .valid:
                return ShortcutNotice(level: .info, text: OCUIStrings.noticeCleared)
            case .missingRequiredModifier:
                return ShortcutNotice(level: .warning, text: OCUIStrings.noticePolicy)
            case .reservedSystem(let shortcutID):
                return ShortcutNotice(
                    level: .warning,
                    text: String(format: OCUIStrings.noticeReserved, shortcutID),
                    showsSystemSettingsLink: true)
            case .duplicateOf(let owner):
                return ShortcutNotice(
                    level: .warning,
                    text: String(format: OCUIStrings.noticeDuplicate, ShortcutTitles.title(for: owner)))
            }
        case .registrationFailed(let error, let kept):
            return registrationNotice(error: error, kept: kept, candidate: candidate)
        case .persistenceFailed(let details, _):
            return ShortcutNotice(
                level: .error,
                text: String(format: OCUIStrings.noticeNotSaved, details))
        }
    }

    private func registrationNotice(error: HotkeyError, kept: Shortcut?, candidate: Shortcut?) -> ShortcutNotice {
        if error.meaning == .alreadyRegistered {
            if kept == nil {
                return ShortcutNotice(
                    level: .error,
                    text: String(
                        format: OCUIStrings.noticeOccupiedUnbound, candidate?.displayString ?? ""))
            }
            return ShortcutNotice(
                level: .error,
                text: String(format: OCUIStrings.noticeOccupied, candidate?.displayString ?? ""))
        }
        if kept == nil {
            return ShortcutNotice(
                level: .error,
                text: String(format: OCUIStrings.noticeFailedUnbound, String(error.status)))
        }
        return ShortcutNotice(
            level: .error,
            text: String(format: OCUIStrings.noticeFailed, String(error.status)))
    }
}

import AppKit
import Foundation

/// A System Settings destination for permission recovery. Deep links are
/// best-effort: Apple renames anchors across releases, so every open
/// falls back toward the Privacy root and finally reports failure.
public enum SystemSettingsPane: Sendable, Equatable {
    case screenRecording
    case microphone
    case camera
    case inputMonitoring
    case accessibility
    case privacyRoot
    case keyboardShortcuts
    case loginItems

    /// Maps a permission kind to its System Settings pane.
    public static func forPermission(_ kind: PermissionKind) -> SystemSettingsPane {
        switch kind {
        case .screenRecording: return .screenRecording
        case .microphone: return .microphone
        case .camera: return .camera
        case .inputMonitoring: return .inputMonitoring
        case .accessibility: return .accessibility
        }
    }

    /// Ordered deep-link attempts, most specific first.
    public var candidateURLs: [URL] {
        switch self {
        case .keyboardShortcuts:
            return [
                "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
                "x-apple.systempreferences:",
            ].compactMap(URL.init(string:))
        case .loginItems:
            return [
                "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
                "x-apple.systempreferences:",
            ].compactMap(URL.init(string:))
        case .privacyRoot:
            return [
                "x-apple.systempreferences:com.apple.preference.security?Privacy",
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
            ].compactMap(URL.init(string:))
        case .screenRecording, .microphone, .camera, .inputMonitoring, .accessibility:
            let anchor: String
            switch self {
            case .screenRecording: anchor = "Privacy_ScreenCapture"
            case .microphone: anchor = "Privacy_Microphone"
            case .camera: anchor = "Privacy_Camera"
            case .inputMonitoring: anchor = "Privacy_ListenEvent"
            case .accessibility: anchor = "Privacy_Accessibility"
            default: anchor = "Privacy"
            }
            // Classic `preference.security` opens the exact sub-pane reliably
            // across macOS 14–26 (including cold launch on macOS 26.6); keep
            // the modern extension URI behind it as a fallback.
            return [
                "x-apple.systempreferences:com.apple.preference.security?\(anchor)",
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)",
                "x-apple.systempreferences:com.apple.preference.security?Privacy",
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
            ].compactMap(URL.init(string:))
        }
    }
}

/// Opens System Settings panes with fallback. Returns the URL that opened,
/// or nil when every attempt failed.
public enum SystemSettingsLinks {
    /// URL opened first for `pane`, for tests and diagnostics.
    public static func primaryURL(for pane: SystemSettingsPane) -> URL? {
        pane.candidateURLs.first
    }

    @MainActor
    @discardableResult
    public static func open(
        _ pane: SystemSettingsPane,
        workspace: NSWorkspace = .shared
    ) -> URL? {
        for url in pane.candidateURLs where workspace.open(url) {
            return url
        }
        return nil
    }
}

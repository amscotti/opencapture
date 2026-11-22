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
        default:
            let anchors: [String]
            switch self {
            case .screenRecording:
                anchors = ["Privacy_ScreenCapture", "Privacy"]
            case .microphone:
                anchors = ["Privacy_Microphone", "Privacy"]
            case .camera:
                anchors = ["Privacy_Camera", "Privacy"]
            case .inputMonitoring:
                anchors = ["Privacy_ListenEvent", "Privacy"]
            case .accessibility:
                anchors = ["Privacy_Accessibility", "Privacy"]
            case .privacyRoot:
                anchors = ["Privacy"]
            case .keyboardShortcuts, .loginItems:
                anchors = []
            }
            return anchors.compactMap { anchor in
                URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
            }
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

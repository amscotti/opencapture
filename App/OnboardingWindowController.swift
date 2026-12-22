import AppKit
import OCUISettings
import SwiftUI

/// Hosts first-launch onboarding in a standard window. Shown explicitly on
/// first launch and from the menu; never presented passively.
final class OnboardingWindowController: NSWindowController {
    convenience init(model: SettingsViewModel, onOpenSettings: @escaping () -> Void) {
        let view = OnboardingView(model: model, onOpenSettings: onOpenSettings)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.center()
        window.contentView = NSHostingView(rootView: view)
        window.title = OCUIStrings.onboardingTitle
        window.isReleasedWhenClosed = false
        self.init(window: window)
    }

    func show() {
        window?.center()
        showWindow(nil)
        // Prevent AppKit from placing an initial focus ring on the first
        // toolbar button (Refresh Status) when opening Welcome.
        window?.makeFirstResponder(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

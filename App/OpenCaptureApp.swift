import AppKit
import OCCore
import OCUISettings
import SwiftUI

/// Menu-bar app entry. The delegate owns the status item, services, and
/// command wiring; the only SwiftUI scene is Settings, opened explicitly
/// from the menu, the global hotkey, or app reopen.
@main
struct OpenCaptureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    init() {
        OCLog.app.info("OpenCapture launched")
    }

    var body: some Scene {
        Settings {
            PreferencesRootView(model: delegate.sharedModel)
        }
    }
}

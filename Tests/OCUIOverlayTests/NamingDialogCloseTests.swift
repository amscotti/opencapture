import AppKit
import CoreGraphics
import Foundation
import OCCapture
import OCCore
import OCExport
import OCPlatform
import OCUIOverlay
import TestSupport
import Testing

@Suite struct NamingDialogCloseTests {
    @Test @MainActor func windowCloseDiscardsAskForNameDialog() {
        let controller = NamingDialogController()
        var outcomes: [NamingOutcome] = []
        controller.show(style: .askForName, initialName: "Shot") { outcomes.append($0) }
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(outcomes == [.discard])
        // A second close must not double-deliver the result.
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(outcomes == [.discard])
    }

    @Test @MainActor func windowCloseCancelsRenameDialog() {
        let controller = NamingDialogController()
        var outcomes: [NamingOutcome] = []
        controller.show(style: .rename, initialName: "Shot.png") { outcomes.append($0) }
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(outcomes == [.cancel])
    }
}

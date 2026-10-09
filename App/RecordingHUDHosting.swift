import AppKit
import OCCore
import OCUIRecording
import SwiftUI

/// Hosts the floating recording controls in a non-activating panel
/// positioned per preferences. The panel floats above the recorded
/// content and is excluded from capture by window ID, so the
/// controls never appear in the output.
@MainActor
final class RecordingHUDController {
    private var panel: NSPanel?
    private var position: RecordingHUDPosition = .bottomRight
    private var displayBounds: CGRect?

    var visibleFrame: CGRect? {
        panel?.isVisible == true ? panel?.frame : nil
    }

    var windowNumber: UInt32? {
        panel.map { UInt32(max($0.windowNumber, 0)) }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show(model: RecordingHUDModel, position: RecordingHUDPosition, within bounds: CGRect? = nil) {
        self.position = position
        displayBounds = bounds ?? NSScreen.main?.visibleFrame
        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 48),
                styleMask: [.nonactivatingPanel, .fullSizeContentView],
                backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
            self.panel = panel
        }
        guard let panel else {
            return
        }
        panel.contentView = NSHostingView(rootView: RecordingHUDView(model: model))
        place(panel)
        panel.orderFrontRegardless()
    }

    func reposition(_ position: RecordingHUDPosition) {
        self.position = position
        if let panel {
            place(panel)
        }
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func place(_ panel: NSPanel) {
        guard let bounds = displayBounds else {
            panel.center()
            return
        }
        panel.setFrameOrigin(
            RecordingPanelPlacement.frame(size: panel.frame.size, position: position, bounds: bounds).origin)
    }
}

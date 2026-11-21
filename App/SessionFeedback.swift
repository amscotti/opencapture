import AppKit
import OCCore
import OCDesign
import OCPlatform
import OCSettings
import SwiftUI

/// Floating toast window near the Quick Access corner. Non-activating;
/// one toast at a time with timed auto-dismiss.
@MainActor
final class ToastWindowController {
    private var panel: NSPanel?
    private var generation = 0

    var visibleFrame: CGRect? {
        guard let panel, panel.isVisible else { return nil }
        return panel.frame
    }

    var windowNumber: UInt32? {
        guard let panel, panel.isVisible else { return nil }
        return UInt32(bitPattern: Int32(truncatingIfNeeded: panel.windowNumber))
    }

    func show(_ message: String, style: ToastStyle = .confirmation, near corner: QAOCornerPosition) {
        generation += 1
        let shown = generation
        let item = ToastItem(message: message, style: style)
        let hosting = NSHostingView(
            rootView: ToastView(item: item) { [weak self] in self?.hide() }
                .frame(minWidth: OCDesignTokens.Toast.minWidth, maxWidth: OCDesignTokens.Toast.maxWidth))
        // AppKit owns the panel frame. SwiftUI may provide its ideal
        // content size, but must not rewrite the window's min/max bounds
        // during a display cycle (that recurses with glass-backed pills).
        hosting.sizingOptions = [.intrinsicContentSize]
        let panel = ensurePanel()
        panel.contentView = hosting
        let size = hosting.fittingSize
        panel.setContentSize(size)
        panel.setFrameOrigin(corner.toastOrigin(panelSize: panel.frame.size))
        panel.orderFrontRegardless()
        // Non-key panels never move VoiceOver focus: post the toast as
        // an announcement so keyboard-only users hear the completion
        // (§3.7 overlays announce completion).
        NSAccessibility.post(
            element: panel, notification: .announcementRequested,
            userInfo: [.announcement: message])
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.generation == shown {
                self?.hide()
            }
        }
    }

    func hide() {
        generation += 1
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        self.panel = panel
        return panel
    }
}

/// Toast anchor near a QAO corner on a display frame.
struct QAOCornerPosition {
    let corner: QAOCorner
    let displayFrame: CGRect
    var cardFrame: CGRect?

    func toastOrigin(panelSize: CGSize) -> NSPoint {
        let margin = CGFloat(OCDesignTokens.Geometry.paddingL)
        let gap = CGFloat(OCDesignTokens.Geometry.paddingS)
        let usable = displayFrame.insetBy(dx: margin, dy: margin)
        let anchor = cardFrame ?? CGRect(origin: usable.origin, size: .zero)
        let origin: CGPoint
        switch corner {
        case .topLeft:
            origin = CGPoint(
                x: cardFrame?.minX ?? usable.minX,
                y: cardFrame == nil ? usable.maxY - panelSize.height : anchor.minY - gap - panelSize.height)
        case .topRight:
            origin = CGPoint(
                x: (cardFrame?.maxX ?? usable.maxX) - panelSize.width,
                y: cardFrame == nil ? usable.maxY - panelSize.height : anchor.minY - gap - panelSize.height)
        case .bottomLeft:
            origin = CGPoint(x: cardFrame?.minX ?? usable.minX, y: cardFrame == nil ? usable.minY : anchor.maxY + gap)
        case .bottomRight:
            origin = CGPoint(
                x: (cardFrame?.maxX ?? usable.maxX) - panelSize.width,
                y: cardFrame == nil ? usable.minY : anchor.maxY + gap)
        }
        return CGPoint(
            x: min(max(origin.x, usable.minX), max(usable.maxX - panelSize.width, usable.minX)),
            y: min(max(origin.y, usable.minY), max(usable.maxY - panelSize.height, usable.minY)))
    }
}

/// Session toasts near the Quick Access corner.
extension SessionController {
    func toastNearQAO(_ message: String, style: ToastStyle = .confirmation) {
        Task {
            let snapshot = await settings.current()
            let frames = snapshots.isEmpty ? displays.currentSnapshots() : snapshots
            let cardWindow = qaoController.isVisible ? qaoController.anchorView?.window : nil
            let frame = cardWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frames.first?.frame ?? .zero
            toast.show(
                message, style: style,
                near: QAOCornerPosition(corner: snapshot.qaoCorner, displayFrame: frame, cardFrame: cardWindow?.frame))
        }
    }
}

/// Capture-flow error alerts: what happened, what to do next, and Copy
/// details — never a bare error code. Cancellation is silent.
@MainActor
enum AlertPresenter {
    static func show(_ error: OCError) {
        if error.code == .captureCancelled {
            return
        }
        let presented = ErrorPresentation.present(error)
        let alert = NSAlert()
        alert.messageText = presented.title
        alert.informativeText = presented.message
        alert.alertStyle = .warning
        alert.addButton(withTitle: copyDetailsTitle)
        // Every declared recovery renders its affordance; retry simply
        // dismisses so the user can repeat the action from its source.
        if error.recovery != nil, let label = recoveryButtonTitle(error.recovery) {
            alert.addButton(withTitle: label)
        }
        alert.addButton(withTitle: okTitle)
        NSApplication.shared.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(presented.detailsSummary, forType: .string)
        } else if response == .alertSecondButtonReturn, error.recovery != nil {
            if error.recovery == .openSettings {
                let pane: SystemSettingsPane
                switch error.code {
                case .scrollDriverUnavailable:
                    pane = .accessibility
                case .launchAtLoginFailed:
                    pane = .loginItems
                default:
                    pane = .screenRecording
                }
                SystemSettingsLinks.open(pane)
            }
        }
    }

    private static var copyDetailsTitle: String {
        OCDesignBundle.bundle.localizedString(forKey: "common.copyDetails", value: "Copy details", table: nil)
    }

    private static func recoveryButtonTitle(_ recovery: OCError.Recovery?) -> String? {
        guard let recovery else {
            return nil
        }
        let key: String
        let fallback: String
        switch recovery {
        case .retry:
            key = "common.retry"
            fallback = "Try Again"
        case .chooseDifferentLocation:
            key = "common.chooseDifferentLocation"
            fallback = "Choose Another Location"
        case .openSettings:
            key = "common.openSettings"
            fallback = "Open System Settings"
        case .reportIssue:
            key = "common.reportIssue"
            fallback = "Report Issue"
        }
        let resolved = OCDesignBundle.bundle.localizedString(forKey: key, value: nil, table: nil)
        return resolved == key ? fallback : resolved
    }

    private static var okTitle: String {
        OCDesignBundle.bundle.localizedString(forKey: "common.ok", value: "OK", table: nil)
    }
}

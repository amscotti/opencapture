import AppKit
import SwiftUI

/// One reusable floating panel hosting a SwiftUI view: scroll setup,
/// scroll progress, countdown, and text results all present through
/// this controller. Activating (key-capable) so buttons and text
/// fields work; closed programmatically when its flow resolves.
@MainActor
public final class FloatingPanelController<Content: View> {
    private var panel: NSPanel?
    private var delegate: PanelDelegate?
    public var onClose: (() -> Void)?

    public init() {}

    public func show(content: Content, size: NSSize, title: String = "", avoiding region: CGRect? = nil) {
        // Callers install the current flow's close callback before show.
        // Replacing the window must not clear that callback.
        dismissWindow()
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false)
        panel.contentView = hosting
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.title = title
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let screen =
            region.flatMap { selected in NSScreen.screens.first { $0.frame.intersects(selected) } }
            ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let frame = PanelPlacement.frame(size: panel.frame.size, in: screen.visibleFrame, avoiding: region)
            panel.setFrame(frame, display: false)
        } else {
            panel.center()
        }
        let delegate = PanelDelegate { [weak self] in self?.closed() }
        panel.delegate = delegate
        self.delegate = delegate
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    public var windowNumber: UInt32? {
        panel.map { UInt32(max($0.windowNumber, 0)) }
    }

    /// Actual displayed bounds for target routing and collision avoidance.
    public var visibleFrame: CGRect? {
        guard let panel, panel.isVisible else { return nil }
        return panel.frame
    }

    public func dismiss() {
        onClose = nil
        dismissWindow()
    }

    private func dismissWindow() {
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        delegate = nil
    }

    private func closed() {
        let callback = onClose
        onClose = nil
        panel?.delegate = nil
        panel = nil
        delegate = nil
        callback?()
    }
}

private final class PanelDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        _ = notification
        onClose()
    }
}

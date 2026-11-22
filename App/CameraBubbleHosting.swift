import AppKit
import OCCore
import OCUIRecording
import SwiftUI

/// Hosts the live camera bubble in a non-activating panel: the
/// on-screen monitor for the camera track (REC-06). The panel is
/// draggable, resizable (the model clamps the width), and excluded
/// from capture by window ID, so the monitor never appears in the
/// output. Hovering reveals the fullscreen affordance.
@MainActor
final class CameraBubbleController {
    private var panel: NSPanel?
    private var model: CameraBubbleModel?
    private var resizeObserver: NSObjectProtocol?
    private var moveObserver: NSObjectProtocol?
    private var displayBounds: CGRect?
    /// Fired with the panel's screen frame on every drag/resize so
    /// the export camera placement can follow the monitor (REC-06).
    var onFrameChange: ((NSRect) -> Void)?

    var windowNumber: UInt32? {
        panel.map { UInt32(max($0.windowNumber, 0)) }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var visibleFrame: CGRect? {
        panel?.isVisible == true ? panel?.frame : nil
    }

    /// Shows the bubble for `model`, creating the panel on first use.
    func show(
        model: CameraBubbleModel, within bounds: CGRect? = nil, position: RecordingBubblePosition = .bottomRight
    ) {
        self.model = model
        displayBounds = bounds ?? NSScreen.main?.visibleFrame
        if panel == nil {
            panel = makePanel()
        }
        guard let panel else {
            return
        }
        applyFraming(panel, model: model)
        model.usesHostWindowDrag = true
        model.onDrag = { [weak self] translation in
            guard let self, let panel = self.panel else {
                return
            }
            let moved = panel.frame.offsetBy(dx: translation.dx, dy: -translation.dy)
            let clamped = self.displayBounds.map { RecordingPanelPlacement.clamped(moved, to: $0) } ?? moved
            panel.setFrameOrigin(clamped.origin)
        }
        panel.contentView = makeHostingView(model: model)
        panel.setContentSize(contentSize(for: model))
        place(panel, position: position)
        panel.orderFrontRegardless()
    }

    /// Re-shows a previously configured bubble (camera toggled back on).
    func show() {
        guard let panel, let model else {
            return
        }
        panel.contentView = makeHostingView(model: model)
        panel.orderFrontRegardless()
    }

    private func makeHostingView(model: CameraBubbleModel) -> NSHostingView<CameraBubbleView> {
        let hosting = CameraBubbleHostingView(rootView: CameraBubbleView(model: model))
        hosting.sizingOptions = []
        return hosting
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 160),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.contentMinSize = NSSize(width: CameraBubbleModel.minSize, height: 54)
        panel.contentMaxSize = NSSize(width: CameraBubbleModel.maxSize, height: CameraBubbleModel.maxSize)
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncSizeFromPanel() }
        }
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel else {
                    return
                }
                self.onFrameChange?(panel.frame)
            }
        }
        return panel
    }

    private func applyFraming(_ panel: NSPanel, model: CameraBubbleModel) {
        panel.contentAspectRatio =
            switch model.shape {
            case .rectangle: NSSize(width: 16, height: 9)
            case .circle, .square: NSSize(width: 1, height: 1)
            }
    }

    private func contentSize(for model: CameraBubbleModel) -> NSSize {
        let width = model.size
        let height = model.shape == .rectangle ? width * 9 / 16 : width
        return NSSize(width: width, height: height)
    }

    /// Pushes a panel resize back into the model (clamped), so the
    /// rendered bubble always matches its window.
    private func syncSizeFromPanel() {
        guard let panel, let model else {
            return
        }
        model.setSize(panel.contentLayoutRect.width)
        onFrameChange?(panel.frame)
    }

    private func place(_ panel: NSPanel, position: RecordingBubblePosition) {
        guard let bounds = displayBounds else {
            panel.center()
            return
        }
        let corner = RecordingHUDPosition(rawValue: position.rawValue) ?? .bottomRight
        panel.setFrameOrigin(
            RecordingPanelPlacement.frame(size: panel.frame.size, position: corner, bounds: bounds).origin)
    }

    isolated deinit {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
    }
}

/// Hosts `CameraBubbleView` and tracks window movement in screen-space
/// coordinates (`NSEvent.mouseLocation`) so dragging never feeds back
/// into moving view-local gesture frames.
private final class CameraBubbleHostingView: NSHostingView<CameraBubbleView> {
    private var lastMouseScreenLocation: NSPoint?

    override func mouseDown(with event: NSEvent) {
        lastMouseScreenLocation = NSEvent.mouseLocation
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous = lastMouseScreenLocation else {
            super.mouseDragged(with: event)
            return
        }
        let current = NSEvent.mouseLocation
        lastMouseScreenLocation = current
        // AppKit screen Y grows upward; CameraBubbleModel expects SwiftUI (+Y down) deltas.
        let delta = CGVector(dx: current.x - previous.x, dy: previous.y - current.y)
        if delta.dx != 0 || delta.dy != 0 {
            rootView.model.drag(by: delta)
        }
    }

    override func mouseUp(with event: NSEvent) {
        lastMouseScreenLocation = nil
        super.mouseUp(with: event)
    }
}

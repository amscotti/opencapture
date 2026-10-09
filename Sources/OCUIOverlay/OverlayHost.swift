import AppKit
import Foundation
import OCPlatform
import SwiftUI

/// Selection panel: covers one display, takes key (without activating
/// the app) for explicit selection input, and routes keys to the model.
/// Esc/Return/arrows are consumed here — never forwarded to the app
/// under the overlay.
final class OverlayPanel: NSPanel {
    weak var model: SelectionModel?

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    override func keyDown(with event: NSEvent) {
        if firstResponder is NSText {
            super.keyDown(with: event)
            return
        }
        guard let model else {
            super.keyDown(with: event)
            return
        }
        let flags = event.modifierFlags
        // Digit shortcuts switch modes without touching the mouse.
        if flags.isDisjoint(with: [.command, .control, .option]),
            let mode = OverlayMode.shortcut(keyCode: event.keyCode)
        {
            model.switchMode(to: mode)
            return
        }
        switch event.keyCode {
        case 53:  // Esc cancels the selection, not the app.
            model.cancel()
        case 36:  // Return confirms.
            model.confirmKeyboard(
                controlHeld: flags.contains(.control), shiftHeld: flags.contains(.shift))
        case 123:  // Left
            arrow(deltaX: -1, deltaY: 0, flags: flags, model: model)
        case 124:  // Right
            arrow(deltaX: 1, deltaY: 0, flags: flags, model: model)
        case 125:  // Down (AppKit y decreases downward on screen).
            arrow(deltaX: 0, deltaY: -1, flags: flags, model: model)
        case 126:  // Up
            arrow(deltaX: 0, deltaY: 1, flags: flags, model: model)
        default:
            super.keyDown(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        model?.commandHeld = event.modifierFlags.contains(.command)
    }

    private func arrow(deltaX: Int, deltaY: Int, flags: NSEvent.ModifierFlags, model: SelectionModel) {
        if flags.contains(.option) {
            model.resizeKeyboard(deltaX: deltaX, deltaY: deltaY, large: flags.contains(.shift))
        } else {
            model.nudge(deltaX: deltaX, deltaY: deltaY, large: flags.contains(.shift))
        }
    }
}

/// Presents one selection panel per display and restores the previous
/// key window on dismiss. Exposes panel window IDs so capture filters
/// omit our own chrome.
@MainActor
public final class SelectionOverlayController {
    private let model: SelectionModel
    private var panels: [OverlayPanel] = []
    private weak var previousKeyWindow: NSWindow?

    public init(model: SelectionModel) {
        self.model = model
    }

    /// Our panel window IDs for capture self-exclusion filters.
    public var windowNumbers: [UInt32] {
        panels.map { UInt32(bitPattern: Int32(truncatingIfNeeded: $0.windowNumber)) }
    }

    public func show() {
        dismiss()
        previousKeyWindow = NSApplication.shared.keyWindow
        for display in model.displays {
            let view = CaptureOverlayView(model: model, display: display)
            let hosting = NSHostingView(rootView: view)
            hosting.sizingOptions = []
            let panel = OverlayPanel(
                contentRect: display.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false)
            panel.model = model
            panel.contentView = hosting
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.isMovable = false
            panels.append(panel)
        }
        for panel in panels {
            panel.orderFrontRegardless()
        }
        // The panel under the cursor takes key for keyboard input.
        let mouse = NSEvent.mouseLocation
        let keyPanel =
            panels.first { panel in
                model.displays.contains { $0.frame.contains(mouse) && $0.frame == panel.frame }
            } ?? panels.first
        keyPanel?.makeKey()
    }

    public func dismiss() {
        for panel in panels {
            panel.orderOut(nil)
        }
        panels = []
        if let previous = previousKeyWindow, previous.isVisible {
            previous.makeKey()
        }
        previousKeyWindow = nil
    }
}

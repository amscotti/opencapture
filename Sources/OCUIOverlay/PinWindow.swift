import AppKit
import CoreGraphics
import Foundation
import SwiftUI

/// Floating pin panel: borderless, non-activating, above ordinary app
/// windows, joining all Spaces with fullscreen-auxiliary behavior.
/// Never covers protected system UI by construction (floating level),
/// and never AppKit-state-restorable (pins restore from PinStore).
final class PinPanel: NSPanel {
    var onNudge: ((NudgeDirection, Bool) -> Void)?
    var onOpacityWheel: ((Double) -> Void)?
    var onMiddleClick: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        let direction: NudgeDirection?
        switch event.keyCode {
        case 123: direction = .arrowLeft
        case 124: direction = .arrowRight
        case 126: direction = .arrowUp
        case 125: direction = .arrowDown
        default: direction = nil
        }
        if let direction {
            onNudge?(direction, event.modifierFlags.contains(.shift))
            return
        }
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        // Two-finger scroll adjusts view opacity, never the pixels.
        if event.deltaY != 0 {
            onOpacityWheel?(Double(event.deltaY))
            return
        }
        super.scrollWheel(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        // Middle-click closes the pin.
        if event.buttonNumber == 2 {
            onMiddleClick?()
            return
        }
        super.otherMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        // Clicking makes the pin key so arrow-key nudging works
        // (PIN-02): the documented focus path, explicit user action
        // only.
        makeKey()
        super.mouseDown(with: event)
    }
}

/// One pin window: hosts the SwiftUI content, applies lock/hide/opacity
/// mechanics, and reports geometry changes for persistence. Window
/// mechanics only — content actions route through `onAction`.
@MainActor
public final class PinWindowController {
    public let id: UUID
    private let panel: PinPanel
    private let hosting: NSHostingView<PinView>
    private let viewModel: PinViewModel
    private var onGeometryChange: ((UUID) -> Void)?

    public init(
        record: PinRecordView,
        image: NSImage,
        onAction: @escaping (UUID, PinAction) -> Void,
        onGeometryChange: @escaping (UUID) -> Void
    ) {
        self.id = record.id
        self.onGeometryChange = onGeometryChange
        let model = PinViewModel(
            id: record.id, image: image, name: record.displayName,
            opacity: record.opacity, locked: record.locked,
            showsBorder: record.appearance.showsBorder,
            showsShadow: record.appearance.showsShadow,
            cornerRadius: record.appearance.cornerRadius)
        self.viewModel = model
        let view = PinView(model: model) { [id = record.id] action in
            onAction(id, action)
        }
        let hosting = NSHostingView(rootView: view)
        self.hosting = hosting
        let panel = PinPanel(
            contentRect: record.frame,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isRestorable = false
        panel.contentView = hosting
        panel.ignoresMouseEvents = record.locked
        panel.alphaValue = CGFloat(record.opacity)
        self.panel = panel
        panel.onNudge = { [weak self] direction, large in
            self?.nudge(direction: direction, large: large)
        }
        panel.onOpacityWheel = { [weak self] delta in
            self?.wheelOpacity(delta: delta)
        }
        panel.onMiddleClick = { [id = record.id] in
            onAction(id, .close)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(frameChanged),
            name: NSWindow.didMoveNotification, object: panel)
        NotificationCenter.default.addObserver(
            self, selector: #selector(frameChanged),
            name: NSWindow.didResizeNotification, object: panel)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public var isVisible: Bool {
        panel.isVisible
    }

    public func show() {
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    public func hide() {
        // Ordered-out windows receive no clicks: hidden pins never
        // intercept input.
        panel.orderOut(nil)
    }

    public func close() {
        panel.orderOut(nil)
        panel.close()
    }

    public func setLocked(_ locked: Bool) {
        viewModel.locked = locked
        // Click-through: the window stops receiving pointer events, so
        // its own hover/context controls go quiet; the menu command
        // remains the keyboard-reachable unlock path.
        panel.ignoresMouseEvents = locked
    }

    public func setOpacity(_ opacity: Double) {
        viewModel.opacity = opacity
        // Single render path: the panel fades the whole pin (image,
        // border, controls, shadow) uniformly. PinView must not also
        // apply `.opacity`, which would square the effective value.
        panel.alphaValue = CGFloat(opacity)
    }

    /// Current view opacity for persistence. The view model holds
    /// state for wheel stepping; the panel renders it.
    public var opacity: Double {
        viewModel.opacity
    }

    public func applyAppearance(showsBorder: Bool, showsShadow: Bool, cornerRadius: Double) {
        viewModel.showsBorder = showsBorder
        viewModel.showsShadow = showsShadow
        viewModel.cornerRadius = cornerRadius
    }

    public var frame: CGRect {
        panel.frame
    }

    public func setFrame(_ frame: CGRect) {
        panel.setFrame(frame, display: true)
    }

    /// Makes the pin key so arrow-key nudging works. Explicit user
    /// action only (clicking the pin); never steals focus on its own.
    public func focusForNudge() {
        panel.makeKey()
    }

    private func nudge(direction: NudgeDirection, large: Bool) {
        let next = PinGeometry.nudged(panel.frame, direction: direction, large: large)
        panel.setFrameOrigin(next.origin)
        onGeometryChange?(id)
    }

    private func wheelOpacity(delta: Double) {
        let next = PinGeometry.steppedOpacity(
            viewModel.opacity, delta: delta, minimum: PinOpacityFloor.minimum)
        setOpacity(next)
        onGeometryChange?(id)
    }

    @objc private func frameChanged(_ notification: Notification) {
        _ = notification
        onGeometryChange?(id)
    }
}

/// Minimum view opacity shared with the store clamp. The settings
/// default is the single source; this mirror keeps the overlay module
/// compiling without a store round-trip per wheel tick.
public enum PinOpacityFloor {
    public static let minimum = 0.2
}

/// The manager's read of one persisted pin plus live appearance. Plain
/// data so the window controller never imports the settings store.
public struct PinRecordView: Sendable {
    public let id: UUID
    public let displayName: String
    public let frame: CGRect
    public let opacity: Double
    public let locked: Bool
    public let hidden: Bool
    public let appearance: PinAppearanceView

    public init(
        id: UUID, displayName: String, frame: CGRect, opacity: Double, locked: Bool, hidden: Bool,
        appearance: PinAppearanceView
    ) {
        self.id = id
        self.displayName = displayName
        self.frame = frame
        self.opacity = opacity
        self.locked = locked
        self.hidden = hidden
        self.appearance = appearance
    }
}

public struct PinAppearanceView: Sendable {
    public let showsBorder: Bool
    public let showsShadow: Bool
    public let cornerRadius: Double

    public init(showsBorder: Bool, showsShadow: Bool, cornerRadius: Double) {
        self.showsBorder = showsBorder
        self.showsShadow = showsShadow
        self.cornerRadius = cornerRadius
    }
}

import AppKit
import SwiftUI

/// The history browser window: explicitly opened, centered on first
/// show, activating on open. Never AppKit-state-restorable: content
/// always reloads from the history store.
@MainActor
public final class HistoryWindowController: NSObject, NSWindowDelegate {
    private let model: HistoryBrowserModel
    private var window: NSWindow?
    private var didCenter = false

    public init(model: HistoryBrowserModel) {
        self.model = model
        super.init()
    }

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    public func show() {
        let window = ensureWindow()
        if !didCenter {
            window.center()
            didCenter = true
        }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        Task {
            await model.refresh()
        }
    }

    public func hide() {
        window?.orderOut(nil)
        model.clearThumbnailCache()
    }

    public func windowWillClose(_ notification: Notification) {
        model.clearThumbnailCache()
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            return window
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = HistoryStrings.title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: HistoryBrowserView(model: model))
        self.window = window
        return window
    }
}

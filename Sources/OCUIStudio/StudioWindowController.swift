import AppKit
import Observation
import SwiftUI

/// Studio window: owns an UndoManager for the model's bridged stack
/// and routes transport keys (Space/arrows) plus Esc. A focused text
/// view keeps every key for editing; single-key transport never fires
/// inside text input.
public final class StudioWindow: NSWindow {
    weak var studioModel: StudioDocumentModel?

    private let studioUndoManager = UndoManager()

    public override var undoManager: UndoManager? {
        studioUndoManager
    }

    public override func keyDown(with event: NSEvent) {
        if firstResponder is NSText {
            super.keyDown(with: event)
            return
        }
        guard let model = studioModel else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 49:  // Space: play/pause
            model.togglePlay()
        case 123:  // Left: step back (⇧ = 1s)
            if event.modifierFlags.contains(.shift) {
                model.seek(to: model.playhead - 1)
            } else {
                model.step(byFrames: -1)
            }
        case 124:  // Right: step forward (⇧ = 1s)
            if event.modifierFlags.contains(.shift) {
                model.seek(to: model.playhead + 1)
            } else {
                model.step(byFrames: 1)
            }
        default:
            super.keyDown(with: event)
        }
    }

    /// File-menu Save (⌘S): shared with the editor window under
    /// one menu item; the responder chain enables it for
    /// whichever document window is key. Selector names are
    /// pinned by the responder test; App references them as
    /// strings.
    @IBAction func saveProjectDocument(_ sender: Any?) {
        _ = sender
        studioModel?.save()
    }

    /// File-menu Export Movie (⌘E). Same routing as Save.
    @IBAction func exportStudioMovie(_ sender: Any?) {
        _ = sender
        studioModel?.requestExport()
    }

    /// Studio-menu Split at Playhead (⌘B). Same routing as Save.
    @IBAction func splitStudioAtPlayhead(_ sender: Any?) {
        _ = sender
        studioModel?.splitAtPlayhead()
    }

    /// Studio-menu Play/Pause. Click-only (no key equivalent):
    /// Space stays a window-local key so focused controls and
    /// text fields keep it.
    @IBAction func toggleStudioPlay(_ sender: Any?) {
        _ = sender
        studioModel?.togglePlay()
    }

    /// Studio-menu Step Back One Frame. Click-only, like play.
    @IBAction func stepStudioBack(_ sender: Any?) {
        _ = sender
        studioModel?.step(byFrames: -1)
    }

    /// Studio-menu Step Forward One Frame. Click-only, like play.
    @IBAction func stepStudioForward(_ sender: Any?) {
        _ = sender
        studioModel?.step(byFrames: 1)
    }
}

/// One Studio window: hosts the root view, tracks title/dirty state,
/// and confirms close on unsaved edits.
@MainActor
public final class StudioWindowController: NSObject, NSWindowDelegate {
    public let model: StudioDocumentModel
    public let window: StudioWindow
    /// Called when the window closes (after any confirmation).
    public var onClose: (() -> Void)?

    private var rootView: StudioMainView
    private let exports: StudioExportCoordinator
    private var destinationPicker: (() -> URL?)?

    public init(model: StudioDocumentModel, title: String, exports: StudioExportCoordinator? = nil) {
        self.model = model
        self.exports = exports ?? StudioExportCoordinator()
        self.window = StudioWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        self.rootView = StudioMainView(model: model)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.studioModel = model
        model.undoManager = window.undoManager
        rootView.onSave = { [weak self] in self?.model.save() ?? false }
        rootView.onClose = { [weak self] in self?.closeConfirmed() }
        model.onPresentExport = { [weak self] export in
            guard let self else { return }
            self.exports.present(export, destinationPicker: self.destinationPicker)
        }
        window.contentView = NSHostingView(rootView: rootView)
        trackDirtyState()
    }

    /// Wires the export destination picker (host-supplied panel).
    public func setDestinationPicker(_ picker: @escaping () -> URL?) {
        destinationPicker = picker
    }

    public func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        model.requestPreview()
    }

    public var isVisible: Bool {
        window.isVisible
    }

    public func refreshDirtyDot() {
        window.isDocumentEdited = model.isDirty
    }

    private func trackDirtyState() {
        withObservationTracking {
            refreshDirtyDot()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackDirtyState() }
        }
    }

    // MARK: - NSWindowDelegate

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        _ = sender
        if model.isDirty {
            model.closeConfirmPresented = true
            return false
        }
        return true
    }

    public func windowWillClose(_ notification: Notification) {
        _ = notification
        model.pause()
        model.cleanupAudioClip()
        onClose?()
    }

    private func closeConfirmed() {
        window.delegate = nil
        window.close()
        model.pause()
        model.cleanupAudioClip()
        onClose?()
    }
}

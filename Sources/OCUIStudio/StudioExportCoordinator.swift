import AppKit
import SwiftUI

/// Owns export controls independently of document windows (VED-08).
/// Closing controls hides a running job without cancelling it; the same
/// operation can be reopened while its document remains editable.
@MainActor
public final class StudioExportCoordinator {
    private var operations: [UUID: StudioExportWindowController] = [:]

    public init() {}

    public var operationCount: Int { operations.count }

    public func present(_ model: StudioExportModel, destinationPicker: (() -> URL?)? = nil) {
        if let existing = operations[model.id] {
            existing.window.makeKeyAndOrderFront(nil)
            return
        }
        let controller = StudioExportWindowController(model: model, destinationPicker: destinationPicker)
        let operationID = model.id
        operations[operationID] = controller
        controller.onClose = { [weak self, weak controller] in
            guard let controller, !controller.model.isExporting else { return }
            self?.operations[operationID] = nil
        }
        model.onDidFinish = { [weak self, weak controller] in
            guard let controller, !controller.window.isVisible else { return }
            if controller.model.presentedError != nil {
                controller.window.makeKeyAndOrderFront(nil)
            } else {
                self?.operations[operationID] = nil
            }
        }
        controller.window.center()
        controller.window.makeKeyAndOrderFront(nil)
    }

    public func window(for operationID: UUID) -> NSWindow? { operations[operationID]?.window }
}

@MainActor
private final class StudioExportWindowController: NSObject, NSWindowDelegate {
    let model: StudioExportModel
    let window: NSWindow
    var onClose: (() -> Void)?

    init(model: StudioExportModel, destinationPicker: (() -> URL?)?) {
        self.model = model
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = StudioStrings.exportTitle
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.contentView = NSHostingView(
            rootView: StudioExportSheet(
                model: model, onChooseDestination: destinationPicker, onDismiss: { [weak self] in self?.window.close() }
            ))
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

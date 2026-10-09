import AppKit
import OCCore

/// Drag destination for the menu-bar icon window: accepts image-file
/// drops for pinning. Window mechanics only — the app validates and
/// pins through `onDrop`.
final class StatusItemDropDelegate: NSObject, NSWindowDelegate {
    private let onDrop: ([URL]) -> Void

    init(onDrop: @escaping ([URL]) -> Void) {
        self.onDrop = onDrop
    }

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) ? .copy : []
    }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let objects = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        let urls = (objects as? [URL] ?? []).filter { SupportedMediaTypes.isImageFile($0) }
        guard !urls.isEmpty else {
            return false
        }
        onDrop(urls)
        return true
    }
}

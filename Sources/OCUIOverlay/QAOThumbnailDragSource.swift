import AppKit
import OCPlatform
import SwiftUI

/// Keeps SwiftUI's thumbnail styling while AppKit owns drag callbacks.
struct QAOThumbnailDragSource: NSViewRepresentable {
    let item: QAOItem
    let prepareDrag: () -> FileDragTransfer?
    let preview: () -> Void

    func makeNSView(context: Context) -> FileDragSourceView { FileDragSourceView(frame: .zero) }

    func updateNSView(_ view: FileDragSourceView, context: Context) {
        view.previewImage = item.thumbnail
        view.onPrepare = prepareDrag
        view.onDoubleClick = preview
        view.identifier = NSUserInterfaceItemIdentifier("qao-drag-\(item.id.uuidString)")
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel(item.filename)
    }
}

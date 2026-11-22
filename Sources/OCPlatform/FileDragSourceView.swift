import AppKit

/// A thumbnail-sized native drag source with real end/cancel callbacks
/// (QAO-03/08). UI modules supply appearance and prepared content.
@MainActor
public final class FileDragSourceView: NSView, NSDraggingSource {
    public var previewImage: NSImage?
    public var onPrepare: (() -> FileDragTransfer?)?
    public var onDoubleClick: (() -> Void)?
    private var pressPoint: NSPoint?
    private var transfer: FileDragTransfer?

    public override init(frame frameRect: NSRect) { super.init(frame: frameRect) }
    public required init?(coder: NSCoder) { nil }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            pressPoint = nil
            onDoubleClick?()
        } else {
            pressPoint = convert(event.locationInWindow, from: nil)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard transfer == nil, let pressPoint, let previewImage else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - pressPoint.x, point.y - pressPoint.y) >= 3 else {
            return
        }
        self.pressPoint = nil
        guard let prepared = onPrepare?() else {
            return
        }
        transfer = prepared
        let item = NSDraggingItem(pasteboardWriter: prepared.makePasteboardWriter())
        item.setDraggingFrame(bounds, contents: previewImage)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    public override func mouseUp(with event: NSEvent) { pressPoint = nil }

    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    {
        .copy
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation)
    {
        transfer?.finishDragging()
        transfer = nil
    }

    isolated deinit { transfer?.finishDragging() }
}

import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCDesign
import OCSettings
import SwiftUI
import UniformTypeIdentifiers

/// Canvas subviews: the AppKit surface wrapper, selection
/// overlays, and the crop dim view.
struct CanvasSurfaceRepresentable: NSViewRepresentable {
    var model: EditorModel
    var controller: CanvasController
    var geometry: CanvasGeometry
    var image: CGImage

    func makeNSView(context: Context) -> EditorCanvasNSView {
        EditorCanvasNSView(
            geometryProvider: { nil },
            onPress: { _ in },
            onDrag: { _ in },
            onRelease: { _ in },
            cursorProvider: { .arrow })
    }

    /// Exposes the live object list to assistive tech: every object
    /// becomes a labeled child with its selection state, and selection
    /// changes announce. Runs on the main thread with the model.
    private func updateAccessibility(_ view: EditorCanvasNSView) {
        let ordered = model.document.renderOrder
        view.accessibilityObjects = ordered.compactMap { object in
            guard let bounds = object.bounds else {
                return nil
            }
            let kind = ObjectKindTitles.title(for: object)
            let label =
                model.selection.contains(object.id)
                ? String(format: EditorStrings.canvasSelected, kind) : kind
            return CanvasAccessibilityObject(id: object.id, label: label, canvasRect: bounds)
        }
        view.onAccessibilitySelect = { [weak model] id in
            model?.select(id: id, additive: false)
        }
        view.updateAccessibility(
            summary: String(
                format: EditorStrings.canvasSummary, ordered.count, model.selection.count),
            selection: model.selection,
            kinds: Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, ObjectKindTitles.title(for: $0)) }))
    }

    func updateNSView(_ view: EditorCanvasNSView, context: Context) {
        let geometry = geometry
        view.image = image
        view.geometryProvider = { geometry }
        view.onPress = { [weak controller] in controller?.press($0) }
        view.onDrag = { [weak controller] in controller?.drag($0) }
        view.onRelease = { [weak controller] in controller?.release($0) }
        view.cursorProvider = { [weak controller] in controller?.cursor() ?? .arrow }
        view.onCopy = { [weak model] in _ = model?.copySmart() }
        view.onPaste = { [weak model] in _ = model?.pasteObjectsFromPasteboard() }
        view.onCut = { [weak model] in _ = model?.cutSelection() }
        view.onSelectAll = { [weak model] in model?.selectAll() }
        view.onDelete = { [weak model] in model?.deleteSelection() }
        view.canCopyOrCut = { [weak model] in
            guard let model else {
                return false
            }
            return !model.selection.isEmpty || model.renderedImage != nil
        }
        view.canPaste = { [weak model] in model?.canPasteObjects ?? false }
        updateAccessibility(view)
        view.window?.invalidateCursorRects(for: view)
    }
}

/// Selection rings, handles, guides, drafts, crop, and inline editing.
struct CanvasOverlaysView: View {
    @Bindable var model: EditorModel
    @Bindable var controller: CanvasController
    var geometry: CanvasGeometry

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The surface exposes the semantic content (labeled object
            // children plus announcements); these rings are visual
            // duplicates. The inline editor stays exposed: it is the
            // operable text field.
            selectionOverlays.accessibilityHidden(true)
            guidesOverlay.accessibilityHidden(true)
            draftOverlays.accessibilityHidden(true)
            cropOverlay.accessibilityHidden(true)
            inlineEditor
        }
    }

    private var selectionOverlays: some View {
        ForEach(selectedObjects, id: \.id) { object in
            if let bounds = object.bounds {
                let view = geometry.canvasRectToView(bounds)
                Rectangle()
                    .strokeBorder(
                        OCDesignTokens.Editor.selectionRing,
                        lineWidth: OCDesignTokens.Editor.selectionRingWidth
                    )
                    .frame(width: view.width, height: view.height)
                    .position(x: view.midX, y: view.midY)
                if model.selection.count == 1 {
                    handlesOverlay(for: object)
                }
            }
        }
    }

    private var selectedObjects: [AnnotationObject] {
        model.document.objects.filter { model.selection.contains($0.id) }
    }

    private func handlesOverlay(for object: AnnotationObject) -> some View {
        ForEach(CanvasHitTesting.handles(for: object), id: \.0) { _, point in
            let view = geometry.canvasToView(point)
            Circle()
                .fill(Color.white)
                .shadow(radius: 2)
                .frame(
                    width: OCDesignTokens.Editor.handleSize,
                    height: OCDesignTokens.Editor.handleSize
                )
                .position(x: view.x, y: view.y)
        }
    }

    private var guidesOverlay: some View {
        ForEach(model.guides.indices, id: \.self) { index in
            let guide = model.guides[index]
            guideLine(guide)
        }
    }

    private func guideLine(_ guide: AlignmentGuides.Guide) -> some View {
        Group {
            switch guide.orientation {
            case .vertical:
                let viewX = geometry.canvasToView(CGPoint(x: guide.position, y: 0)).x
                Rectangle()
                    .fill(OCDesignTokens.Editor.guide)
                    .frame(width: OCDesignTokens.Editor.guideWidth)
                    .frame(maxHeight: .infinity)
                    .position(x: viewX, y: geometry.displayedSize.height / 2)
            case .horizontal:
                let viewY = geometry.canvasToView(CGPoint(x: 0, y: guide.position)).y
                Rectangle()
                    .fill(OCDesignTokens.Editor.guide)
                    .frame(height: OCDesignTokens.Editor.guideWidth)
                    .frame(maxWidth: .infinity)
                    .position(x: geometry.displayedSize.width / 2, y: viewY)
            }
        }
    }

    private var draftOverlays: some View {
        Group {
            if let draftRect = controller.draftRect {
                let view = geometry.canvasRectToView(draftRect)
                Rectangle()
                    .strokeBorder(
                        OCDesignTokens.Editor.selectionRing,
                        style: StrokeStyle(lineWidth: 1, dash: [4])
                    )
                    .frame(width: view.width, height: view.height)
                    .position(x: view.midX, y: view.midY)
            }
            if let draftLine = controller.draftLine {
                let start = geometry.canvasToView(draftLine.start)
                let end = geometry.canvasToView(draftLine.end)
                Path { path in
                    path.move(to: start)
                    path.addLine(to: end)
                }
                .stroke(
                    OCDesignTokens.Editor.selectionRing,
                    style: StrokeStyle(lineWidth: 1, dash: [4]))
            }
            if controller.draftPoints.count >= 2 {
                Path { path in
                    path.addLines(controller.draftPoints.map { geometry.canvasToView($0) })
                }
                .stroke(Color.accentColor, lineWidth: 2)
            }
        }
    }

    private var cropOverlay: some View {
        Group {
            if let session = model.cropSession {
                let view = geometry.canvasRectToView(session.rect)
                // Dim outside the crop rect.
                CanvasDimView(fullSize: geometry.displayedSize, hole: view)
                Rectangle()
                    .strokeBorder(Color.white, lineWidth: 1)
                    .frame(width: view.width, height: view.height)
                    .position(x: view.midX, y: view.midY)
                ForEach(CanvasHitTesting.cropHandles(session.rect), id: \.0) { _, point in
                    let handle = geometry.canvasToView(point)
                    Circle()
                        .fill(Color.white)
                        .shadow(radius: 2)
                        .frame(
                            width: OCDesignTokens.Editor.handleSize,
                            height: OCDesignTokens.Editor.handleSize
                        )
                        .position(x: handle.x, y: handle.y)
                }
            }
        }
    }

    private var inlineEditor: some View {
        Group {
            if let editingID = model.editingTextID,
                let object = model.document.object(id: editingID),
                case .text(_, let payload) = object
            {
                let view = geometry.canvasRectToView(payload.frame.cgRect)
                InlineTextEditorView(
                    text: $model.editingText,
                    fontSize: payload.fontSize * geometry.scale,
                    style: payload.style,
                    textColor: payload.color.nsColor,
                    onCommit: {
                        model.commitText(id: editingID, text: model.editingText)
                    }
                )
                .id(editingID)
                .frame(width: max(view.width, 40), height: max(view.height, 24))
                .position(x: view.midX, y: view.midY)
            }
        }
    }
}

/// Dims the canvas outside the crop hole.
struct CanvasDimView: View {
    var fullSize: CGSize
    var hole: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.black.opacity(OCDesignTokens.Color.overlayDimOpacity))
                .frame(width: fullSize.width, height: fullSize.height)
            Rectangle()
                .fill(Color.clear)
                .frame(width: hole.width, height: hole.height)
                .position(x: hole.midX, y: hole.midY)
                .blendMode(.destinationOut)
        }
        .compositingGroup()
    }
}

extension AnnotationColor {
    var nsColor: NSColor {
        NSColor(calibratedRed: red, green: green, blue: blue, alpha: alpha)
    }
}

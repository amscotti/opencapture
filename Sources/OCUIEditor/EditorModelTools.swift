import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCDesign
import OCSettings

/// Pasteboard type for annotation objects (JSON). Shared across
/// documents, so copy/paste works between editor windows.
public enum AnnotationPasteboard {
    public static let objectsType = NSPasteboard.PasteboardType("com.opencapture.annotation-objects")
}

extension EditorModel {
    // MARK: - Tool builders (canvas coordinates)

    public func addArrow(from start: CGPoint, to end: CGPoint, control: CGPoint? = nil) {
        guard start != end else {
            return
        }
        let spec = AnnotationDefaults.arrowSpec(arrowStyle)
        perform(
            AddObjectCommand(
                object: .arrow(
                    id: UUID(),
                    object: ArrowObject(
                        start: CodablePoint(start), end: CodablePoint(end), control: control.map(CodablePoint.init),
                        style: arrowStyle, head: arrowHeadOverride ?? spec.defaultHead, color: strokeColor,
                        lineWidth: lineWidth))))
    }

    public func addLine(from start: CGPoint, to end: CGPoint) {
        guard start != end else {
            return
        }
        perform(
            AddObjectCommand(
                object: .line(
                    id: UUID(),
                    object: LineObject(
                        start: CodablePoint(start), end: CodablePoint(end),
                        color: strokeColor, lineWidth: lineWidth))))
    }

    public func addShape(kind: ShapeObject.Kind, rect: CGRect) {
        let standard = rect.standardized
        guard standard.width >= 2, standard.height >= 2 else {
            return
        }
        perform(
            AddObjectCommand(
                object: .shape(
                    id: UUID(),
                    object: ShapeObject(
                        kind: kind, rect: CodableRect(standard),
                        color: strokeColor, lineWidth: lineWidth))))
    }

    public func commitPencil(points: [CGPoint]) {
        guard points.count >= 2 else {
            return
        }
        let smoothed = PencilSmoothing.smooth(points)
        perform(
            AddObjectCommand(
                object: .pencil(
                    id: UUID(),
                    object: PencilObject(
                        points: smoothed.map(CodablePoint.init),
                        color: strokeColor, lineWidth: lineWidth))))
    }

    /// Commits a highlighter stroke. Snaps to cached text bounds unless
    /// snapping is disabled, unavailable, or ⌘ is held (manual size).
    public func addHighlighter(stroke: CGRect, commandHeld: Bool) async {
        let standard = stroke.standardized
        guard standard.width >= 2, standard.height >= 2 else {
            return
        }
        let snapped: HighlighterSnap.Snapped
        if highlighterSnapEnabled, !commandHeld {
            let bounds = await cachedBounds()
            snapped = HighlighterSnap.snap(stroke: standard, bounds: bounds, manualHeight: manualBrushHeight)
        } else {
            snapped = HighlighterSnap.snap(stroke: standard, bounds: [], manualHeight: manualBrushHeight)
        }
        perform(
            AddObjectCommand(
                object: .highlighter(
                    id: UUID(),
                    object: HighlighterObject(
                        rect: CodableRect(snapped.rect),
                        color: highlighterColor, snapped: snapped.snapped))))
    }

    private var highlighterColor: AnnotationColor {
        AnnotationColor(
            red: strokeColor.red, green: strokeColor.green,
            blue: strokeColor.blue, alpha: 0.45)
    }

    /// Handles one Esc press per the layering: gesture, then inline
    /// editing, then the active tool. Returns true when consumed; the
    /// window close layer is the caller's job.
    @discardableResult
    public func performEscapeAction(cancelGesture: () -> Void) -> Bool {
        switch escapeState.innermost {
        case .textComposition:
            // Owned by the focused text view; unreachable here.
            return false
        case .activeGesture:
            cancelGesture()
            return true
        case .inlineTextEditing:
            if let editingTextID {
                commitText(id: editingTextID, text: editingText)
            }
            return true
        case .activeTool:
            tool = .select
            eyedropperActive = false
            return true
        case .windowClose:
            return false
        }
    }

    public func addText(at point: CGPoint, text: String = "") {
        let id = UUID()
        perform(
            AddObjectCommand(
                object: .text(
                    id: id,
                    object: TextObject(
                        text: text,
                        frame: CodableRect(CGRect(x: point.x, y: point.y, width: 240, height: max(fontSize * 2, 48))),
                        style: textStyle, fontSize: fontSize,
                        color: textStyle == .marker ? .white : strokeOrBlack))))
        editingTextID = id
        editingText = text
        tool = .select
    }

    private var strokeOrBlack: AnnotationColor {
        // Fresh text reads best in near-black; the inspector can recolor.
        strokeColor
    }

    public func commitText(id: UUID, text: String) {
        guard let current = document.object(id: id), case .text(_, var payload) = current else {
            editingTextID = nil
            return
        }
        editingTextID = nil
        if text.isEmpty {
            perform(RemoveObjectsCommand(ids: [id], from: document))
            return
        }
        payload.text = text
        perform(UpdateObjectCommand(before: current, after: .text(id: id, object: payload)))
    }

    public func placeCounter(at point: CGPoint) {
        let number = max(document.nextCounterNumber, counterStartNumber)
        let spec = AnnotationDefaults.counterSpec(counterStyle)
        perform(
            AddObjectCommand(
                object: .counter(
                    id: UUID(),
                    object: CounterObject(
                        number: number, center: CodablePoint(point),
                        style: counterStyle, color: strokeColor, diameter: spec.diameter))))
    }

    public func addSpotlight(rect: CGRect) {
        let standard = rect.standardized
        guard standard.width >= 2, standard.height >= 2 else {
            return
        }
        perform(
            AddObjectCommand(
                object: .spotlight(
                    id: UUID(),
                    object: SpotlightObject(
                        rect: CodableRect(standard),
                        cornerRadius: AnnotationDefaults.spotlightCornerRadius,
                        dimAlpha: spotlightDim))))
    }

    public func addObscure(rect: CGRect, effect: ObscureEffect) {
        let standard = rect.standardized
        guard standard.width >= 2, standard.height >= 2 else {
            return
        }
        perform(
            AddObjectCommand(
                object: .obscure(
                    id: UUID(),
                    object: ObscureObject(
                        rect: CodableRect(standard), effect: effect,
                        intensity: obscureIntensity, fill: strokeColor))))
    }

    /// Combines a dropped image: registers the asset and places it
    /// centered at its natural size, clamped to the base bounds.
    public func dropImage(_ image: CGImage) {
        var counter = document.imageAssets.count + 1
        var name = "assets/image-\(counter).png"
        while document.imageAssets[name] != nil {
            counter += 1
            name = "assets/image-\(counter).png"
        }
        let base = document.baseSize
        var size = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        let longest = max(size.width, size.height, 1)
        let cap = max(max(base.width, base.height), 1)
        if longest > cap {
            size = CGSize(width: size.width / longest * cap, height: size.height / longest * cap)
        }
        let rect = CGRect(
            x: (base.width - size.width) / 2, y: (base.height - size.height) / 2,
            width: size.width, height: size.height)
        addImage(assetName: name, asset: image, rect: rect)
    }

    public func addImage(assetName: String, asset: CGImage, rect: CGRect) {
        let standard = rect.standardized
        guard standard.width >= 2, standard.height >= 2 else {
            return
        }
        perform(
            AddImageCommand(
                assetName: assetName, asset: asset,
                object: .image(
                    id: UUID(),
                    object: ImageObject(assetName: assetName, rect: CodableRect(standard)))))
    }

    // MARK: - Selection operations

    public func select(id: UUID?, additive: Bool) {
        if additive, let id {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
            return
        }
        selection = id.map { [$0] } ?? []
    }

    public func selectAll() {
        selection = Set(document.objects.map { $0.id })
    }

    /// Keyboard object selection: moves a single-object selection one
    /// step through render order, wrapping at the ends. From an empty
    /// or multi-object selection it lands on the first (or last, when
    /// reversed) object, so Tab always reaches every object.
    public func cycleSelection(reverse: Bool) {
        let ordered = document.renderOrder
        guard !ordered.isEmpty else {
            return
        }
        if selection.count == 1, let current = selection.first,
            let index = ordered.firstIndex(where: { $0.id == current })
        {
            let next =
                reverse
                ? (index - 1 + ordered.count) % ordered.count
                : (index + 1) % ordered.count
            selection = [ordered[next].id]
            return
        }
        if reverse {
            selection = ordered.last.map { [$0.id] } ?? []
        } else {
            selection = ordered.first.map { [$0.id] } ?? []
        }
    }

    /// Hit-tests the topmost selectable object at a canvas point.
    /// Counters and small strokes get generous hit slop.
    public func hitTest(at point: CGPoint) -> UUID? {
        let slop = 6.0 / zoom
        for object in document.renderOrder.reversed() {
            guard let bounds = object.bounds else {
                continue
            }
            if bounds.insetBy(dx: -slop, dy: -slop).contains(point) {
                return object.id
            }
        }
        return nil
    }

    public func moveSelection(by delta: CGVector, axisLock: Bool) {
        let adjusted: CGVector
        if axisLock {
            if abs(delta.dx) >= abs(delta.dy) {
                adjusted = CGVector(dx: delta.dx, dy: 0)
            } else {
                adjusted = CGVector(dx: 0, dy: delta.dy)
            }
        } else {
            adjusted = delta
        }
        guard adjusted.dx != 0 || adjusted.dy != 0 else {
            return
        }
        var moves: [MoveSelectionCommand.Move] = []
        for id in selection {
            guard let object = document.object(id: id) else {
                continue
            }
            moves.append(
                MoveSelectionCommand.Move(
                    before: object, after: ObjectTransforms.shift(object, by: adjusted)))
        }
        guard !moves.isEmpty else {
            return
        }
        // One batched command: a grouped drag is a single undo step
        // (ANN-16), not one step per object.
        perform(MoveSelectionCommand(moves: moves, gestureID: movementGestureID, label: EditorStrings.moveObjects))
    }

    public func nudgeSelection(deltaX: Double, deltaY: Double) {
        moveSelection(by: CGVector(dx: deltaX, dy: deltaY), axisLock: false)
    }

    public func deleteSelection() {
        guard !selection.isEmpty else {
            return
        }
        perform(RemoveObjectsCommand(ids: Array(selection), from: document))
        selection.removeAll()
    }

    public func duplicateSelection() {
        guard !selection.isEmpty else {
            return
        }
        var newIDs: [UUID] = []
        for id in selection {
            guard let object = document.object(id: id) else {
                continue
            }
            let copy = reidentified(ObjectTransforms.shift(object, by: CGVector(dx: 16, dy: 16)))
            newIDs.append(copy.id)
            perform(AddObjectCommand(object: copy))
        }
        selection = Set(newIDs)
    }

    func reidentified(_ object: AnnotationObject) -> AnnotationObject {
        let id = UUID()
        switch object {
        case .arrow, .line, .shape, .pencil, .highlighter:
            return reidentifiedStroke(object, id: id)
        case .text, .counter, .spotlight, .obscure, .image, .unknown:
            return reidentifiedPlaced(object, id: id)
        }
    }

    func reidentifiedStroke(_ object: AnnotationObject, id: UUID) -> AnnotationObject {
        switch object {
        case .arrow(_, let payload): return .arrow(id: id, object: payload)
        case .line(_, let payload): return .line(id: id, object: payload)
        case .shape(_, let payload): return .shape(id: id, object: payload)
        case .pencil(_, let payload): return .pencil(id: id, object: payload)
        case .highlighter(_, let payload): return .highlighter(id: id, object: payload)
        default: fatalError("unreachable: duplicate routes only stroke objects here")
        }
    }

    func reidentifiedPlaced(_ object: AnnotationObject, id: UUID) -> AnnotationObject {
        switch object {
        case .text(_, let payload): return .text(id: id, object: payload)
        case .counter(_, let payload): return .counter(id: id, object: payload)
        case .spotlight(_, let payload): return .spotlight(id: id, object: payload)
        case .obscure(_, let payload): return .obscure(id: id, object: payload)
        case .image(_, let payload): return .image(id: id, object: payload)
        case .unknown(_, let type, let raw): return .unknown(id: id, type: type, raw: raw)
        default: fatalError("unreachable: duplicate routes only placed objects here")
        }
    }

    public func moveSelectionZ(_ move: DocumentEdits.ZMove) {
        for id in selection {
            if let command = DocumentEdits.move(document, id: id, move) {
                perform(command)
            }
        }
    }

}

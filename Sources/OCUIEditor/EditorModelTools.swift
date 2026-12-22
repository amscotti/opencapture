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
            if cropSession != nil {
                cancelCrop()
            } else {
                tool = .select
            }
            eyedropperActive = false
            return true
        case .windowClose:
            return false
        }
    }

    public func addText(at point: CGPoint, text: String = "") {
        finishTextEditing()
        let id = UUID()
        let initialSize: CGSize
        if text.isEmpty {
            initialSize = CGSize(width: 240, height: max(fontSize * 2, 48))
        } else {
            let probe = TextObject(
                text: text,
                frame: CodableRect(CGRect(origin: point, size: CGSize(width: 240, height: max(fontSize * 2, 48)))),
                style: textStyle, fontSize: fontSize,
                color: textStyle == .marker ? .white : strokeOrBlack)
            initialSize = fittedTextSize(for: probe, minWidth: 120)
        }
        let object = AnnotationObject.text(
            id: id,
            object: TextObject(
                text: text,
                frame: CodableRect(CGRect(origin: point, size: initialSize)),
                style: textStyle, fontSize: fontSize,
                color: textStyle == .marker ? .white : strokeOrBlack))
        if text.isEmpty {
            // Defer pushing AddObjectCommand until non-empty commit so
            // canceling an empty draft leaves clean history (single undo on commit).
            draftTextID = id
            project.document.objects.append(object)
            render()
        } else {
            draftTextID = nil
            perform(AddObjectCommand(object: object))
        }
        selection = [id]
        editingTextID = id
        editingText = text
        tool = .select
    }

    private var strokeOrBlack: AnnotationColor {
        // Fresh text reads best in near-black; the inspector can recolor.
        strokeColor
    }

    public func commitText(id: UUID, text: String) {
        editingTextID = nil
        if draftTextID == id {
            draftTextID = nil
            guard let index = project.document.indexOfObject(id: id),
                case .text(_, var payload) = project.document.objects[index]
            else {
                selection.remove(id)
                return
            }
            project.document.objects.remove(at: index)
            if text.isEmpty {
                selection.remove(id)
                render()
                return
            }
            payload.text = text
            let fitted = fittedTextSize(for: payload, minWidth: 48)
            payload.frame = CodableRect(
                CGRect(origin: payload.frame.cgRect.origin, size: fitted))
            perform(AddObjectCommand(object: .text(id: id, object: payload)))
            return
        }
        guard let current = document.object(id: id), case .text(_, var payload) = current else {
            return
        }
        if text.isEmpty {
            perform(RemoveObjectsCommand(ids: [id], from: document))
            selection.remove(id)
            return
        }
        payload.text = text
        let fitted = fittedTextSize(for: payload, minWidth: 48)
        payload.frame = CodableRect(
            CGRect(origin: payload.frame.cgRect.origin, size: fitted))
        perform(UpdateObjectCommand(before: current, after: .text(id: id, object: payload)))
    }

    func fittedTextSize(for payload: TextObject, minWidth: Double = 48) -> CGSize {
        let availableWidth = max(Double(document.contentExtent.maxX) - payload.frame.x - 16, 240)
        let unconstrained = AnnotationDefaults.fittedTextSize(
            for: payload.text, style: payload.style, fontSize: payload.fontSize,
            minWidth: minWidth, minHeight: max(payload.fontSize * 1.4, 28),
            constrainedToWidth: nil)
        if Double(unconstrained.width) <= availableWidth {
            return unconstrained
        }
        return AnnotationDefaults.fittedTextSize(
            for: payload.text, style: payload.style, fontSize: payload.fontSize,
            minWidth: minWidth, minHeight: max(payload.fontSize * 1.4, 28),
            constrainedToWidth: availableWidth)
    }

    public func placeCounter(at point: CGPoint) {
        let maxExisting =
            document.objects.compactMap { object -> Int? in
                if case .counter(_, let counter) = object { return counter.number }
                return nil
            }.max() ?? 0
        let number = max(document.nextCounterNumber, max(counterStartNumber, maxExisting + 1))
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
        if document.imageAssets[assetName] == nil,
            document.imageAssets.count + 2 >= ProjectPackageLayout.maxAssetCount
        {
            presentedError = ErrorPresentation.present(
                OCError(
                    code: .projectCorrupt,
                    details: ["reason": "too-many-assets", "limit": String(ProjectPackageLayout.maxAssetCount)]))
            return
        }
        let standard = rect.standardized
        guard standard.width >= 2, standard.height >= 2 else {
            return
        }
        let id = UUID()
        perform(
            AddImageCommand(
                assetName: assetName, asset: asset,
                object: .image(
                    id: id,
                    object: ImageObject(assetName: assetName, rect: CodableRect(standard)))))
        selection = [id]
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
        let effectiveScale = max(zoom * proxyPolicy.scale, 0.05)
        let slop = 6.0 / effectiveScale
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
}

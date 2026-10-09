import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCDesign
import OCSettings
import Observation

/// Drag and release handling for the canvas gesture state
/// machine.
@MainActor
extension CanvasController {
    // MARK: - Drag

    func drag(_ event: CanvasPointerEvent) {
        guard let model, let start = pressPoint else {
            return
        }
        if distance(start, event.point) > 3 / model.zoom {
            movedFar = true
        }
        switch pressTarget {
        case .nothing:
            return
        case .draw:
            updateDrawDraft(from: start, to: event.point, shiftHeld: event.shiftHeld)
        case .pencil:
            draftPoints.append(event.point)
        case .moveObject:
            moveDrag(to: event.point, shiftHeld: event.shiftHeld)
        case .handle(let id, let handle):
            handleDrag(id: id, handle: handle, to: event.point, shiftHeld: event.shiftHeld)
        case .cropNew:
            let rect = CanvasHitTesting.constrainDrag(
                start: start, current: event.point,
                square: event.shiftHeld && model.cropSession?.aspect == .square)
            model.updateCrop(
                rect: CropSession.constrain(
                    rect, to: model.cropSession?.aspect ?? .free, anchor: start))
        case .cropHandle(let handle):
            cropHandleDrag(handle: handle, to: event.point, shiftHeld: event.shiftHeld)
        }
        lastPoint = event.point
    }

    func updateDrawDraft(from start: CGPoint, to current: CGPoint, shiftHeld: Bool) {
        guard let model else {
            return
        }
        switch model.tool {
        case .arrow, .line:
            let end = CanvasHitTesting.constrainLine(start: start, current: current, axis: shiftHeld)
            draftLine = (start, end)
        case .rectangle, .filledRectangle, .ellipse, .highlighter, .spotlight, .pixelate, .blur, .opaqueFill:
            let square = shiftHeld && isShapeTool(model.tool)
            draftRect = CanvasHitTesting.constrainDrag(start: start, current: current, square: square)
        default:
            break
        }
    }

    func isShapeTool(_ tool: EditorToolID) -> Bool {
        switch tool {
        case .rectangle, .filledRectangle, .ellipse:
            return true
        default:
            return false
        }
    }

    func moveDrag(to point: CGPoint, shiftHeld: Bool) {
        guard let model, let last = lastPoint else {
            return
        }
        let delta = CGVector(dx: point.x - last.x, dy: point.y - last.y)
        // Snap the primary selection against the canvas and neighbors.
        if let id = model.selection.first, model.selection.count == 1,
            let object = model.document.object(id: id), let bounds = object.bounds
        {
            let candidate = bounds.origin + delta
            let others = model.document.objects.compactMap { other -> CGRect? in
                guard other.id != id else {
                    return nil
                }
                return other.bounds
            }
            let canvas = CGRect(origin: .zero, size: model.document.baseSize)
            let snapped = AlignmentGuides.snap(
                origin: candidate, size: bounds.size, canvas: canvas, others: others,
                threshold: 4 / model.zoom)
            model.guides = snapped.guides
            let adjusted = CGVector(
                dx: snapped.origin.x - bounds.minX, dy: snapped.origin.y - bounds.minY)
            model.moveSelection(by: adjusted, axisLock: shiftHeld)
        } else {
            model.guides = []
            model.moveSelection(by: delta, axisLock: shiftHeld)
        }
    }

    func handleDrag(id: UUID, handle: ObjectHandle, to point: CGPoint, shiftHeld: Bool) {
        guard let model, let object = model.document.object(id: id) else {
            return
        }
        switch handle {
        case .lineStart:
            model.moveLineEndpoint(id: id, end: false, to: point)
        case .lineEnd:
            model.moveLineEndpoint(id: id, end: true, to: point)
        default:
            guard let bounds = object.bounds else {
                return
            }
            model.setObjectRect(
                id: id,
                rect: CanvasHitTesting.resize(rect: bounds, handle: handle, to: point, square: shiftHeld))
        }
    }

    func cropHandleDrag(handle: CropHandle, to point: CGPoint, shiftHeld: Bool) {
        guard let model, let session = model.cropSession else {
            return
        }
        // Reuse rect-resize math through the matching object handle.
        let mapped: ObjectHandle
        switch handle {
        case .topLeft: mapped = .topLeft
        case .top: mapped = .top
        case .topRight: mapped = .topRight
        case .right: mapped = .right
        case .bottomRight: mapped = .bottomRight
        case .bottom: mapped = .bottom
        case .bottomLeft: mapped = .bottomLeft
        case .left: mapped = .left
        }
        let resized = CanvasHitTesting.resize(
            rect: session.rect, handle: mapped, to: point,
            square: shiftHeld && session.aspect == .square)
        model.updateCrop(
            rect: CropSession.constrain(
                resized, to: session.aspect, anchor: session.rect.origin))
    }

    // MARK: - Release

    func release(_ event: CanvasPointerEvent) {
        guard let model else {
            clearDraft()
            return
        }
        defer {
            clearDraft()
            pressTarget = .nothing
            pressPoint = nil
            lastPoint = nil
            model.gestureActive = false
            model.guides = []
        }
        switch pressTarget {
        case .nothing, .moveObject, .handle, .cropHandle:
            return
        case .cropNew:
            return
        case .pencil:
            guard movedFar, draftPoints.count >= 2 else {
                return
            }
            model.commitPencil(points: draftPoints)
        case .draw:
            guard let start = pressPoint else {
                return
            }
            commitDraw(from: start, to: event.point, shiftHeld: event.shiftHeld, commandHeld: event.commandHeld)
        }
    }

    func commitDraw(from start: CGPoint, to end: CGPoint, shiftHeld: Bool, commandHeld: Bool) {
        guard let model else {
            return
        }
        switch model.tool {
        case .arrow:
            model.addArrow(
                from: start,
                to: CanvasHitTesting.constrainLine(start: start, current: end, axis: shiftHeld))
        case .line:
            model.addLine(
                from: start,
                to: CanvasHitTesting.constrainLine(start: start, current: end, axis: shiftHeld))
        case .rectangle, .filledRectangle, .ellipse:
            let kind: ShapeObject.Kind =
                model.tool == .ellipse ? .ellipse : (model.tool == .filledRectangle ? .filledRectangle : .rectangle)
            model.addShape(
                kind: kind,
                rect: CanvasHitTesting.constrainDrag(start: start, current: end, square: shiftHeld))
        case .highlighter:
            let stroke = CanvasHitTesting.constrainDrag(start: start, current: end, square: false)
            Task {
                await model.addHighlighter(stroke: stroke, commandHeld: commandHeld)
            }
        case .spotlight:
            model.addSpotlight(rect: CanvasHitTesting.constrainDrag(start: start, current: end, square: false))
        case .pixelate:
            model.addObscure(
                rect: CanvasHitTesting.constrainDrag(start: start, current: end, square: false), effect: .pixelate)
        case .blur:
            model.addObscure(
                rect: CanvasHitTesting.constrainDrag(start: start, current: end, square: false), effect: .blur)
        case .opaqueFill:
            model.addObscure(
                rect: CanvasHitTesting.constrainDrag(start: start, current: end, square: false), effect: .opaqueFill)
        default:
            break
        }
    }

}

extension CGPoint {
    fileprivate static func + (point: CGPoint, vector: CGVector) -> CGPoint {
        CGPoint(x: point.x + vector.dx, y: point.y + vector.dy)
    }
}

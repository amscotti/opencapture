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
        let effectiveScale = max(model.zoom * model.proxyPolicy.scale, 0.05)
        if distance(start, event.point) > 3 / effectiveScale {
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
        guard let model, let start = pressPoint else {
            return
        }
        var totalDelta = CGVector(dx: point.x - start.x, dy: point.y - start.y)
        if shiftHeld {
            if abs(totalDelta.dx) >= abs(totalDelta.dy) {
                totalDelta.dy = 0
            } else {
                totalDelta.dx = 0
            }
        }
        let targetTotal: CGVector
        if let id = model.selection.first, model.selection.count == 1,
            let startBounds = dragStartBounds
        {
            let candidate = startBounds.origin + totalDelta
            let others = model.document.objects.compactMap { other -> CGRect? in
                guard other.id != id else {
                    return nil
                }
                return other.bounds
            }
            let canvas = CGRect(origin: .zero, size: model.document.baseSize)
            let effectiveScale = max(model.zoom * model.proxyPolicy.scale, 0.05)
            let snapped = AlignmentGuides.snap(
                origin: candidate, size: startBounds.size, canvas: canvas, others: others,
                threshold: 4 / effectiveScale)
            model.guides = snapped.guides
            targetTotal = CGVector(
                dx: (shiftHeld && totalDelta.dx == 0) ? 0 : (snapped.origin.x - startBounds.minX),
                dy: (shiftHeld && totalDelta.dy == 0) ? 0 : (snapped.origin.y - startBounds.minY))
        } else {
            model.guides = []
            targetTotal = totalDelta
        }
        let step = CGVector(
            dx: targetTotal.dx - dragAppliedDelta.dx,
            dy: targetTotal.dy - dragAppliedDelta.dy)
        if step.dx != 0 || step.dy != 0 {
            model.moveSelection(by: step, axisLock: false)
            dragAppliedDelta = CGVector(
                dx: dragAppliedDelta.dx + step.dx,
                dy: dragAppliedDelta.dy + step.dy)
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
            guard let baseRect = dragStartBounds ?? CanvasHitTesting.geometryRect(for: object) else {
                return
            }
            let aspectRatio = CanvasHitTesting.resizeAspectRatio(
                for: object, startingRect: baseRect, shiftHeld: shiftHeld)
            model.setObjectRect(
                id: id,
                rect: CanvasHitTesting.resize(
                    rect: baseRect, handle: handle, to: point, aspectRatio: aspectRatio))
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
        let ratio = session.aspect.ratio ?? (shiftHeld ? 1.0 : nil)
        let resized = CanvasHitTesting.resize(
            rect: session.rect, handle: mapped, to: point, aspectRatio: ratio)
        model.updateCrop(rect: resized)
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
            dragStartBounds = nil
            dragAppliedDelta = .zero
            pendingToggleID = nil
            pressedHitID = nil
            model.gestureActive = false
            model.guides = []
        }
        switch pressTarget {
        case .nothing, .handle, .cropHandle, .cropNew:
            return
        case .moveObject:
            if !movedFar {
                if let toggleID = pendingToggleID {
                    model.select(id: toggleID, additive: true)
                } else if !event.shiftHeld, let hitID = pressedHitID, model.selection.count > 1 {
                    model.select(id: hitID, additive: false)
                }
            }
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

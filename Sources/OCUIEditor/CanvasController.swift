import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCDesign
import OCSettings
import Observation

/// Canvas gesture state machine: turns pointer presses, drags, and
/// releases into model calls plus draft previews. One controller per
/// canvas view; the model stays the only writer of document state.
@Observable
@MainActor
final class CanvasController {
    weak var model: EditorModel?

    // Draft previews for overlays.
    var draftRect: CGRect?
    var draftLine: (start: CGPoint, end: CGPoint)?
    var draftPoints: [CGPoint] = []
    var eyedropperPreview: AnnotationColor?

    var pressPoint: CGPoint?
    var pressTarget: PressTarget = .nothing
    var lastPoint: CGPoint?
    var movedFar = false
    var dragStartBounds: CGRect?
    var dragAppliedDelta: CGVector = .zero
    var pendingToggleID: UUID?
    var pressedHitID: UUID?

    enum PressTarget {
        case nothing
        case draw
        case pencil
        case moveObject(UUID)
        case handle(UUID, ObjectHandle)
        case cropNew
        case cropHandle(CropHandle)
    }

    init(model: EditorModel) {
        self.model = model
    }

    // MARK: - Press

    func press(_ event: CanvasPointerEvent) {
        guard let model else {
            return
        }
        clearDraft()
        pressPoint = event.point
        lastPoint = event.point
        movedFar = false
        model.guides = []
        // Double-click on a text object opens inline editing.
        if event.clickCount == 2, let id = model.hitTest(at: event.point),
            let object = model.document.object(id: id), case .text(_, let payload) = object
        {
            model.editingTextID = id
            model.editingText = payload.text
            model.select(id: id, additive: false)
            pressTarget = .nothing
            return
        }
        if model.eyedropperActive {
            pickColor(event)
            pressTarget = .nothing
            return
        }
        if model.cropSession != nil {
            pressTarget = cropPress(at: event.point)
            return
        }
        switch model.tool {
        case .select:
            selectPress(at: event.point, additive: event.shiftHeld)
        case .text:
            model.addText(at: event.point)
            pressTarget = .nothing
        case .counter:
            model.placeCounter(at: event.point)
            pressTarget = .nothing
        case .pencil:
            draftPoints = [event.point]
            pressTarget = .pencil
            model.gestureActive = true
        case .arrow, .line, .rectangle, .filledRectangle, .ellipse,
            .highlighter, .spotlight, .pixelate, .blur, .opaqueFill:
            pressTarget = .draw
            model.gestureActive = true
        case .crop:
            model.beginCrop()
            pressTarget = .cropNew
            model.gestureActive = true
        }
    }

    private func selectPress(at point: CGPoint, additive: Bool) {
        guard let model else {
            return
        }
        let effectiveScale = max(model.zoom * model.proxyPolicy.scale, 0.05)
        let slop = 8 / effectiveScale
        pendingToggleID = nil
        pressedHitID = nil
        dragStartBounds = nil
        dragAppliedDelta = .zero
        // Handles first (single selection only).
        if let id = model.selection.first, model.selection.count == 1,
            let object = model.document.object(id: id)
        {
            let handles = CanvasHitTesting.handles(for: object)
            if let handle = CanvasHitTesting.hitHandle(at: point, handles: handles, slop: slop) {
                pressTarget = .handle(id, handle)
                dragStartBounds = CanvasHitTesting.geometryRect(for: object)
                model.gestureActive = true
                return
            }
        }
        if let id = model.hitTest(at: point) {
            pressedHitID = id
            if !model.selection.contains(id) {
                model.select(id: id, additive: additive)
            } else if additive {
                pendingToggleID = id
            }
            if model.selection.count == 1, let singleID = model.selection.first {
                dragStartBounds = model.document.object(id: singleID)?.bounds
            }
            pressTarget = .moveObject(id)
            model.gestureActive = true
        } else {
            if !additive {
                model.select(id: nil, additive: false)
            }
            pressTarget = .nothing
        }
    }

    private func cropPress(at point: CGPoint) -> PressTarget {
        guard let model, let session = model.cropSession else {
            return .nothing
        }
        let effectiveScale = max(model.zoom * model.proxyPolicy.scale, 0.05)
        let slop = 8 / effectiveScale
        if let handle = CanvasHitTesting.hitCropHandle(at: point, rect: session.rect, slop: slop) {
            model.gestureActive = true
            return .cropHandle(handle)
        }
        return .nothing
    }

    private func pickColor(_ event: CanvasPointerEvent) {
        guard let model else {
            return
        }
        if let color = model.sampleCanvas(at: event.point) {
            model.strokeColor = color
            model.eyedropperActive = false
            model.tool = .select
            return
        }
        // Off-canvas clicks sample the screen behind the window through
        // the app-injected sampler (Screen Recording permission applies).
        // The eyedropper stays active until a sample lands or fails.
        guard let sampler = model.screenSampler else {
            return
        }
        let screenPoint = event.screenQuartzPoint
        Task { [weak model] in
            do {
                let color = try await sampler.sample(atScreenPoint: screenPoint)
                await MainActor.run {
                    model?.strokeColor = color
                    model?.eyedropperActive = false
                    model?.tool = .select
                }
            } catch let error as OCError {
                await MainActor.run {
                    model?.presentedError = ErrorPresentation.present(error)
                }
            } catch {
                await MainActor.run {
                    model?.presentedError = ErrorPresentation.present(OCError(code: .captureFailed))
                }
            }
        }
    }

    func cancelGesture() {
        clearDraft()
        pressTarget = .nothing
        pressPoint = nil
        lastPoint = nil
        dragStartBounds = nil
        dragAppliedDelta = .zero
        pendingToggleID = nil
        pressedHitID = nil
        model?.gestureActive = false
        model?.guides = []
    }

    func clearDraft() {
        draftRect = nil
        draftLine = nil
        draftPoints = []
        eyedropperPreview = nil
    }

    func distance(_ first: CGPoint, _ second: CGPoint) -> Double {
        let deltaX = first.x - second.x
        let deltaY = first.y - second.y
        return (deltaX * deltaX + deltaY * deltaY).squareRoot()
    }

    // MARK: - Cursor

    func cursor() -> NSCursor {
        guard let model else {
            return .arrow
        }
        if model.eyedropperActive {
            return .crosshair
        }
        switch model.tool {
        case .select:
            return .arrow
        case .text:
            return .iBeam
        default:
            return .crosshair
        }
    }
}

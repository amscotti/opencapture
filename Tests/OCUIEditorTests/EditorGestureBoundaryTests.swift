import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import TestSupport
import Testing

@testable import OCUIEditor

@Suite @MainActor struct EditorGestureBoundaryTests {
    @Test func changingSelectionDoesNotMergeUnrelatedMovement() throws {
        let model = try EditorModelTests.model()
        model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 10, height: 10))
        model.addShape(kind: .rectangle, rect: CGRect(x: 70, y: 10, width: 10, height: 10))
        let first = try #require(model.document.objects.first)
        let second = try #require(model.document.objects.last)
        model.selection = [first.id]
        model.moveSelection(by: CGVector(dx: 5, dy: 0), axisLock: false)
        let afterFirstMove = model.document.objects
        model.selection = [second.id]
        model.moveSelection(by: CGVector(dx: 9, dy: 0), axisLock: false)
        model.undo()
        #expect(model.document.objects == afterFirstMove, "ANN-16: Undo affects the most recent selection only")
        model.undo()
        #expect(model.document.objects == [first, second])
    }

    @Test func separatePointerGesturesUndoSeparately() throws {
        let model = try EditorModelTests.model()
        model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 10, height: 10))
        let original = model.document.objects
        model.selection = Set(original.map(\.id))
        model.gestureActive = true
        model.moveSelection(by: CGVector(dx: 5, dy: 0), axisLock: false)
        model.gestureActive = false
        let firstGesture = model.document.objects
        model.gestureActive = true
        model.moveSelection(by: CGVector(dx: 9, dy: 0), axisLock: false)
        model.gestureActive = false
        model.undo()
        #expect(model.document.objects == firstGesture, "ANN-16: a new press/release owns a new undo transaction")
        model.undo()
        #expect(model.document.objects == original)
    }

    @Test func autoBalanceIsIdempotentAndUsesTheEngineOpticalLift() throws {
        let model = try EditorModelTests.model()
        model.autoBalanceBackground()
        let first = try #require(model.backgroundStyle)
        model.autoBalanceBackground()
        #expect(model.backgroundStyle == first, "BGT-02: repeat presses must not accumulate or oscillate offsets")
        #expect((first.contentOffsetY ?? 0) < 0, "BGT-02: retain the engine's optical lift, not geometric centering")
    }

    private func pointerEvent(_ point: CGPoint, shift: Bool = false) -> CanvasPointerEvent {
        CanvasPointerEvent(
            point: point,
            screenQuartzPoint: point,
            shiftHeld: shift,
            commandHeld: false,
            optionHeld: false,
            clickCount: 1)
    }

    @Test func imageLockAspectRatioControlsHandleDragResizeAndUndoRedo() throws {
        let model = try EditorModelTests.model()
        let image = try #require(SyntheticCaptureImage.solid(width: 200, height: 100, red: 0.2, green: 0.6, blue: 0.9))
        let initialRect = CGRect(x: 10, y: 20, width: 200, height: 100)
        model.addImage(assetName: "assets/overlay.png", asset: image, rect: initialRect)
        let id = try #require(model.document.objects.first?.id)
        model.selection = [id]
        let controller = CanvasController(model: model)

        // Default lockAspectRatio == true: corner drag preserves 2:1 aspect ratio.
        controller.press(pointerEvent(CGPoint(x: initialRect.maxX, y: initialRect.maxY)))
        controller.drag(pointerEvent(CGPoint(x: 310, y: 220)))
        controller.release(pointerEvent(CGPoint(x: 310, y: 220)))
        let lockedRect = try #require(
            model.document.object(id: id).flatMap(CanvasHitTesting.geometryRect(for:)))
        #expect(abs((lockedRect.width / lockedRect.height) - 2.0) < 0.001)
        #expect(abs(lockedRect.height - 200) < 0.001)
        #expect(abs(lockedRect.width - 400) < 0.001)

        // Locked image edge drag also preserves 2:1 aspect ratio.
        controller.press(pointerEvent(CGPoint(x: lockedRect.maxX, y: lockedRect.midY)))
        controller.drag(pointerEvent(CGPoint(x: lockedRect.minX + 300, y: lockedRect.midY)))
        controller.release(pointerEvent(CGPoint(x: lockedRect.minX + 300, y: lockedRect.midY)))
        let edgeRect = try #require(
            model.document.object(id: id).flatMap(CanvasHitTesting.geometryRect(for:)))
        #expect(abs((edgeRect.width / edgeRect.height) - 2.0) < 0.001)

        // Undo restores locked corner drag then initial rect.
        model.undo()
        #expect(model.document.object(id: id).flatMap(CanvasHitTesting.geometryRect(for:)) == lockedRect)
        model.undo()
        #expect(model.document.object(id: id).flatMap(CanvasHitTesting.geometryRect(for:)) == initialRect)
        model.redo()
        #expect(model.document.object(id: id).flatMap(CanvasHitTesting.geometryRect(for:)) == lockedRect)

        // Reset to initial rect, unlock aspect ratio, and verify free resize.
        model.undo()
        model.applyStyleChange(.imageLockAspectRatio(false))
        controller.press(pointerEvent(CGPoint(x: initialRect.maxX, y: initialRect.maxY)))
        controller.drag(pointerEvent(CGPoint(x: 310, y: 220)))
        controller.release(pointerEvent(CGPoint(x: 310, y: 220)))
        let freeRect = try #require(
            model.document.object(id: id).flatMap(CanvasHitTesting.geometryRect(for:)))
        #expect(abs(freeRect.width - 300) < 0.001)
        #expect(abs(freeRect.height - 200) < 0.001)

        // Holding Shift on unlocked image squares it (1:1).
        model.undo()
        controller.press(pointerEvent(CGPoint(x: initialRect.maxX, y: initialRect.maxY), shift: true))
        controller.drag(pointerEvent(CGPoint(x: 310, y: 220), shift: true))
        controller.release(pointerEvent(CGPoint(x: 310, y: 220), shift: true))
        let shiftRect = try #require(
            model.document.object(id: id).flatMap(CanvasHitTesting.geometryRect(for:)))
        #expect(abs(shiftRect.width - shiftRect.height) < 0.001)
    }
}

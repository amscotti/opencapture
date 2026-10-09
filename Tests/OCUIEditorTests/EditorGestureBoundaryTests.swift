import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCUIEditor
import Testing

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
}

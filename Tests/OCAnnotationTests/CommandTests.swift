import CoreGraphics
import Foundation
import TestSupport
import Testing

@testable import OCAnnotation

/// Counter-numbering undo regression (ANN-16): undoing a badge must
/// make the number available again instead of skipping it.
@Suite struct CounterUndoTests {
    private func document() throws -> AnnotationDocument {
        AnnotationDocument(
            baseImage: try #require(SyntheticCaptureImage.solid(width: 16, height: 16)))
    }

    @Test func undoRestoresTheCounterCursor() throws {
        var document = try document()
        document.nextCounterNumber = 1
        let first = AddObjectCommand(
            object: .counter(id: UUID(), object: CounterObject(number: 1, center: CodablePoint(x: 5, y: 5))))
        try first.apply(to: &document)
        let second = AddObjectCommand(
            object: .counter(id: UUID(), object: CounterObject(number: 2, center: CodablePoint(x: 9, y: 9))))
        try second.apply(to: &document)
        #expect(document.nextCounterNumber == 3)
        try second.revert(to: &document)
        #expect(document.nextCounterNumber == 2, "undo of badge 2 must free number 2 again")
        try first.revert(to: &document)
        #expect(document.nextCounterNumber == 1)
    }

    @Test func duplicatedBadgesKeepTheirTwinNumbering() throws {
        var document = try document()
        document.nextCounterNumber = 1
        let first = AddObjectCommand(
            object: .counter(id: UUID(), object: CounterObject(number: 1, center: CodablePoint(x: 5, y: 5))))
        try first.apply(to: &document)
        let twin = AddObjectCommand(
            object: .counter(id: UUID(), object: CounterObject(number: 1, center: CodablePoint(x: 7, y: 7))))
        try twin.apply(to: &document)
        try twin.revert(to: &document)
        #expect(document.nextCounterNumber == 2, "surviving badge 1 still reserves 2 next")
    }
}

@Suite struct CommandStackTests {
    @Test func newGestureAfterUndoKeepsThePreviousGestureIndependentlyUndoable() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let first = AnnotationFixtures.arrow()
        try stack.perform(AddObjectCommand(object: first), on: &document)
        let moved = AnnotationObject.arrow(
            id: first.id,
            object: ArrowObject(
                start: CodablePoint(x: 20, y: 0), end: CodablePoint(x: 40, y: 20)))
        try stack.perform(UpdateObjectCommand(before: first, after: moved), on: &document)
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.counter()), on: &document)
        try stack.undo(on: &document)
        let newGesture = AnnotationObject.arrow(
            id: first.id,
            object: ArrowObject(
                start: CodablePoint(x: 50, y: 0), end: CodablePoint(x: 70, y: 20)))
        try stack.perform(UpdateObjectCommand(before: moved, after: newGesture), on: &document)
        #expect(!stack.canRedo)
        try stack.undo(on: &document)
        #expect(document.object(id: first.id) == moved, "ANN-16: branching after undo must not merge earlier gestures")
        try stack.undo(on: &document)
        #expect(document.object(id: first.id) == first)
    }

    @Test func undoRedoRoundTripsOneCommand() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let object = AnnotationFixtures.arrow()
        try stack.perform(AddObjectCommand(object: object), on: &document)
        #expect(document.objects.count == 1)
        try stack.undo(on: &document)
        #expect(document.objects.isEmpty)
        #expect(stack.canRedo)
        try stack.redo(on: &document)
        #expect(document.objects.count == 1)
        #expect(!stack.canRedo)
    }

    @Test func newEditAfterUndoInvalidatesRedo() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &document)
        try stack.undo(on: &document)
        #expect(stack.canRedo)
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.counter()), on: &document)
        #expect(!stack.canRedo)
        #expect(document.objects.count == 1)
        #expect(document.objects.first?.isCounter == true)
    }

    @Test func sameKeyGesturesCoalesceToOneUndoStep() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let id = UUID()
        let first = AnnotationObject.arrow(
            id: id,
            object: ArrowObject(
                start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 10, y: 10)))
        try stack.perform(AddObjectCommand(object: first), on: &document)
        // A drag produces several updates; they merge into one step.
        var previous = first
        for step in 1...5 {
            let next = AnnotationObject.arrow(
                id: id,
                object: ArrowObject(
                    start: CodablePoint(x: 0, y: 0),
                    end: CodablePoint(x: Double(10 + step * 10), y: 10)))
            try stack.perform(UpdateObjectCommand(before: previous, after: next), on: &document)
            previous = next
        }
        #expect(stack.undoDepth == 2)
        try stack.undo(on: &document)
        // One undo returns to the pre-gesture state, not one step back.
        let restored = try #require(document.object(id: id))
        guard case .arrow(_, let payload) = restored else {
            Issue.record("expected arrow")
            return
        }
        #expect(payload.end.x == 10)
        try stack.redo(on: &document)
        let redone = try #require(document.object(id: id))
        guard case .arrow(_, let moved) = redone else {
            Issue.record("expected arrow")
            return
        }
        #expect(moved.end.x == 60)
    }

    @Test func differentObjectsDoNotCoalesce() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let first = AnnotationFixtures.arrow()
        let second = AnnotationFixtures.arrow()
        try stack.perform(AddObjectCommand(object: first), on: &document)
        try stack.perform(AddObjectCommand(object: second), on: &document)
        let moved = AnnotationObject.arrow(
            id: first.id,
            object: ArrowObject(start: CodablePoint(x: 1, y: 1), end: CodablePoint(x: 2, y: 2)))
        try stack.perform(UpdateObjectCommand(before: first, after: moved), on: &document)
        #expect(stack.undoDepth == 3)
    }

    @Test func depthLimitDropsOldestSteps() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack(depthLimit: 3)
        for _ in 0..<5 {
            try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &document)
        }
        #expect(stack.undoDepth == 3)
        #expect(document.objects.count == 5)
    }

    @Test func removeRestoresPositionsOnUndo() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let first = AnnotationFixtures.arrow()
        let second = AnnotationFixtures.counter()
        try stack.perform(AddObjectCommand(object: first), on: &document)
        try stack.perform(AddObjectCommand(object: second), on: &document)
        try stack.perform(RemoveObjectsCommand(ids: [first.id], from: document), on: &document)
        #expect(document.objects.map { $0.id } == [second.id])
        try stack.undo(on: &document)
        #expect(document.objects.map { $0.id } == [first.id, second.id])
    }

    @Test func reorderKeepsUnknownNewcomersOnTop() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let first = AnnotationFixtures.arrow()
        let second = AnnotationFixtures.arrow()
        try stack.perform(AddObjectCommand(object: first), on: &document)
        try stack.perform(AddObjectCommand(object: second), on: &document)
        let before = [first.id, second.id]
        let after = [second.id, first.id]
        try stack.perform(ReorderObjectsCommand(before: before, after: after), on: &document)
        #expect(document.objects.map { $0.id } == after)
        try stack.undo(on: &document)
        #expect(document.objects.map { $0.id } == before)
    }

    @Test func updateMissingObjectThrows() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let ghost = AnnotationFixtures.arrow()
        do {
            try stack.perform(UpdateObjectCommand(before: ghost, after: ghost), on: &document)
            Issue.record("expected missing-object throw")
        } catch {
            // Expected: the command reports instead of crashing.
        }
        #expect(!stack.canUndo)
    }

    @Test func canvasAndBackgroundCommandsAreUndoable() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let cropped = CanvasState(cropRect: CodableRect(CGRect(x: 10, y: 10, width: 50, height: 50)))
        try stack.perform(SetCanvasCommand(before: document.canvas, after: cropped), on: &document)
        #expect(document.canvas.cropRect.cgRect == cropped.cropRect.cgRect)
        try stack.undo(on: &document)
        #expect(document.canvas.cropRect.cgRect == CGRect(x: 0, y: 0, width: 120, height: 80))
    }

    @Test func resizeCommandRoundTripsBaseAndObjects() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let object = AnnotationFixtures.arrow()
        try stack.perform(AddObjectCommand(object: object), on: &document)
        let resize = try #require(DocumentEdits.resize(document, to: CGSize(width: 60, height: 40)))
        try stack.perform(resize, on: &document)
        #expect(document.baseImage.width == 60)
        #expect(document.baseImage.height == 40)
        try stack.undo(on: &document)
        #expect(document.baseImage.width == 120)
        #expect(document.baseImage.height == 80)
        #expect(document.objects.count == 1)
    }

    @Test func reorientCommandRoundTrips() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let reorient = try #require(DocumentEdits.reorient(document, .rotate90CW))
        try stack.perform(reorient, on: &document)
        #expect(document.baseImage.width == 80)
        #expect(document.baseImage.height == 120)
        try stack.undo(on: &document)
        #expect(document.baseImage.width == 120)
        #expect(document.baseImage.height == 80)
    }

    @Test func undoRedoOnEmptyStackAreNoops() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        try stack.undo(on: &document)
        try stack.redo(on: &document)
        #expect(!document.isDirty)
    }

    @Test func labelsDescribeEditMenuItems() throws {
        let document = try AnnotationFixtures.document()
        var stack = CommandStack()
        var mutable = document
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &mutable)
        #expect(stack.undoLabel == "Add Arrow")
        try stack.undo(on: &mutable)
        #expect(stack.redoLabel == "Add Arrow")
    }

    @Test func addImageCommandRoundTripsAssetAndObject() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        let sticker = try #require(SyntheticCaptureImage.solid(width: 16, height: 16, red: 0.2, green: 0.8, blue: 0.3))
        let placed = AnnotationObject.image(
            id: UUID(),
            object: ImageObject(
                assetName: "assets/sticker.png",
                rect: CodableRect(CGRect(x: 8, y: 8, width: 16, height: 16))
            )
        )
        let command = AddImageCommand(assetName: "assets/sticker.png", asset: sticker, object: placed)
        #expect(command.label == "Add Image")
        try stack.perform(command, on: &document)
        #expect(document.objects == [placed])
        #expect(document.imageAssets["assets/sticker.png"] != nil)

        try stack.undo(on: &document)
        #expect(document.objects.isEmpty)
        #expect(document.imageAssets["assets/sticker.png"] == nil)

        try stack.redo(on: &document)
        #expect(document.objects == [placed])
        #expect(document.imageAssets["assets/sticker.png"] != nil)
    }
}

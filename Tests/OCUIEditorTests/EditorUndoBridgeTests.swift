import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import OCSettings
import OCUIEditor
import TestSupport
import Testing

@Suite(.serialized)
@MainActor
struct EditorUndoBridgeTests {
    private func model() throws -> EditorModel {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 120, height: 80))
        let project = LoadedProject(
            document: AnnotationDocument(baseImage: base),
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "test", payload: [:]),
            compatibility: .compatible)
        return EditorModel(
            project: project, documentName: "Fixture", settings: .defaults,
            textBoundsProvider: FakeBoundsProvider(bounds: []))
    }

    @Test func nativeUndoAndRedoStayInTheSameHistory() async throws {
        let model = try model()
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        manager.beginUndoGrouping()
        model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        manager.endUndoGrouping()
        #expect(manager.canUndo)
        manager.undo()
        await Task.yield()
        #expect(model.document.objects.isEmpty, "ANN-16: native Undo must mutate during the undo transaction")
        #expect(manager.canRedo, "ANN-16: the inverse must be registered while UndoManager is undoing")
        manager.redo()
        await Task.yield()
        #expect(model.document.objects.count == 1)
        #expect(manager.canUndo)
    }

    @Test func coalescedMovementIsOneNativeUndoStep() async throws {
        let model = try model()
        let manager = UndoManager()
        // Each explicit group represents a separate pointer event;
        // this runner does not drive AppKit's automatic event grouping.
        manager.groupsByEvent = false
        model.undoManager = manager
        manager.beginUndoGrouping()
        model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        manager.endUndoGrouping()
        let id = try #require(model.document.objects.first?.id)
        let original = try #require(model.document.object(id: id))
        model.select(id: id, additive: false)
        manager.beginUndoGrouping()
        model.moveSelection(by: CGVector(dx: 5, dy: 0), axisLock: false)
        manager.endUndoGrouping()
        // Coalesced updates register no additional native action, so
        // unlike an explicit empty group they cannot add undo steps.
        for _ in 0..<2 {
            model.moveSelection(by: CGVector(dx: 5, dy: 0), axisLock: false)
        }
        manager.undo()
        await Task.yield()
        #expect(model.document.object(id: id) == original)
        manager.undo()
        await Task.yield()
        #expect(model.document.objects.isEmpty)
        manager.redo()
        await Task.yield()
        #expect(model.document.objects.count == 1)
    }
}

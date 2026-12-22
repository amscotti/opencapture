import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCExport
import OCSettings
import TestSupport
import Testing

@testable import OCUIEditor

@Suite(.serialized)
@MainActor
struct EditorRegressionTests {
    @Test func shapeResizeKeepsGeometryRectInvariantAcrossLineWidth() throws {
        let model = try EditorModelTests.model()
        let originalRect = CGRect(x: 20, y: 20, width: 40, height: 30)
        model.lineWidth = 12
        model.addShape(kind: .rectangle, rect: originalRect)
        let id = try #require(model.document.objects.first?.id)
        model.tool = .select
        model.select(id: id, additive: false)
        let controller = CanvasController(model: model)
        let handle = CGPoint(x: originalRect.maxX, y: originalRect.maxY)
        controller.press(event(at: handle))
        for _ in 0..<3 {
            controller.drag(event(at: handle))
        }
        controller.release(event(at: handle))
        guard case .shape(_, let shape) = model.document.object(id: id) else {
            Issue.record("expected shape")
            return
        }
        #expect(shape.rect.cgRect == originalRect)
    }

    @Test func backgroundContentOriginAlignsGeometryHitTestingAndSampling() throws {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 80, height: 60))
        let document = AnnotationDocument(
            baseImage: base,
            background: .styled(
                BackgroundStyle(
                    fill: .color(red: 0, green: 0, blue: 1, alpha: 1),
                    padding: 40, contentCornerRadius: 0, shadowRadius: 0)))
        let project = LoadedProject(
            document: document,
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "test", payload: [:]),
            compatibility: .compatible)
        let model = EditorModel(
            project: project, documentName: "Styled", settings: .defaults,
            textBoundsProvider: FakeBoundsProvider(bounds: []))
        let full = try #require(model.renderedImage)
        let geometry = model.canvasGeometry(fullImage: full)
        #expect(geometry.imageOrigin == CGPoint(x: 40, y: 40))
        let canvasTarget = CGPoint(x: 20, y: 15)
        let viewTarget = geometry.canvasToView(canvasTarget)
        #expect(viewTarget == CGPoint(x: 60, y: 55))
        #expect(geometry.viewToCanvas(viewTarget) == canvasTarget)
        // Top-left quadrant of quadrantCard is solid red.
        let sampled = try #require(model.sampleCanvas(at: CGPoint(x: 10, y: 10)))
        #expect(sampled.red > 0.8 && sampled.green < 0.2)
    }

    @Test func cropEscapesCleanlyAndCancelsOnToolSwitch() throws {
        let model = try EditorModelTests.model()
        model.beginCrop()
        #expect(model.cropSession != nil)
        #expect(model.performEscapeAction(cancelGesture: {}))
        #expect(model.cropSession == nil)
        #expect(model.tool == .select)

        model.beginCrop()
        #expect(model.cropSession != nil)
        model.tool = .arrow
        #expect(model.cropSession == nil)
    }

    @Test func cropCornerAndEdgeAspectScalingKeepOppositeAnchor() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 200)
        let topLeft = CanvasHitTesting.resize(
            rect: rect, handle: .topLeft, to: CGPoint(x: 50, y: 50), aspectRatio: 2.0)
        #expect(abs(topLeft.maxX - 300) < 0.001 && abs(topLeft.maxY - 300) < 0.001)
        #expect(abs(topLeft.width / topLeft.height - 2.0) < 0.001)

        let rightEdge = CanvasHitTesting.resize(
            rect: rect, handle: .right, to: CGPoint(x: 400, y: 200), aspectRatio: 2.0)
        #expect(abs(rightEdge.minX - 100) < 0.001 && abs(rightEdge.maxX - 400) < 0.001)
        #expect(abs(rightEdge.midY - 200) < 0.001)
        #expect(abs(rightEdge.width / rightEdge.height - 2.0) < 0.001)
    }

    @Test func moveDragEscapesAlignmentSnapAndShiftClickDeselects() throws {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 240, height: 120))
        let project = LoadedProject(
            document: AnnotationDocument(baseImage: base),
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "test", payload: [:]),
            compatibility: .compatible)
        let model = EditorModel(
            project: project, documentName: "Drag", settings: .defaults,
            textBoundsProvider: FakeBoundsProvider(bounds: []))
        model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 20, width: 40, height: 40))
        model.addShape(kind: .rectangle, rect: CGRect(x: 180, y: 20, width: 40, height: 40))
        let firstID = model.document.objects[0].id
        model.tool = .select
        model.select(id: firstID, additive: false)
        let controller = CanvasController(model: model)
        // Canvas center x=120: drag near snap (midX=118 at pointer x=118), then past snap (x=126 -> delta=+96 -> x=106).
        controller.press(event(at: CGPoint(x: 30, y: 40)))
        controller.drag(event(at: CGPoint(x: 118, y: 40)))
        controller.drag(event(at: CGPoint(x: 126, y: 40)))
        controller.release(event(at: CGPoint(x: 126, y: 40)))
        guard case .shape(_, let moved) = model.document.object(id: firstID) else {
            Issue.record("expected shape")
            return
        }
        #expect(abs(moved.rect.x - 106) < 0.001)
        // Shift-click on interior without dragging deselects the already-selected object.
        let center = CGPoint(x: moved.rect.cgRect.midX, y: moved.rect.cgRect.midY)
        controller.press(event(at: center, shift: true))
        controller.release(event(at: center, shift: true))
        #expect(!model.selection.contains(firstID))
    }

    @Test func textDeferredUndoSelectsSetsMarkerContrastAndPastesClipboardImage() throws {
        let model = try EditorModelTests.model()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        model.objectPasteboard = board
        model.addText(at: CGPoint(x: 10, y: 10))
        let id = try #require(model.editingTextID)
        #expect(model.selection == [id])
        #expect(!model.canUndo)
        #expect(!model.isDirty)
        model.commitText(id: id, text: "")
        #expect(model.document.objects.isEmpty)
        #expect(!model.canUndo)
        #expect(!model.isDirty)

        model.addText(at: CGPoint(x: 10, y: 10))
        let committedID = try #require(model.editingTextID)
        model.commitText(id: committedID, text: "Hello world")
        #expect(model.canUndo)
        model.select(id: committedID, additive: false)
        model.applyStyleChange(.textStyle(.marker))
        if case .text(_, let markerPayload) = model.document.object(id: committedID) {
            #expect(markerPayload.color == .white)
        } else {
            Issue.record("expected text payload")
        }
        model.undo()  // reverts style
        model.undo()  // single undo removes created text
        #expect(model.document.objects.isEmpty)

        // Clipboard raw PNG pastes as an image object.
        let clip = try #require(SyntheticCaptureImage.solid(width: 24, height: 24, red: 0, green: 1, blue: 0))
        let png = try #require(AnnotationRaster.pngData(clip))
        board.clearContents()
        board.setData(png, forType: .png)
        #expect(model.canPasteObjects)
        #expect(model.pasteObjectsFromPasteboard())
        #expect(model.document.objects.count == 1)
    }

    @Test func backgroundPresetRowAppendsAndReplaceProjectClearsUndo() throws {
        let model = try EditorModelTests.model()
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        manager.beginUndoGrouping()
        model.updateBackgroundStyle { $0.fill = .library(designID: "linear-dusk") }
        manager.endUndoGrouping()
        model.saveBackgroundPreset(name: "My Dusk")
        #expect(model.backgroundPresetRows.contains { $0.name == "My Dusk" })
        #expect(manager.canUndo)
        let fresh = LoadedProject(
            document: AnnotationDocument(
                baseImage: try #require(SyntheticCaptureImage.solid(width: 32, height: 32))),
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "test", payload: [:]),
            compatibility: .compatible)
        model.replaceProject(fresh)
        #expect(!manager.canUndo)
        #expect(!model.canUndo)
    }

    @Test func windowRespondsToUndoRedoAndSaveAsSelectors() throws {
        let model = try EditorModelTests.model()
        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.editorModel = model
        #expect(window.responds(to: #selector(EditorWindow.undo(_:))))
        #expect(window.responds(to: #selector(EditorWindow.redo(_:))))
        #expect(window.responds(to: #selector(EditorWindow.saveEditorProjectAs(_:))))
        let flag = MainActorFlag()
        model.exits.onSaveProjectAs = {
            MainActor.assumeIsolated { flag.called = true }
        }
        window.saveEditorProjectAs(nil)
        #expect(flag.called)
    }

    @Test func historyOpenBypassesImportClearsSourceAndDeletesTempOnClose() async throws {
        let root = try makeTemporaryTestDirectory(prefix: "editor-history-open")
        defer { removeTemporaryTestDirectory(root) }
        let base = try #require(SyntheticCaptureImage.quadrantCard())
        let project = LoadedProject(
            document: AnnotationDocument(baseImage: base),
            envelope: ProjectEnvelope(kind: .annotation, appVersion: "test", payload: [:]),
            compatibility: .compatible)
        let stagingDir = root.appendingPathComponent("history-open-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let staged = stagingDir.appendingPathComponent("Shot.ocproj", isDirectory: true)
        _ = try ProjectStore.save(project, to: staged, appVersion: "test")
        let controller = EditorDocumentController(
            settings: SettingsStore(backend: InMemorySettingsBackend()),
            pipeline: ExportPipeline(files: JournaledFileStore(root: root.appendingPathComponent("temp"))),
            recoveryDirectory: root.appendingPathComponent("recovery"), appVersion: "test")
        var importCalls = 0
        controller.onImport = { _ in importCalls += 1 }
        await controller.open(urls: [staged])
        try await wait { controller.openDocumentCount == 1 }
        #expect(importCalls == 0)
        let window = try #require(controller.windows.values.first)
        #expect(window.model.documentName == "Shot")
        #expect(window.model.project.sourceURL == nil)
        window.requestClose()
        try await wait { !window.window.isVisible && controller.openDocumentCount == 0 }
        #expect(!FileManager.default.fileExists(atPath: stagingDir.path))
    }

    @Test func canvasClipsCheckerboardInsideBoundsWhenDirtyRectOverflows() throws {
        let canvas = EditorCanvasNSView(
            geometryProvider: { nil },
            onPress: { _ in },
            onDrag: { _ in },
            onRelease: { _ in },
            cursorProvider: { .arrow })
        canvas.frame = NSRect(x: 0, y: 0, width: 40, height: 60)
        #expect(canvas.clipsToBounds)
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 60, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: 120, height: 60).fill()
        // Simulate AppKit handing draw(_:) a dirtyRect wider than canvas.bounds.
        canvas.draw(NSRect(x: -40, y: 0, width: 120, height: 60))
        NSGraphicsContext.restoreGraphicsState()
        #expect((rep.colorAt(x: 10, y: 10)?.alphaComponent ?? 0) > 0.9)
        #expect((rep.colorAt(x: 60, y: 10)?.alphaComponent ?? 1) == 0)
    }

    private func wait(until predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Editor regression check did not complete")
    }

    private func event(at point: CGPoint, shift: Bool = false) -> CanvasPointerEvent {
        CanvasPointerEvent(
            point: point, screenQuartzPoint: point,
            shiftHeld: shift, commandHeld: false, optionHeld: false, clickCount: 1)
    }
}

@MainActor
private final class MainActorFlag {
    var called = false
}

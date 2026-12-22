import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import OCBackground
import OCCore
import OCSettings
import OCText
import TestSupport
import Testing

@testable import OCUIEditor

/// Fake text-bound provider: fixed bounds, no Vision dependency.
struct FakeBoundsProvider: TextBoundsProvider, Sendable {
    var bounds: [TextBound]

    func detectBounds(in image: CGImage, sourceRevision: UInt64) async throws -> TextBoundsResult {
        TextBoundsResult(bounds: bounds, sourceRevision: sourceRevision, requestRevision: 0)
    }
}

@Suite struct EditorModelTests {
    @MainActor
    static func model(bounds: [TextBound] = []) throws -> EditorModel {
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 120, height: 80))
        let document = AnnotationDocument(baseImage: base)
        let envelope = ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:])
        let project = LoadedProject(document: document, envelope: envelope, compatibility: .compatible)
        return EditorModel(
            project: project, documentName: "Test",
            settings: OCSettingsSnapshot.defaults,
            textBoundsProvider: FakeBoundsProvider(bounds: bounds))
    }

    @Test @MainActor func addToolsCreateUndoableObjects() throws {
        let model = try Self.model()
        model.addArrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 10, y: 10))
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        model.placeCounter(at: CGPoint(x: 50, y: 50))
        #expect(model.document.objects.count == 3)
        #expect(model.isDirty)
        #expect(model.canUndo)
        model.undo()
        model.undo()
        model.undo()
        #expect(model.document.objects.isEmpty)
        #expect(!model.canUndo)
        model.redo()
        #expect(model.document.objects.count == 1)
    }

    @Test @MainActor func degenerateGesturesAddNothing() throws {
        let model = try Self.model()
        model.addArrow(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5))
        model.addShape(kind: .ellipse, rect: CGRect(x: 0, y: 0, width: 1, height: 1))
        model.commitPencil(points: [CGPoint(x: 1, y: 1)])
        #expect(model.document.objects.isEmpty)
        #expect(!model.isDirty)
    }

    @Test @MainActor func highlighterSnapsToCachedBounds() async throws {
        let line = TextBound(
            rect: OCText.CodableRect(x: 20, y: 30, width: 80, height: 20), lineHeight: 20)
        let model = try Self.model(bounds: [line])
        await model.primeTextBounds()
        await model.addHighlighter(
            stroke: CGRect(x: 25, y: 20, width: 40, height: 40), commandHeld: false)
        let object = try #require(model.document.objects.first)
        guard case .highlighter(_, let payload) = object else {
            Issue.record("expected highlighter")
            return
        }
        #expect(payload.snapped)
        #expect(payload.rect.height == 20)
    }

    @Test @MainActor func highlighterCommandFallsBackToManualSize() async throws {
        let line = TextBound(
            rect: OCText.CodableRect(x: 20, y: 30, width: 80, height: 20), lineHeight: 20)
        let model = try Self.model(bounds: [line])
        await model.primeTextBounds()
        await model.addHighlighter(
            stroke: CGRect(x: 25, y: 20, width: 40, height: 40), commandHeld: true)
        let object = try #require(model.document.objects.first)
        guard case .highlighter(_, let payload) = object else {
            Issue.record("expected highlighter")
            return
        }
        #expect(!payload.snapped)
        #expect(payload.rect.height == 28)
    }

    @Test @MainActor func textLifecycleAddEditCommit() throws {
        let model = try Self.model()
        model.addText(at: CGPoint(x: 10, y: 10))
        #expect(model.document.objects.count == 1)
        let id = try #require(model.editingTextID)
        #expect(model.tool == .select)
        model.commitText(id: id, text: "Hello")
        guard case .text(_, let payload) = try #require(model.document.object(id: id)) else {
            Issue.record("expected text")
            return
        }
        #expect(payload.text == "Hello")
        #expect(model.editingTextID == nil)
    }

    @Test @MainActor func emptyTextCommitRemovesObject() throws {
        let model = try Self.model()
        model.addText(at: CGPoint(x: 10, y: 10))
        let id = try #require(model.editingTextID)
        model.commitText(id: id, text: "")
        #expect(model.document.objects.isEmpty)
    }

    @Test @MainActor func selectionMoveDeleteDuplicate() throws {
        let model = try Self.model()
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        let id = try #require(model.document.objects.first?.id)
        model.select(id: id, additive: false)
        model.moveSelection(by: CGVector(dx: 10, dy: 5), axisLock: false)
        guard case .shape(_, let payload) = try #require(model.document.object(id: id)) else {
            Issue.record("expected shape")
            return
        }
        #expect(payload.rect.cgRect.origin == CGPoint(x: 10, y: 5))
        model.duplicateSelection()
        #expect(model.document.objects.count == 2)
        model.selectAll()
        model.deleteSelection()
        #expect(model.document.objects.isEmpty)
    }

    @Test @MainActor func cycleSelectionWalksRenderOrderBothWays() throws {
        let model = try Self.model()
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        model.addShape(kind: .ellipse, rect: CGRect(x: 30, y: 0, width: 20, height: 20))
        model.addShape(kind: .rectangle, rect: CGRect(x: 60, y: 0, width: 20, height: 20))
        let ordered = model.document.renderOrder
        #expect(ordered.count == 3)
        // From empty: forward lands on the first, reverse on the last.
        model.cycleSelection(reverse: false)
        #expect(model.selection == [ordered[0].id])
        model.select(id: nil, additive: false)
        model.cycleSelection(reverse: true)
        #expect(model.selection == [ordered[2].id])
        // Steps wrap at both ends.
        model.cycleSelection(reverse: false)
        #expect(model.selection == [ordered[0].id])
        model.cycleSelection(reverse: true)
        #expect(model.selection == [ordered[2].id])
        model.cycleSelection(reverse: true)
        #expect(model.selection == [ordered[1].id])
        // Multi-selection restarts from the ends.
        model.selectAll()
        model.cycleSelection(reverse: false)
        #expect(model.selection == [ordered[0].id])
        model.selectAll()
        model.cycleSelection(reverse: true)
        #expect(model.selection == [ordered[2].id])
    }

    @Test @MainActor func cycleSelectionOnEmptyDocumentIsNoop() throws {
        let model = try Self.model()
        model.cycleSelection(reverse: false)
        model.cycleSelection(reverse: true)
        #expect(model.selection.isEmpty)
    }

    @Test @MainActor func axisLockKeepsDominantAxis() throws {
        let model = try Self.model()
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        let id = try #require(model.document.objects.first?.id)
        model.select(id: id, additive: false)
        model.moveSelection(by: CGVector(dx: 10, dy: 3), axisLock: true)
        guard case .shape(_, let payload) = try #require(model.document.object(id: id)) else {
            Issue.record("expected shape")
            return
        }
        #expect(payload.rect.cgRect.origin == CGPoint(x: 10, y: 0))
    }

    @Test @MainActor func hitTestFindsTopmost() throws {
        let model = try Self.model()
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 60, height: 60))
        model.addShape(kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 60, height: 60))
        let top = try #require(model.document.objects.last?.id)
        #expect(model.hitTest(at: CGPoint(x: 20, y: 20)) == top)
        // (-5,30) sits in the lower shape's hit slop but left of the
        // top shape's, so the lower shape wins.
        #expect(model.hitTest(at: CGPoint(x: -5, y: 30)) == model.document.objects.first?.id)
        #expect(model.hitTest(at: CGPoint(x: 100, y: 70)) == nil)
    }

    @Test @MainActor func cropSessionCommitsAndCancels() throws {
        let model = try Self.model()
        model.beginCrop()
        #expect(model.cropSession != nil)
        model.updateCrop(rect: CGRect(x: 10, y: 10, width: 50, height: 50))
        model.commitCrop()
        #expect(model.document.canvas.cropRect.cgRect == CGRect(x: 10, y: 10, width: 50, height: 50))
        #expect(model.cropSession == nil)
        model.beginCrop()
        model.cancelCrop()
        #expect(model.cropSession == nil)
        #expect(model.tool == .select)
    }

    @Test @MainActor func resizeRotateFlipRoundTrip() throws {
        let model = try Self.model()
        model.resizeDocument(to: CGSize(width: 60, height: 40))
        #expect(model.document.baseSize == CGSize(width: 60, height: 40))
        model.undo()
        #expect(model.document.baseSize == CGSize(width: 120, height: 80))
        model.rotate(clockwise: true)
        #expect(model.document.baseSize == CGSize(width: 80, height: 120))
        model.flip(horizontal: true)
        #expect(model.document.baseSize == CGSize(width: 80, height: 120))
    }

    @Test @MainActor func backgroundSetAndRemove() throws {
        let model = try Self.model()
        #expect(model.backgroundStyle == nil)
        model.updateBackgroundStyle { $0.fill = .library(designID: "linear-dusk") }
        #expect(model.backgroundStyle?.fill == .library(designID: "linear-dusk"))
        #expect(model.flattenedImage() != nil)
        model.undo()
        #expect(model.backgroundStyle == nil)
        model.updateBackgroundStyle { $0.fill = .library(designID: "linear-dusk") }
        model.removeBackground()
        #expect(model.backgroundStyle == nil)
    }

    @Test @MainActor func escapeActionLayers() throws {
        let model = try Self.model()
        model.tool = .arrow
        var cancelled = false
        #expect(model.performEscapeAction(cancelGesture: { cancelled = true }))
        #expect(model.tool == .select)
        #expect(!cancelled)
        model.addText(at: CGPoint(x: 0, y: 0))
        #expect(model.performEscapeAction(cancelGesture: {}))
        // Empty draft removes the placeholder text object.
        #expect(model.document.objects.isEmpty)
        model.gestureActive = true
        #expect(model.performEscapeAction(cancelGesture: { cancelled = true }))
        #expect(cancelled)
    }

    @Test @MainActor func canvasSamplingReadsRenderedPixel() throws {
        let model = try Self.model()
        // Top-left quadrant of the card is red.
        let color = try #require(model.sampleCanvas(at: CGPoint(x: 10, y: 10)))
        #expect(color.red > 0.9 && color.green < 0.1 && color.blue < 0.1)
        #expect(model.sampleCanvas(at: CGPoint(x: 1000, y: 1000)) == nil)
    }

    @Test @MainActor func flattenCachesPerRevision() throws {
        let model = try Self.model()
        _ = try #require(model.flattenedImage())
        #expect(model.renderedRevision == model.document.revision)
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(model.renderedRevision == model.document.revision)
    }

    @Test @MainActor func objectCopyPasteRoundTripsWithFreshIDs() throws {
        let model = try Self.model()
        // A named board: never the shared general pasteboard.
        model.objectPasteboard = NSPasteboard(name: NSPasteboard.Name("OpenCaptureObjectTest"))
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        let id = try #require(model.document.objects.first?.id)
        model.select(id: id, additive: false)
        #expect(model.copySelectionToPasteboard())
        model.select(id: nil, additive: false)
        #expect(model.pasteObjectsFromPasteboard())
        #expect(model.document.objects.count == 2)
        let ids = Set(model.document.objects.map { $0.id })
        #expect(ids.count == 2)
    }

}

/// Pasteboard-payload regressions (ANN-15) kept separate to stay
/// within the body-length rule.
@Suite struct EditorPastePayloadTests {
    @Test @MainActor func crossDocumentPasteCarriesImagePixels() throws {
        // ANN-15: the destination document has a *different* asset
        // under the same name; the pasted image must show the copied
        // pixels, not the destination's same-named file.
        let source = try EditorModelTests.model()
        let sourcePixels = try #require(SyntheticCaptureImage.solid(width: 8, height: 8, red: 1, green: 0, blue: 0))
        source.registerAsset(name: "assets/image-1.png", image: sourcePixels)
        source.perform(
            AddObjectCommand(
                object: .image(
                    id: UUID(),
                    object: ImageObject(
                        assetName: "assets/image-1.png",
                        rect: CodableRect(CGRect(x: 0, y: 0, width: 8, height: 8))))))
        let sourceID = try #require(
            source.document.objects.first { if case .image = $0 { return true } else { return false } }?.id)
        source.select(id: sourceID, additive: false)
        source.objectPasteboard = NSPasteboard(name: NSPasteboard.Name("OpenCaptureCrossDocTest"))
        #expect(source.copySelectionToPasteboard())

        let destination = try EditorModelTests.model()
        // Conflicting same-named asset: green, not red.
        let conflicting = try #require(
            SyntheticCaptureImage.solid(width: 8, height: 8, red: 0, green: 1, blue: 0))
        destination.registerAsset(name: "assets/image-1.png", image: conflicting)
        destination.objectPasteboard = source.objectPasteboard
        #expect(destination.pasteObjectsFromPasteboard())
        #expect(destination.document.objects.count == 1)
        guard case .image(_, let pasted)? = destination.document.objects.first else {
            Issue.record("pasted object should be an image")
            return
        }
        #expect(pasted.assetName != "assets/image-1.png", "pasted image must own a fresh asset name")
        let pastedImage = try #require(destination.document.imageAssets[pasted.assetName])
        let pixel = try #require(SyntheticCaptureImage.pixel(pastedImage, pointX: 4, pointY: 4))
        #expect(pixel.red > 200 && pixel.green < 80, "pasted pixels are the copied red, not the local green")
    }

    @Test @MainActor func legacyObjectArrayStillPastes() throws {
        let model = try EditorModelTests.model()
        let board = NSPasteboard(name: NSPasteboard.Name("OpenCaptureLegacyTest"))
        let legacy = [
            AnnotationObject.shape(
                id: UUID(),
                object: ShapeObject(kind: .rectangle, rect: CodableRect(CGRect(x: 1, y: 1, width: 6, height: 6))))
        ]
        let data = try JSONEncoder().encode(legacy)
        board.setData(data, forType: AnnotationPasteboard.objectsType)
        model.objectPasteboard = board
        #expect(model.pasteObjectsFromPasteboard())
        #expect(model.document.objects.count == 1)
    }
}

@Suite struct EditorP1WaveTests {
    @Test @MainActor func multiSelectionDragIsOneUndoStep() throws {
        let model = try EditorModelTests.model()
        model.addArrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 10, y: 10))
        model.addShape(kind: .rectangle, rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        let ids = model.document.objects.map(\.id)
        model.selection = Set(ids)
        let before = model.document.objects
        let moved = model.document.objects.map { _ in true }
        model.moveSelection(by: CGVector(dx: 5, dy: 7), axisLock: false)
        model.moveSelection(by: CGVector(dx: 3, dy: 1), axisLock: false)
        #expect(model.document.objects != before)
        #expect(moved.count == 2)
        // ANN-16: the whole grouped gesture is ONE undo step.
        model.undo()
        #expect(model.document.objects == before)
        // One more undo removes both objects (created in one session
        // before selection); the key assertion above is that a single
        // undo restored BOTH moved objects.
        #expect(model.document.objects.count == 2)
    }

    @Test @MainActor func defaultBackgroundDesignAppliesAndIgnoresStaleIDs() throws {
        let model = try EditorModelTests.model()
        #expect(model.backgroundStyle == nil)
        model.applyDefaultBackgroundDesign()
        let defaultID = OCSettingsSnapshot.defaults.defaultBackgroundDesignID
        #expect(model.backgroundStyle?.fill == .library(designID: defaultID))

        // A stale/unknown preference keeps the current style instead of
        // rendering a broken design reference.
        var stale = OCSettingsSnapshot.defaults
        stale.defaultBackgroundDesignID = "not-a-design"
        let base = try #require(SyntheticCaptureImage.quadrantCard(width: 120, height: 80))
        let document = AnnotationDocument(baseImage: base)
        let envelope = ProjectEnvelope(kind: .annotation, appVersion: "0.0-test", payload: [:])
        let project = LoadedProject(document: document, envelope: envelope, compatibility: .compatible)
        let staleModel = EditorModel(
            project: project, documentName: "Stale", settings: stale,
            textBoundsProvider: FakeBoundsProvider(bounds: []))
        staleModel.applyDefaultBackgroundDesign()
        #expect(staleModel.backgroundStyle == nil)
    }

    @MainActor @Test func customBackgroundAssetReplacementInvalidatesCacheAndSkipsPresetSave() throws {
        let model = try EditorModelTests.model()
        let red = try #require(SyntheticCaptureImage.solid(width: 32, height: 32, red: 1, green: 0, blue: 0))
        let blue = try #require(SyntheticCaptureImage.solid(width: 32, height: 32, red: 0, green: 0, blue: 1))
        model.registerAsset(name: "assets/bg.png", image: red)
        model.updateBackgroundStyle {
            $0.fill = .customImage(assetName: "assets/bg.png")
            $0.padding = 20
        }
        let first = try #require(model.flattenedImage())
        let firstPixel = try #require(SyntheticCaptureImage.pixel(first, pointX: 2, pointY: 2))
        #expect(firstPixel.red > 200 && firstPixel.blue < 40)

        model.registerAsset(name: "assets/bg.png", image: blue)
        model.updateBackgroundStyle { $0.padding = 20 }
        // Force revision bump with identical assetName; assetID must invalidate background cache.
        model.setBackground(.styled(BackgroundStyle(fill: .customImage(assetName: "assets/bg.png"), padding: 20)))
        let second = try #require(model.flattenedImage())
        let secondPixel = try #require(SyntheticCaptureImage.pixel(second, pointX: 2, pointY: 2))
        #expect(secondPixel.blue > 200 && secondPixel.red < 40)

        let beforePresets = model.backgroundPresetRows.count
        model.saveBackgroundPreset(name: "ShouldSkip")
        #expect(model.backgroundPresetRows.count == beforePresets)
    }
}

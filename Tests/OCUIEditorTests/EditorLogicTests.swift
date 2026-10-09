import CoreGraphics
import Foundation
import OCAnnotation
import OCSettings
import OCUIEditor
import TestSupport
import Testing

@Suite struct EditorShortcutTests {
    @Test func everyToolHasAUniqueKey() {
        var seen: Set<String> = []
        for tool in EditorToolID.allCases {
            let key = EditorShortcuts.key(for: tool)
            #expect(EditorShortcuts.tool(for: key) == tool)
            #expect(!seen.contains(key))
            seen.insert(key)
        }
    }

    @Test func unknownKeysSelectNothing() {
        #expect(EditorShortcuts.tool(for: "q") == nil)
        #expect(EditorShortcuts.tool(for: "") == nil)
        #expect(EditorShortcuts.tool(for: "7") == nil)
    }

    @Test func sizePresetsCoverStrokesFontsAndIntensity() {
        #expect(EditorShortcuts.sizePreset(tool: .arrow, key: "1") == 2)
        #expect(EditorShortcuts.sizePreset(tool: .arrow, key: "6") == 16)
        #expect(EditorShortcuts.sizePreset(tool: .text, key: "3") == 24)
        #expect(EditorShortcuts.sizePreset(tool: .blur, key: "2") == 8)
        #expect(EditorShortcuts.sizePreset(tool: .select, key: "1") == nil)
        #expect(EditorShortcuts.sizePreset(tool: .arrow, key: "9") == nil)
    }

    @Test func toolKeysBlockedWhileEditingOrComposing() {
        #expect(EditorShortcuts.mayHandleKey(isEditingText: false, isComposing: false, hasCommandOrControl: false))
        #expect(!EditorShortcuts.mayHandleKey(isEditingText: true, isComposing: false, hasCommandOrControl: false))
        #expect(!EditorShortcuts.mayHandleKey(isEditingText: false, isComposing: true, hasCommandOrControl: false))
        #expect(!EditorShortcuts.mayHandleKey(isEditingText: false, isComposing: false, hasCommandOrControl: true))
    }
}

@Suite struct EscapeLayerTests {
    @Test func innermostLayerOrdering() {
        #expect(EscapeState().innermost == .windowClose)
        #expect(EscapeState(tool: .arrow).innermost == .activeTool)
        #expect(EscapeState(editingTextID: UUID(), tool: .arrow).innermost == .inlineTextEditing)
        #expect(EscapeState(gestureActive: true, editingTextID: UUID()).innermost == .activeGesture)
        #expect(EscapeState(isComposing: true, gestureActive: true).innermost == .textComposition)
    }
}

@Suite struct CanvasGeometryTests {
    private static func geometry() -> CanvasGeometry {
        CanvasGeometry(
            extent: CGRect(x: -10, y: -20, width: 120, height: 100),
            imageSize: CGSize(width: 240, height: 200),
            proxyScale: 0.5, zoom: 2,
            imageOrigin: .zero)
    }

    @Test func scaleMultipliesProxyAndZoom() {
        #expect(Self.geometry().scale == 1)
        #expect(Self.geometry().displayedSize == CGSize(width: 240, height: 200))
    }

    @Test func conversionsRoundTrip() {
        let geometry = Self.geometry()
        let canvas = CGPoint(x: 30, y: 40)
        let view = geometry.canvasToView(canvas)
        #expect(view == CGPoint(x: 40, y: 60))
        let back = geometry.viewToCanvas(view)
        #expect(abs(back.x - canvas.x) < 0.001 && abs(back.y - canvas.y) < 0.001)
    }

    @Test func rectConversionScalesAndOffsets() {
        let geometry = Self.geometry()
        let view = geometry.canvasRectToView(CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(view == CGRect(x: 10, y: 20, width: 10, height: 10))
    }
}

@Suite struct HitTestingTests {
    @Test func rectObjectsExposeEightHandles() {
        let object = AnnotationObject.shape(
            id: UUID(),
            object: ShapeObject(kind: .rectangle, rect: CodableRect(CGRect(x: 10, y: 10, width: 40, height: 20))))
        let handles = CanvasHitTesting.handles(for: object)
        #expect(handles.count == 8)
        #expect(handles.contains { $0.0 == .topLeft && $0.1 == CGPoint(x: 10, y: 10) })
        #expect(handles.contains { $0.0 == .bottomRight && $0.1 == CGPoint(x: 50, y: 30) })
    }

    @Test func arrowsExposeEndpointsOnly() {
        let object = AnnotationObject.arrow(
            id: UUID(),
            object: ArrowObject(start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 10, y: 10)))
        let handles = CanvasHitTesting.handles(for: object)
        #expect(handles.count == 2)
    }

    @Test func pencilAndCountersHaveNoHandles() {
        let pencil = AnnotationObject.pencil(id: UUID(), object: PencilObject(points: []))
        #expect(CanvasHitTesting.handles(for: pencil).isEmpty)
        let counter = AnnotationObject.counter(
            id: UUID(), object: CounterObject(number: 1, center: CodablePoint(x: 0, y: 0)))
        #expect(CanvasHitTesting.handles(for: counter).isEmpty)
    }

    @Test func handleHitUsesSlop() {
        let handles = CanvasHitTesting.rectHandles(CGRect(x: 10, y: 10, width: 40, height: 20))
        #expect(CanvasHitTesting.hitHandle(at: CGPoint(x: 11, y: 12), handles: handles, slop: 5) == .topLeft)
        #expect(CanvasHitTesting.hitHandle(at: CGPoint(x: 30, y: 20), handles: handles, slop: 2) == nil)
    }

    @Test func resizeDragsOppositeCorner() {
        let rect = CGRect(x: 10, y: 10, width: 40, height: 20)
        let resized = CanvasHitTesting.resize(
            rect: rect, handle: .bottomRight, to: CGPoint(x: 70, y: 50), square: false)
        #expect(resized == CGRect(x: 10, y: 10, width: 60, height: 40))
        let moved = CanvasHitTesting.resize(rect: rect, handle: .topLeft, to: CGPoint(x: 0, y: 0), square: false)
        #expect(moved == CGRect(x: 0, y: 0, width: 50, height: 30))
    }

    @Test func squareResizeKeepsDraggedCornerUnderPointer() {
        let rect = CGRect(x: 10, y: 10, width: 40, height: 20)
        let resized = CanvasHitTesting.resize(rect: rect, handle: .bottomRight, to: CGPoint(x: 70, y: 30), square: true)
        #expect(resized.width == resized.height)
        #expect(resized.maxX == 70)
    }

    @Test func degenerateResizeKeepsOriginal() {
        let rect = CGRect(x: 10, y: 10, width: 40, height: 20)
        #expect(
            CanvasHitTesting.resize(rect: rect, handle: .bottomRight, to: CGPoint(x: 11, y: 11), square: false) == rect)
    }

    @Test func lineConstrainSnapsTo45Degrees() {
        let snapped = CanvasHitTesting.constrainLine(
            start: CGPoint(x: 0, y: 0), current: CGPoint(x: 100, y: 10), axis: true)
        // Near-horizontal snaps to exactly horizontal.
        #expect(abs(snapped.y) < 0.01)
        #expect(abs(snapped.x - 100) < 1)
        let free = CanvasHitTesting.constrainLine(
            start: CGPoint(x: 0, y: 0), current: CGPoint(x: 100, y: 10), axis: false)
        #expect(free == CGPoint(x: 100, y: 10))
    }
}

@Suite struct GuideTests {
    @Test func snapFindsCanvasCenter() {
        let canvas = CGRect(x: 0, y: 0, width: 200, height: 100)
        // Moving rect center-x at 101: within threshold of 100.
        let result = AlignmentGuides.snap(
            origin: CGPoint(x: 91, y: 10), size: CGSize(width: 20, height: 20),
            canvas: canvas, others: [], threshold: 4)
        #expect(result.origin.x == 90)
        #expect(result.guides.contains { $0.orientation == .vertical && $0.position == 100 })
    }

    @Test func snapFindsNeighborEdges() {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 400)
        let other = CGRect(x: 100, y: 100, width: 50, height: 50)
        // Moving left edge at 148: snaps to the neighbor's right (150).
        let result = AlignmentGuides.snap(
            origin: CGPoint(x: 148, y: 200), size: CGSize(width: 30, height: 30),
            canvas: canvas, others: [other], threshold: 4)
        #expect(result.origin.x == 150)
    }

    @Test func noSnapBeyondThreshold() {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 400)
        let result = AlignmentGuides.snap(
            origin: CGPoint(x: 123, y: 77), size: CGSize(width: 30, height: 30),
            canvas: canvas, others: [], threshold: 4)
        #expect(result.origin == CGPoint(x: 123, y: 77))
        #expect(result.guides.isEmpty)
    }
}

@Suite struct DisplayProxyTests {
    @Test func smallImagesStayFullResolution() {
        #expect(DisplayProxy.policy(imageSize: CGSize(width: 8000, height: 6000)).scale == 1)
        #expect(!DisplayProxy.policy(imageSize: CGSize(width: 8000, height: 6000)).isScaled)
    }

    @Test func hugeImagesScaleToLimit() {
        let policy = DisplayProxy.policy(imageSize: CGSize(width: 2000, height: 20000))
        #expect(policy.isScaled)
        #expect(abs(policy.scale - 8192.0 / 20000.0) < 0.0001)
    }
}

@Suite struct CropSessionTests {
    @Test func freeAspectLeavesRectUntouched() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(CropSession.constrain(rect, to: .free, anchor: .zero) == rect)
    }

    @Test func squareAspectPinsRatioKeepingAnchor() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        let constrained = CropSession.constrain(rect, to: .square, anchor: CGPoint(x: 100, y: 50))
        #expect(constrained.width == constrained.height)
        #expect(constrained.maxX == 100 && constrained.maxY == 50)
    }

    @Test func ratioAspectFitsInsideDrag() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let constrained = CropSession.constrain(rect, to: .wide16x9, anchor: .zero)
        #expect(abs(constrained.width / constrained.height - 16.0 / 9.0) < 0.01)
        #expect(constrained.width <= 200 && constrained.height <= 100)
    }
}

@Suite struct EditorCatalogTests {
    @Test func catalogCoversEveryKey() throws {
        let url = try #require(OCUIEditorBundle.bundle.url(forResource: "Localizable", withExtension: "xcstrings"))
        let data = try Data(contentsOf: url)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        for key in EditorStrings.allKeys {
            let entry = try #require(strings[key] as? [String: Any], "missing catalog key \(key)")
            #expect(entry["localizations"] != nil)
        }
        // No orphan keys: the catalog holds exactly the referenced set.
        #expect(Set(strings.keys) == Set(EditorStrings.allKeys))
    }
}

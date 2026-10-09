import AppKit
import CoreGraphics
import Foundation
import OCAnnotation
import Testing

@testable import OCUIEditor

/// The canvas accessibility layer: the surface exposes a label, role,
/// value, and one child element per object; pressing a child selects
/// it. Object-kind titles cover every case.
@Suite struct CanvasAccessibilityTests {
    @MainActor
    private static func surface() -> EditorCanvasNSView {
        EditorCanvasNSView(
            geometryProvider: { nil },
            onPress: { _ in },
            onDrag: { _ in },
            onRelease: { _ in },
            cursorProvider: { .arrow })
    }

    @Test @MainActor func surfaceExposesLabelRoleAndSummary() {
        let view = Self.surface()
        #expect(view.isAccessibilityElement())
        #expect(view.accessibilityRole() == .group)
        #expect(!(view.accessibilityLabel() ?? "").isEmpty)
        #expect(!(view.accessibilityHelp() ?? "").isEmpty)
        #expect(view.accessibilityChildren() == nil)
        view.updateAccessibility(summary: "3 objects, 1 selected", selection: [], kinds: [:])
        #expect((view.accessibilityValue() as? String) == "3 objects, 1 selected")
    }

    @Test @MainActor func childrenMirrorSnapshotAndPressSelects() throws {
        let view = Self.surface()
        let first = UUID()
        let second = UUID()
        view.accessibilityObjects = [
            CanvasAccessibilityObject(
                id: first, label: "Arrow",
                canvasRect: CGRect(x: 0, y: 0, width: 10, height: 10)),
            CanvasAccessibilityObject(
                id: second, label: "Text, selected",
                canvasRect: CGRect(x: 20, y: 20, width: 10, height: 10)),
        ]
        let elements = try #require(view.accessibilityChildren() as? [CanvasObjectElement])
        #expect(elements.count == 2)
        #expect(elements.first?.accessibilityLabel() == "Arrow")
        #expect(elements.first?.accessibilityRole() == .image)
        #expect(elements.first?.accessibilityIdentifier() == first.uuidString)
        var pressed: [UUID] = []
        view.onAccessibilitySelect = { pressed.append($0) }
        #expect(elements.first?.accessibilityPerformPress() == true)
        #expect(pressed == [first])
    }

    @Test @MainActor func childFrameFollowsViewGeometry() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false)
        let view = Self.surface()
        view.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        window.contentView?.addSubview(view)
        view.geometryProvider = {
            CanvasGeometry(
                extent: CGRect(x: 0, y: 0, width: 100, height: 100),
                imageSize: CGSize(width: 100, height: 100),
                proxyScale: 1, zoom: 1, imageOrigin: .zero)
        }
        view.accessibilityObjects = [
            CanvasAccessibilityObject(
                id: UUID(), label: "Shape",
                canvasRect: CGRect(x: 10, y: 20, width: 30, height: 40))
        ]
        let children = try #require(view.accessibilityChildren() as? [CanvasObjectElement])
        let frame = try #require(children.first?.accessibilityFrame())
        // Canvas (10,20,30,40) top-left origin maps through the flipped
        // view to bottom-left screen (10,40,30,40).
        #expect(frame == CGRect(x: 10, y: 40, width: 30, height: 40))
        // Scrolling moves the surface: frame-change posts refresh the
        // cached frames so VoiceOver keeps tracking the object.
        #expect(view.postsFrameChangedNotifications)
        view.setFrameOrigin(NSPoint(x: 5, y: 7))
        NotificationCenter.default.post(
            name: NSView.frameDidChangeNotification, object: view)
        #expect(children.first?.accessibilityFrame() == CGRect(x: 15, y: 47, width: 30, height: 40))
    }

    @Test func everyObjectKindHasANonEmptyTitle() {
        let point = CodablePoint(CGPoint(x: 1, y: 1))
        let other = CodablePoint(CGPoint(x: 9, y: 9))
        let rect = CodableRect(CGRect(x: 0, y: 0, width: 10, height: 10))
        let objects: [AnnotationObject] = [
            .arrow(id: UUID(), object: ArrowObject(start: point, end: other)),
            .line(id: UUID(), object: LineObject(start: point, end: other)),
            .shape(id: UUID(), object: ShapeObject(kind: .rectangle, rect: rect)),
            .pencil(id: UUID(), object: PencilObject(points: [point, other])),
            .highlighter(id: UUID(), object: HighlighterObject(rect: rect)),
            .text(id: UUID(), object: TextObject(text: "hi", frame: rect)),
            .counter(id: UUID(), object: CounterObject(number: 1, center: point)),
            .spotlight(id: UUID(), object: SpotlightObject(rect: rect)),
            .obscure(id: UUID(), object: ObscureObject(rect: rect, effect: .pixelate)),
            .image(id: UUID(), object: ImageObject(assetName: "assets/image-1.png", rect: rect)),
            .unknown(id: UUID(), type: "future", raw: [:]),
        ]
        #expect(objects.count == 11)
        for object in objects {
            #expect(!ObjectKindTitles.title(for: object).isEmpty, "missing kind title")
        }
    }
}

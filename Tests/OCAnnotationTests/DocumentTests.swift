import CoreGraphics
import Foundation
import OCAnnotation
import TestSupport
import Testing

/// Shared annotation fixtures: small deterministic documents.
enum AnnotationFixtures {
    static func base(width: Int = 120, height: Int = 80) throws -> CGImage {
        try #require(SyntheticCaptureImage.quadrantCard(width: width, height: height))
    }

    static func solidBase(width: Int = 120, height: Int = 80, red: Double = 1, green: Double = 1, blue: Double = 1)
        throws -> CGImage
    {
        try #require(SyntheticCaptureImage.solid(width: width, height: height, red: red, green: green, blue: blue))
    }

    static func document(width: Int = 120, height: Int = 80) throws -> AnnotationDocument {
        AnnotationDocument(baseImage: try base(width: width, height: height))
    }

    static func arrow(at origin: CGPoint = CGPoint(x: 10, y: 10)) -> AnnotationObject {
        .arrow(
            id: UUID(),
            object: ArrowObject(
                start: CodablePoint(origin),
                end: CodablePoint(CGPoint(x: origin.x + 40, y: origin.y + 20))))
    }

    static func counter(number: Int = 1, center: CGPoint = CGPoint(x: 60, y: 40)) -> AnnotationObject {
        .counter(id: UUID(), object: CounterObject(number: number, center: CodablePoint(center)))
    }

    static func opaqueFill(rect: CGRect) -> AnnotationObject {
        .obscure(
            id: UUID(),
            object: ObscureObject(rect: CodableRect(rect), effect: .opaqueFill))
    }
}

/// White base with one solid rect painted under `mask` (canvas coords).
enum MaskedFixture {
    struct Paint: Sendable {
        var red: CGFloat
        var green: CGFloat
        var blue: CGFloat
    }

    static func base(width: Int, height: Int, mask: CGRect, paint: Paint) -> CGImage? {
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let white = CGColor(colorSpace: space, components: [1, 1, 1, 1]),
            let paintColor = CGColor(colorSpace: space, components: [paint.red, paint.green, paint.blue, 1])
        else {
            return nil
        }
        context.setFillColor(white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(paintColor)
        context.fill(
            CGRect(
                x: mask.minX, y: CGFloat(height) - mask.maxY,
                width: mask.width, height: mask.height))
        return context.makeImage()
    }
}

@Suite struct AnnotationDocumentTests {
    @Test func freshDocumentIsCleanIdentityCanvas() throws {
        let document = try AnnotationFixtures.document()
        #expect(!document.isDirty)
        #expect(document.canvas.cropRect.cgRect == CGRect(x: 0, y: 0, width: 120, height: 80))
        #expect(document.objects.isEmpty)
        #expect(document.nextCounterNumber == 1)
    }

    @Test func addCommandMarksDirtyAndBumpsRevision() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &document)
        #expect(document.isDirty)
        #expect(document.revision == 1)
        #expect(document.objects.count == 1)
    }

    @Test func renderOrderPinsCountersOnTop() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.counter()), on: &document)
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &document)
        let order = document.renderOrder
        #expect(order.count == 2)
        #expect(order.last?.isCounter == true)
    }

    @Test func unknownObjectsSkippedInRenderOrder() throws {
        var document = try AnnotationFixtures.document()
        document.objects = [
            .unknown(id: UUID(), type: "future-gadget", raw: [:]),
            AnnotationFixtures.arrow(),
        ]
        #expect(document.renderOrder.count == 1)
    }

    @Test func contentExtentUnionsCropAndObjects() throws {
        var document = try AnnotationFixtures.document()
        document.objects = [
            .shape(
                id: UUID(),
                object: ShapeObject(
                    kind: .rectangle,
                    rect: CodableRect(CGRect(x: 100, y: 60, width: 60, height: 40))))
        ]
        let extent = document.contentExtent
        #expect(extent == CGRect(x: 0, y: 0, width: 164, height: 104))
    }

    @Test func counterIncrementTracksHighestNumber() throws {
        var document = try AnnotationFixtures.document()
        var stack = CommandStack()
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.counter(number: 5)), on: &document)
        #expect(document.nextCounterNumber == 6)
    }

    @Test func undoBackToSavedStateRestoresCleanDirtyFlag() throws {
        var document = try AnnotationFixtures.document()
        document.markSaved()
        #expect(!document.isDirty)
        var stack = CommandStack()
        try stack.perform(AddObjectCommand(object: AnnotationFixtures.arrow()), on: &document)
        #expect(document.isDirty)
        try stack.undo(on: &document)
        #expect(!document.isDirty)
        try stack.redo(on: &document)
        #expect(document.isDirty)
        // Recovered documents remain dirty even after undo until explicitly saved.
        try stack.undo(on: &document)
        document.markRecovered()
        #expect(document.isDirty)
        document.markSaved()
        #expect(!document.isDirty)
    }
}

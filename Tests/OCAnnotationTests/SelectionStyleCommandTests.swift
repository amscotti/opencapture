import CoreGraphics
import Foundation
import OCAnnotation
import OCCore
import Testing

@Suite struct SelectionStyleCommandTests {
    @Test func invalidBatchesCannotPartiallyMutateTheDocument() throws {
        var document = try AnnotationFixtures.document()
        let first = AnnotationObject.shape(
            id: UUID(),
            object: ShapeObject(kind: .rectangle, rect: CodableRect(CGRect(x: 0, y: 0, width: 20, height: 20))))
        let missing = AnnotationObject.line(
            id: UUID(), object: LineObject(start: CodablePoint(x: 0, y: 0), end: CodablePoint(x: 10, y: 10)))
        document.objects = [first]
        let after = [first, missing].map { AnnotationRestyling.apply(.strokeWidth(10), to: $0) }
        let command = UpdateObjectsCommand(before: [first, missing], after: after, label: "fixture")
        #expect(throws: OCError.self) { try command.apply(to: &document) }
        #expect(document.objects == [first])
    }

    @Test func recoloringOpaqueRedactionCannotMakeItTransparent() {
        let object = AnnotationObject.obscure(
            id: UUID(),
            object: ObscureObject(
                rect: CodableRect(CGRect(x: 0, y: 0, width: 20, height: 20)), effect: .opaqueFill))
        let changed = AnnotationRestyling.apply(
            .color(AnnotationColor(red: 1, green: 0, blue: 0, alpha: 0)), to: object)
        guard case .obscure(_, let payload) = changed else { return }
        #expect(payload.fill.alpha == 1 && payload.fill.red == 1)
    }

    @Test func unknownObjectsKeepTheirOpaquePayloadDuringStyleEdits() {
        let object = AnnotationObject.unknown(id: UUID(), type: "future", raw: ["retained": .string("value")])
        #expect(AnnotationRestyling.apply(.strokeWidth(10), to: object) == object)
        #expect(AnnotationRestyling.apply(.textStyle(.title), to: object) == object)
    }
}

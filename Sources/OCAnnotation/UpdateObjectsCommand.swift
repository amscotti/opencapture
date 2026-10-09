import Foundation
import OCCore

/// Replaces an ordered selection atomically as one undoable edit (ANN-15/16).
/// Coalescing always includes the affected identities, so independent
/// selections cannot share an undo transaction even with the same field key.
public struct UpdateObjectsCommand: AnnotationCommand, Sendable {
    public let before: [AnnotationObject]
    public let after: [AnnotationObject]
    public let label: String
    private let fieldKey: String?

    public init(before: [AnnotationObject], after: [AnnotationObject], label: String, coalesceKey: String? = nil) {
        self.before = before
        self.after = after
        self.label = label
        self.fieldKey = coalesceKey
    }

    public var coalesceKey: String? {
        fieldKey.map { $0 + ":" + after.map { $0.id.uuidString }.sorted().joined(separator: ",") }
    }

    public func apply(to document: inout AnnotationDocument) throws { try replace(after, in: &document) }
    public func revert(to document: inout AnnotationDocument) throws { try replace(before, in: &document) }

    private func replace(_ objects: [AnnotationObject], in document: inout AnnotationDocument) throws {
        guard before.map(\.id) == after.map(\.id), Set(objects.map(\.id)).count == objects.count else {
            throw OCError(code: .annotationInvalid, details: ["reason": "invalid-object-batch"])
        }
        let indices = try objects.map { object in
            guard let index = document.indexOfObject(id: object.id) else {
                throw OCError(code: .annotationInvalid, details: ["reason": "missing-object"])
            }
            return index
        }
        for (index, object) in zip(indices, objects) { document.objects[index] = object }
        document.touch(sourceChanged: false)
    }
}

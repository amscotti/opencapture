import Foundation
import OCCore

/// Moves a multi-object selection as ONE undo step. Per-object
/// commands interleave coalesce keys by object ID, so a grouped drag
/// would otherwise register one native undo step per object per
/// gesture; this command carries the whole batch under a single key
/// and consecutive drag events coalesce on it.
public struct MoveSelectionCommand: AnnotationCommand, Sendable {
    public struct Move: Sendable, Equatable {
        public let before: AnnotationObject
        public let after: AnnotationObject

        public init(before: AnnotationObject, after: AnnotationObject) {
            self.before = before
            self.after = after
        }
    }

    public let moves: [Move]
    private let gestureID: UUID?
    public let label: String
    public var coalesceKey: String? { command.coalesceKey }

    public init(moves: [Move], gestureID: UUID? = nil, label: String = "Move") {
        self.moves = moves
        self.gestureID = gestureID
        self.label = label
    }

    public func apply(to document: inout AnnotationDocument) throws {
        try command.apply(to: &document)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        try command.revert(to: &document)
    }

    private var command: UpdateObjectsCommand {
        UpdateObjectsCommand(
            before: moves.map(\.before), after: moves.map(\.after), label: label,
            coalesceKey: "move-selection-\(gestureID?.uuidString ?? "continuous")")
    }
}

import CoreGraphics
import Foundation
import OCBackground
import OCCore

/// One undoable document mutation. Commands are values: `apply` moves
/// the document forward, `revert` restores the exact prior state.
/// Continuous gestures coalesce through `coalesceKey` — consecutive
/// commands with equal non-nil keys merge into one undo step.
public protocol AnnotationCommand: Sendable {
    /// Stable label for the Edit menu (e.g. "Add Arrow").
    var label: String { get }
    /// Non-nil keys merge consecutive same-key commands.
    var coalesceKey: String? { get }
    func apply(to document: inout AnnotationDocument) throws
    func revert(to document: inout AnnotationDocument) throws
}

extension AnnotationCommand {
    public var coalesceKey: String? {
        nil
    }
}

/// Per-document undo stack. A new command after undo invalidates redo;
/// zoom/pan view state lives outside the document and never touches
/// this stack.
public struct CommandStack: Sendable {
    private var undo: [any AnnotationCommand] = []
    private var redo: [any AnnotationCommand] = []
    private var mayCoalesce = false
    /// Bound on retained undo steps; oldest steps drop first.
    public var depthLimit: Int

    public init(depthLimit: Int = 200) {
        self.depthLimit = depthLimit
    }

    public var canUndo: Bool {
        !undo.isEmpty
    }

    public var canRedo: Bool {
        !redo.isEmpty
    }

    public var undoDepth: Int {
        undo.count
    }

    public var redoDepth: Int {
        redo.count
    }

    public var undoLabel: String? {
        undo.last?.label
    }

    public var redoLabel: String? {
        redo.last?.label
    }

    /// Applies `command` and pushes it. Consecutive same-key commands
    /// coalesce: the new command applies, but only one undo step is
    /// kept, reverting to the pre-gesture state.
    /// Returns true for a new undo step, false for a coalesced update;
    /// native undo adapters register exactly one inverse per step.
    @discardableResult
    public mutating func perform(_ command: any AnnotationCommand, on document: inout AnnotationDocument) throws -> Bool
    {
        if mayCoalesce, redo.isEmpty, let key = command.coalesceKey,
            let last = undo.last,
            last.coalesceKey == key,
            let merged = CoalescedCommand.merging(first: last, second: command)
        {
            try command.apply(to: &document)
            undo[undo.count - 1] = merged
            redo.removeAll()
            return false
        }
        try command.apply(to: &document)
        undo.append(command)
        mayCoalesce = true
        if undo.count > depthLimit {
            undo.removeFirst(undo.count - depthLimit)
        }
        redo.removeAll()
        return true
    }

    public mutating func undo(on document: inout AnnotationDocument) throws {
        breakCoalescing()
        guard let command = undo.popLast() else {
            return
        }
        try command.revert(to: &document)
        redo.append(command)
    }

    public mutating func redo(on document: inout AnnotationDocument) throws {
        breakCoalescing()
        guard let command = redo.popLast() else {
            return
        }
        try command.apply(to: &document)
        undo.append(command)
    }

    public mutating func clear() {
        undo.removeAll()
        redo.removeAll()
        breakCoalescing()
    }

    /// Ends a continuous gesture or inspector edit without changing the
    /// document. A later edit starts a separate undo transaction (ANN-16).
    public mutating func breakCoalescing() {
        mayCoalesce = false
    }
}

/// Coalesced gesture step: reverts with the first command's revert,
/// applies with the second command's apply. Only commands of the same
/// concrete type with equal keys merge.
private struct CoalescedCommand: AnnotationCommand {
    let first: any AnnotationCommand
    let second: any AnnotationCommand

    var label: String {
        second.label
    }

    var coalesceKey: String? {
        second.coalesceKey
    }

    func apply(to document: inout AnnotationDocument) throws {
        try second.apply(to: &document)
    }

    func revert(to document: inout AnnotationDocument) throws {
        try first.revert(to: &document)
    }

    static func merging(first: any AnnotationCommand, second: any AnnotationCommand) -> CoalescedCommand? {
        // A coalesced step keeps merging with later same-key commands:
        // unwrap to the original first so the type check and the revert
        // always reach the pre-gesture state.
        let base = (first as? CoalescedCommand)?.first ?? first
        guard type(of: base) == type(of: second) else {
            return nil
        }
        return CoalescedCommand(first: base, second: second)
    }
}

// MARK: - Concrete commands

/// Adds one object at the top of the z-order (counters stay above
/// everything by render order, not array position).
public struct AddObjectCommand: AnnotationCommand, Sendable {
    public let object: AnnotationObject
    public var label: String { "Add \(object.typeName.capitalized)" }

    public init(object: AnnotationObject) {
        self.object = object
    }

    public func apply(to document: inout AnnotationDocument) throws {
        document.objects.append(object)
        if case .counter(_, let counter) = object {
            document.nextCounterNumber = max(document.nextCounterNumber, counter.number + 1)
        }
        document.touch(sourceChanged: false)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        document.objects.removeAll { $0.id == object.id }
        if case .counter = object {
            // Recompute from the survivors so undoing a badge does not
            // skip numbers on the next placement (ANN-16); duplicates
            // keep their twin's numbering intact.
            let highest =
                document.objects.compactMap { item -> Int? in
                    if case .counter(_, let payload) = item { return payload.number }
                    return nil
                }.max() ?? 0
            document.nextCounterNumber = max(1, highest + 1)
        }
        document.touch(sourceChanged: false)
    }
}

/// Removes objects by ID, remembering their positions for revert.
public struct RemoveObjectsCommand: AnnotationCommand, Sendable {
    public let ids: [UUID]
    private let removed: [(index: Int, object: AnnotationObject)]
    public var label: String { ids.count == 1 ? "Delete Object" : "Delete \(ids.count) Objects" }

    public init(ids: [UUID], from document: AnnotationDocument) {
        self.ids = ids
        var captured: [(Int, AnnotationObject)] = []
        for (index, object) in document.objects.enumerated() where ids.contains(object.id) {
            captured.append((index, object))
        }
        self.removed = captured
    }

    public func apply(to document: inout AnnotationDocument) throws {
        document.objects.removeAll { ids.contains($0.id) }
        document.touch(sourceChanged: false)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        for (index, object) in removed.sorted(by: { $0.index < $1.index }) {
            document.objects.insert(object, at: min(index, document.objects.count))
        }
        document.touch(sourceChanged: false)
    }
}

/// Replaces one object wholesale (move, resize, restyle). Gestures
/// coalesce on the object ID so a drag is one undo step.
public struct UpdateObjectCommand: AnnotationCommand, Sendable {
    public let before: AnnotationObject
    public let after: AnnotationObject
    public var label: String { "Edit \(after.typeName.capitalized)" }
    public var coalesceKey: String? { "update-\(after.id.uuidString)" }

    public init(before: AnnotationObject, after: AnnotationObject) {
        self.before = before
        self.after = after
    }

    public func apply(to document: inout AnnotationDocument) throws {
        try replace(in: &document, with: after)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        try replace(in: &document, with: before)
    }

    private func replace(in document: inout AnnotationDocument, with object: AnnotationObject) throws {
        guard let index = document.indexOfObject(id: object.id) else {
            throw OCError(code: .annotationInvalid, details: ["reason": "missing-object"])
        }
        document.objects[index] = object
        document.touch(sourceChanged: false)
    }
}

/// Reorders objects (z-order control). Counters render on top by rule,
/// so reordering never needs to place anything above a counter.
public struct ReorderObjectsCommand: AnnotationCommand, Sendable {
    public let before: [UUID]
    public let after: [UUID]
    public var label: String { "Reorder Objects" }

    public init(before: [UUID], after: [UUID]) {
        self.before = before
        self.after = after
    }

    public func apply(to document: inout AnnotationDocument) throws {
        try reorder(in: &document, ids: after)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        try reorder(in: &document, ids: before)
    }

    private func reorder(in document: inout AnnotationDocument, ids: [UUID]) throws {
        var byID: [UUID: AnnotationObject] = [:]
        for object in document.objects {
            byID[object.id] = object
        }
        var next: [AnnotationObject] = []
        for id in ids {
            if let object = byID.removeValue(forKey: id) {
                next.append(object)
            }
        }
        // Objects created after this command keep their relative order
        // at the top rather than vanishing.
        next.append(contentsOf: document.objects.filter { byID[$0.id] != nil })
        document.objects = next
        document.touch(sourceChanged: false)
    }
}

/// Replaces the canvas state (crop/expand).
public struct SetCanvasCommand: AnnotationCommand, Sendable {
    public let before: CanvasState
    public let after: CanvasState
    public var label: String { "Crop" }
    public var coalesceKey: String? { "canvas" }

    public init(before: CanvasState, after: CanvasState) {
        self.before = before
        self.after = after
    }

    public func apply(to document: inout AnnotationDocument) throws {
        document.canvas = after
        document.touch(sourceChanged: true)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        document.canvas = before
        document.touch(sourceChanged: true)
    }
}

/// Replaces the background state.
public struct SetBackgroundCommand: AnnotationCommand, Sendable {
    public let before: BackgroundState
    public let after: BackgroundState
    public let coalesceKey: String?
    public var label: String { "Change Background" }

    public init(before: BackgroundState, after: BackgroundState, coalesceKey: String? = nil) {
        self.before = before
        self.after = after
        self.coalesceKey = coalesceKey
    }

    public func apply(to document: inout AnnotationDocument) throws {
        document.background = after
        document.touch(sourceChanged: false)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        document.background = before
        document.touch(sourceChanged: false)
    }
}

/// Groups multiple sub-commands into a single undoable step.
public struct BatchAnnotationCommand: AnnotationCommand, Sendable {
    public let label: String
    public let commands: [any AnnotationCommand]

    public init(label: String, commands: [any AnnotationCommand]) {
        self.label = label
        self.commands = commands
    }

    public func apply(to document: inout AnnotationDocument) throws {
        for command in commands {
            try command.apply(to: &document)
        }
    }

    public func revert(to document: inout AnnotationDocument) throws {
        for command in commands.reversed() {
            try command.revert(to: &document)
        }
    }
}

/// Adds a combined image: registers the asset and its object together
/// so undo removes both.
public struct AddImageCommand: AnnotationCommand, Sendable {
    public let assetName: String
    public let asset: CGImage
    public let object: AnnotationObject
    public var label: String { "Add Image" }

    public init(assetName: String, asset: CGImage, object: AnnotationObject) {
        self.assetName = assetName
        self.asset = asset
        self.object = object
    }

    public func apply(to document: inout AnnotationDocument) throws {
        document.imageAssets[assetName] = asset
        document.objects.append(object)
        document.touch(sourceChanged: false)
    }

    public func revert(to document: inout AnnotationDocument) throws {
        document.objects.removeAll { $0.id == object.id }
        if !document.objects.contains(where: { $0.assetName == assetName }) {
            document.imageAssets.removeValue(forKey: assetName)
        }
        document.touch(sourceChanged: false)
    }
}

extension AnnotationObject {
    var assetName: String? {
        if case .image(_, let payload) = self {
            return payload.assetName
        }
        return nil
    }
}

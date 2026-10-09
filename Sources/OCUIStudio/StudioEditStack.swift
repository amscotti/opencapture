import Foundation
import OCStudio

/// One undoable Studio mutation. Commands are values: `apply` moves
/// the document forward, `revert` restores the exact prior state.
/// Continuous gestures coalesce through `coalesceKey` — consecutive
/// commands with equal non-nil keys merge into one undo step.
/// Mirrors the annotation stack semantics over Studio decisions.
public protocol StudioCommand: Sendable {
    /// Stable label for the Edit menu (e.g. "Set Cursor Size").
    var label: String { get }
    /// Non-nil keys merge consecutive same-key commands.
    var coalesceKey: String? { get }
    func apply(to document: inout StudioProjectDocument)
    func revert(to document: inout StudioProjectDocument)
}

extension StudioCommand {
    public var coalesceKey: String? {
        nil
    }
}

/// Key-path value swap: the single command type behind every
/// inspector/slider/segment edit, so undo covers all decision types
/// (segments, zoom, cursor, clicks, keys, camera, background, blur,
/// audio) without per-type command classes. Key paths are immutable
/// and safe to share; the unchecked conformance records that.
public struct StudioValueCommand<Value: Sendable & Equatable>: @unchecked Sendable, StudioCommand {
    public var label: String
    public var coalesceKey: String?
    private var keyPath: WritableKeyPath<StudioProjectDocument, Value>
    private var old: Value
    private var new: Value

    public init(
        label: String,
        keyPath: WritableKeyPath<StudioProjectDocument, Value>,
        old: Value,
        new: Value,
        coalesceKey: String? = nil
    ) {
        self.label = label
        self.keyPath = keyPath
        self.old = old
        self.new = new
        self.coalesceKey = coalesceKey
    }

    public func apply(to document: inout StudioProjectDocument) {
        document[keyPath: keyPath] = new
    }

    public func revert(to document: inout StudioProjectDocument) {
        document[keyPath: keyPath] = old
    }
}

/// Whole-document swap for multi-field edits (smart-zoom generate,
/// segment surgery). The before/after values make revert exact.
public struct StudioReplaceCommand: StudioCommand {
    public var label: String
    public var coalesceKey: String?
    private var old: StudioProjectDocument
    private var new: StudioProjectDocument

    public init(label: String, old: StudioProjectDocument, new: StudioProjectDocument, coalesceKey: String? = nil) {
        self.label = label
        self.old = old
        self.new = new
        self.coalesceKey = coalesceKey
    }

    public func apply(to document: inout StudioProjectDocument) {
        document = new
    }

    public func revert(to document: inout StudioProjectDocument) {
        document = old
    }
}

/// Merged gesture step: applies like the latest command but reverts
/// to the pre-gesture state.
private struct StudioCoalesced: StudioCommand {
    var label: String
    var coalesceKey: String?
    var applyCommand: any StudioCommand
    var revertCommand: any StudioCommand

    func apply(to document: inout StudioProjectDocument) {
        applyCommand.apply(to: &document)
    }

    func revert(to document: inout StudioProjectDocument) {
        revertCommand.revert(to: &document)
    }

    static func merging(first: any StudioCommand, second: any StudioCommand) -> StudioCoalesced {
        let original = (first as? StudioCoalesced)?.revertCommand ?? first
        return StudioCoalesced(
            label: second.label, coalesceKey: second.coalesceKey,
            applyCommand: second, revertCommand: original)
    }
}

/// Per-document undo stack. A new command after undo invalidates
/// redo; playhead/zoom-pane view state lives outside the document
/// and never touches this stack.
public struct StudioCommandStack: Sendable {
    private var undo: [any StudioCommand] = []
    private var redo: [any StudioCommand] = []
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

    public var undoLabel: String? {
        undo.last?.label
    }

    public var redoLabel: String? {
        redo.last?.label
    }

    /// True for a new undo step; false for a coalesced gesture update.
    @discardableResult
    public mutating func perform(_ command: any StudioCommand, on document: inout StudioProjectDocument) -> Bool {
        if redo.isEmpty, let key = command.coalesceKey,
            let last = undo.last,
            last.coalesceKey == key
        {
            command.apply(to: &document)
            undo[undo.count - 1] = StudioCoalesced.merging(first: last, second: command)
            redo.removeAll()
            return false
        }
        command.apply(to: &document)
        undo.append(command)
        if undo.count > depthLimit {
            undo.removeFirst(undo.count - depthLimit)
        }
        redo.removeAll()
        return true
    }

    public mutating func undo(on document: inout StudioProjectDocument) {
        guard let command = undo.popLast() else {
            return
        }
        command.revert(to: &document)
        redo.append(command)
    }

    public mutating func redo(on document: inout StudioProjectDocument) {
        guard let command = redo.popLast() else {
            return
        }
        command.apply(to: &document)
        undo.append(command)
    }

    public mutating func clear() {
        undo.removeAll()
        redo.removeAll()
    }
}

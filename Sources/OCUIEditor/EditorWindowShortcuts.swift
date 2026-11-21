import AppKit
import Foundation

/// Editor window: owns an UndoManager for the model's bridged stack and
/// routes Esc, undo/redo, edit commands, and canvas shortcuts through
/// the responder chain. A focused text view keeps keys for composition.
final class EditorWindow: NSWindow {
    weak var editorModel: EditorModel?
    var onEscapeClose: (() -> Void)?
    var cancelGestureCallback: (() -> Void)?

    private let editorUndoManager = UndoManager()

    override var undoManager: UndoManager? {
        editorUndoManager
    }

    private var isTextResponder: Bool {
        if firstResponder is NSText {
            return true
        }
        if let textView = firstResponder as? NSTextView, textView.hasMarkedText() {
            return true
        }
        return false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !isTextResponder,
            event.type == .keyDown,
            let model = editorModel,
            model.editingTextID == nil,
            event.modifierFlags.intersection([.command, .control, .option]) == .command,
            event.charactersIgnoringModifiers?.lowercased() == "d"
        {
            model.duplicateSelection()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, !isTextResponder, let model = editorModel {
            if model.performEscapeAction(cancelGesture: { [weak self] in
                self?.cancelGestureCallback?()
            }) {
                return
            }
            onEscapeClose?()
            return
        }
        if !isTextResponder, handleShortcutKey(event) {
            return
        }
        super.keyDown(with: event)
    }

    private func handleShortcutKey(_ event: NSEvent) -> Bool {
        guard let model = editorModel, model.editingTextID == nil else {
            return false
        }
        let flags = event.modifierFlags
        let blocked = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)
        guard EditorShortcuts.mayHandleKey(isEditingText: false, isComposing: false, hasCommandOrControl: blocked)
        else {
            return false
        }
        if handleNavigationKey(event, model: model) {
            return true
        }
        return handleCharacterKey(event, model: model)
    }

    private func handleNavigationKey(_ event: NSEvent, model: EditorModel) -> Bool {
        let step = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
        switch event.keyCode {
        case 51, 117:
            model.deleteSelection()
            return true
        case 123:
            model.nudgeSelection(deltaX: -step, deltaY: 0)
            return true
        case 124:
            model.nudgeSelection(deltaX: step, deltaY: 0)
            return true
        case 126:
            model.nudgeSelection(deltaX: 0, deltaY: -step)
            return true
        case 125:
            model.nudgeSelection(deltaX: 0, deltaY: step)
            return true
        case 36 where model.cropSession != nil, 76 where model.cropSession != nil:
            model.commitCrop()
            return true
        case 48 where !(firstResponder is NSControl):
            model.cycleSelection(reverse: event.modifierFlags.contains(.shift))
            return true
        default:
            return false
        }
    }

    private func handleCharacterKey(_ event: NSEvent, model: EditorModel) -> Bool {
        guard let characters = event.charactersIgnoringModifiers, characters.count == 1 else {
            return false
        }
        if let tool = EditorShortcuts.tool(for: characters) {
            if tool == .crop {
                model.beginCrop()
            } else {
                model.tool = tool
            }
            return true
        }
        if model.applySizeShortcut(characters) {
            return true
        }
        if characters == "[" || characters == "]" {
            model.cycleSelection(reverse: characters == "[")
            return true
        }
        return false
    }
}

extension EditorWindow {
    @IBAction func saveProjectDocument(_ sender: Any?) {
        _ = sender
        editorModel?.exits.onSaveProject()
    }

    @IBAction func saveEditorProject(_ sender: Any?) {
        saveProjectDocument(sender)
    }

    @IBAction func saveEditorProjectAs(_ sender: Any?) {
        _ = sender
        editorModel?.exits.onSaveProjectAs()
    }

    @IBAction func exportEditorImage(_ sender: Any?) {
        _ = sender
        editorModel?.exits.onExportImage()
    }

    @IBAction func pinEditorImage(_ sender: Any?) {
        _ = sender
        editorModel?.exits.onPinRequest?()
    }

    @IBAction func printEditorImage(_ sender: Any?) {
        _ = sender
        editorModel?.exits.onPrint?()
    }

    @IBAction func undo(_ sender: Any?) {
        _ = sender
        editorModel?.undo()
    }

    @IBAction func redo(_ sender: Any?) {
        _ = sender
        editorModel?.redo()
    }

    @IBAction func copy(_ sender: Any?) {
        _ = sender
        _ = editorModel?.copySmart()
    }

    @IBAction func paste(_ sender: Any?) {
        _ = sender
        _ = editorModel?.pasteObjectsFromPasteboard()
    }

    @IBAction func cut(_ sender: Any?) {
        _ = sender
        _ = editorModel?.cutSelection()
    }

    override func selectAll(_ sender: Any?) {
        _ = sender
        editorModel?.selectAll()
    }

    @IBAction func delete(_ sender: Any?) {
        _ = sender
        editorModel?.deleteSelection()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        guard let model = editorModel else {
            return super.validateUserInterfaceItem(item)
        }
        switch item.action {
        case #selector(undo(_:)):
            return model.canUndo
        case #selector(redo(_:)):
            return model.canRedo
        case #selector(copy(_:)):
            return !model.selection.isEmpty || model.renderedImage != nil
        case #selector(cut(_:)), #selector(delete(_:)):
            return !model.selection.isEmpty
        case #selector(paste(_:)):
            return model.canPasteObjects
        default:
            return super.validateUserInterfaceItem(item)
        }
    }
}

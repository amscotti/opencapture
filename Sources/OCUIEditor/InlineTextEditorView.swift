import AppKit
import OCAnnotation
import SwiftUI

/// Inline text editing overlay: a real NSTextView so IME composition,
/// emoji, and multi-line layout behave natively. Commits on focus loss
/// or ⌘Return; Esc (cancelOperation) commits and exits editing.
struct InlineTextEditorView: NSViewRepresentable {
    @Binding var text: String
    var fontSize: Double
    var style: TextStyleID = .body
    var textColor: NSColor
    var onCommit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onCommit: onCommit)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = CommitTextView()
        textView.coordinator = context.coordinator
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.font = resolvedFont
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textColor = textColor
        textView.string = text
        textView.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.documentView = textView
        context.coordinator.textView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView else {
            return
        }
        context.coordinator.onCommit = onCommit
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
        }
        textView.font = resolvedFont
        textView.textColor = textColor
        if textView.window?.firstResponder != textView {
            textView.window?.makeFirstResponder(textView)
        }
    }

    /// Uses the renderer's deterministic family and traits, not an
    /// unrelated system-font preview (ANN-06).
    var resolvedFont: NSFont {
        let spec = AnnotationDefaults.textSpec(style)
        let name = AnnotationDefaults.fontName(for: style, weight: spec.weight, italic: spec.italic)
        return NSFont(name: name, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var onCommit: () -> Void
        weak var textView: NSTextView?
        private var didCommit = false

        init(text: Binding<String>, onCommit: @escaping () -> Void) {
            self.text = text
            self.onCommit = onCommit
        }

        func textDidChange(_ notification: Notification) {
            if let textView = notification.object as? NSTextView {
                text.wrappedValue = textView.string
            }
        }

        func textView(
            _ textView: NSTextView, doCommandBy commandSelector: Selector
        ) -> Bool {
            // ⌘Return commits; plain Return inserts a newline.
            if commandSelector == #selector(NSResponder.insertNewline(_:)),
                NSApp?.currentEvent?.modifierFlags.contains(.command) == true
            {
                commit()
                return true
            }
            return false
        }

        func commit() {
            // Esc and focus loss can both fire; commit exactly once so
            // the edit is a single undo step. Each editing session gets
            // a fresh coordinator (the view is keyed by object ID).
            guard !didCommit else {
                return
            }
            didCommit = true
            if let textView {
                text.wrappedValue = textView.string
            }
            onCommit()
        }
    }
}

/// NSTextView that commits the edit on Esc instead of invoking word
/// completion, per the editor's Esc layering (text editing → tool).
private final class CommitTextView: NSTextView {
    weak var coordinator: InlineTextEditorView.Coordinator?

    override func cancelOperation(_ sender: Any?) {
        coordinator?.commit()
    }

    override func resignFirstResponder() -> Bool {
        let resigns = super.resignFirstResponder()
        if resigns {
            coordinator?.commit()
        }
        return resigns
    }
}

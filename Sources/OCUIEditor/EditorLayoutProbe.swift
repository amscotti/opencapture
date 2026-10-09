import AppKit
import SwiftUI

extension View {
    /// Debug-only bounds landmarks for real window-layout regression QA.
    /// Background geometry cannot change layout or intercept pointer input.
    func editorLayoutRegion(_ identifier: String) -> some View {
        #if DEBUG
            background(EditorLayoutProbe(identifier: identifier))
        #else
            self
        #endif
    }
}

#if DEBUG
    private struct EditorLayoutProbe: NSViewRepresentable {
        let identifier: String

        func makeNSView(context: Context) -> NSView {
            let view = EditorLayoutRegionView()
            view.setAccessibilityIdentifier(identifier)
            view.setAccessibilityElement(false)
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {
            view.setAccessibilityIdentifier(identifier)
        }
    }

    private final class EditorLayoutRegionView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
#endif

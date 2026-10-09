import AppKit
import SwiftUI

/// Trackpad swipe-to-dismiss for QAO cards: a transparent background
/// view that turns a two-finger swipe anywhere on the card into the
/// same close action as the card's close button.
public struct SwipeDismissView: NSViewRepresentable {
    let onSwipe: () -> Void

    public init(onSwipe: @escaping () -> Void) {
        self.onSwipe = onSwipe
    }

    public func makeNSView(context _: Context) -> SwipeDismissNSView {
        let view = SwipeDismissNSView()
        view.onSwipe = onSwipe
        return view
    }

    public func updateNSView(_ nsView: SwipeDismissNSView, context _: Context) {
        nsView.onSwipe = onSwipe
    }
}

/// Plain NSView so tests can drive `swipe(with:)` directly with a
/// synthetic event; AppKit delivers real swipes by hit-testing.
public final class SwipeDismissNSView: NSView {
    public var onSwipe: (() -> Void)?

    override public func swipe(with _: NSEvent) {
        onSwipe?()
    }

    /// Frontmost swipe-dismiss view under a window-base point, or nil.
    /// The panel calls this because representable background views sit
    /// behind the card content and may never see the event directly;
    /// each event still fires at most once (direct delivery consumes
    /// the event, so the panel only forwards unhandled swipes).
    public static func target(in root: NSView, windowPoint: NSPoint) -> SwipeDismissNSView? {
        for subview in root.subviews.reversed() {
            if let match = target(in: subview, windowPoint: windowPoint) {
                return match
            }
        }
        guard let candidate = root as? SwipeDismissNSView, root.window != nil else {
            return nil
        }
        let local = candidate.convert(windowPoint, from: nil)
        return candidate.bounds.contains(local) ? candidate : nil
    }
}

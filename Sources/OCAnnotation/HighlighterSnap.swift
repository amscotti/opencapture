import CoreGraphics
import Foundation
import OCText

/// Highlighter snapping: given a freehand stroke rect and the cached
/// text bounds for the current source revision, snaps the highlight to
/// the covered text lines and sizes the brush to the text. The caller
/// supplies cached bounds (never blocks pointer tracking on
/// recognition); holding ⌘ bypasses snapping with the manual-size
/// fallback.
public enum HighlighterSnap {
    public struct Snapped: Sendable, Equatable {
        public var rect: CGRect
        /// True when at least one cached line bound the stroke.
        public var snapped: Bool

        public init(rect: CGRect, snapped: Bool) {
            self.rect = rect
            self.snapped = snapped
        }
    }

    /// Snaps `stroke` to the union of cached line bounds it overlaps.
    /// Lines qualify when the stroke covers at least 20% of the line
    /// width. With no qualifying lines, returns the stroke with the
    /// manual brush height centered on the stroke's vertical center.
    public static func snap(
        stroke: CGRect, bounds: [TextBound],
        manualHeight: Double = AnnotationDefaults.highlighterFallbackHeight
    ) -> Snapped {
        let qualifying = bounds.filter { bound in
            let overlap = stroke.intersection(bound.cgRect)
            guard !overlap.isNull, bound.cgRect.width > 0 else {
                return false
            }
            return overlap.width / bound.cgRect.width >= 0.2
        }
        guard !qualifying.isEmpty else {
            let height = CGFloat(manualHeight)
            return Snapped(
                rect: CGRect(x: stroke.minX, y: stroke.midY - height / 2, width: stroke.width, height: height),
                snapped: false)
        }
        let union = qualifying.map { $0.cgRect }.reduce(CGRect.null) { $0.union($1) }
        // Keep the stroke's horizontal extent (the user chose the words)
        // but adopt the text lines' vertical bounds (the brush height).
        let rect = CGRect(
            x: min(stroke.minX, union.minX), y: union.minY,
            width: max(stroke.maxX, union.maxX) - min(stroke.minX, union.minX),
            height: union.height)
        return Snapped(rect: rect, snapped: true)
    }
}

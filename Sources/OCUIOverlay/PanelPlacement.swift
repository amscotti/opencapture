import CoreGraphics
import OCDesign

/// Bounded floating UI placement. Prefer a clear side of the selected
/// content; if selection fills the display, use a corner rather than its
/// center so an automatic-scroll target can stay clear of the HUD.
enum PanelPlacement {
    static func frame(size: CGSize, in visibleFrame: CGRect, avoiding region: CGRect?) -> CGRect {
        let inset = CGFloat(OCDesignTokens.Geometry.paddingL)
        let gap = CGFloat(OCDesignTokens.Geometry.paddingS)
        let usable = visibleFrame.insetBy(dx: inset, dy: inset)
        let bounded = CGSize(width: min(size.width, usable.width), height: min(size.height, usable.height))
        guard let region else {
            return CGRect(
                x: usable.midX - bounded.width / 2, y: usable.midY - bounded.height / 2,
                width: bounded.width, height: bounded.height)
        }
        let candidates = [
            CGRect(
                x: region.maxX + gap, y: region.midY - bounded.height / 2, width: bounded.width, height: bounded.height),
            CGRect(
                x: region.minX - gap - bounded.width, y: region.midY - bounded.height / 2, width: bounded.width,
                height: bounded.height),
            CGRect(
                x: region.midX - bounded.width / 2, y: region.maxY + gap, width: bounded.width, height: bounded.height),
            CGRect(
                x: region.midX - bounded.width / 2, y: region.minY - gap - bounded.height, width: bounded.width,
                height: bounded.height),
        ]
        if let clear = candidates.first(where: { usable.contains($0) && !$0.intersects(region) }) { return clear }
        return CGRect(x: usable.minX, y: usable.minY, width: bounded.width, height: bounded.height)
    }
}

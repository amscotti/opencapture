import AppKit
import CoreGraphics
import Foundation
import OCCore

/// Supplies the live cursor stamp for capture compositing (CAP-09).
/// Cursor pixels and the hotspot are AppKit-owned; the engine only
/// composites the injected stamp at the recorded position.
public struct CursorProvider: Sendable {
    public init() {}

    /// Captures the current cursor as a stamp. `mainHeightPoints`
    /// converts the AppKit mouse location to Quartz desktop points.
    /// Returns nil when no cursor image is available (headless, or an
    /// exotic cursor without image data) — the capture then proceeds
    /// without a cursor rather than failing.
    public func currentStamp(mainHeightPoints: CGFloat) -> CursorStamp? {
        let cursor = NSCursor.current
        guard let image = cursorImage(cursor) else {
            return nil
        }
        let mouse = NSEvent.mouseLocation
        let position = CGPoint(x: mouse.x, y: mainHeightPoints - mouse.y)
        let scale = OCScale(pixelsPerPoint: cursorImageScale(cursor))
        return CursorStamp(
            image: image,
            hotspot: CGPoint(x: cursor.hotSpot.x, y: cursor.hotSpot.y),
            positionQuartzPoints: position,
            scale: scale)
    }

    private func cursorImage(_ cursor: NSCursor) -> CGImage? {
        let nsImage = cursor.image
        var rect = CGRect(origin: .zero, size: nsImage.size)
        return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private func cursorImageScale(_ cursor: NSCursor) -> Double {
        let representations = cursor.image.representations
        let maxPixels = representations.map { $0.pixelsWide }.max() ?? 0
        let points = Int(cursor.image.size.width.rounded(.up))
        guard points > 0, maxPixels > 0 else {
            return 1
        }
        return Double(maxPixels) / Double(points)
    }
}

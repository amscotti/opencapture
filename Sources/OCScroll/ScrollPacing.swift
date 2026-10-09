import Foundation
import OCCore

/// Automatic-step geometry in capture pixels (CAP-04). The speed setting
/// changes new content per step while keeping the stitcher's overlap.
public enum ScrollPacing {
    public static func stepPixels(
        viewportPoints: Double, pixelsPerPoint: Double, speed: Double, limits: ScrollLimits = ScrollLimits()
    ) throws -> Int {
        guard viewportPoints.isFinite, pixelsPerPoint.isFinite,
            viewportPoints > 0, pixelsPerPoint > 0
        else {
            throw OCError(code: .scrollBoundsExceeded, details: ["reason": "invalid-viewport"])
        }
        let viewport = viewportPoints * pixelsPerPoint
        let available = viewport - Double(limits.minOverlapPixels)
        guard viewport.isFinite, viewport < Double(Int.max), available >= Double(limits.minNewContentPixels) else {
            throw OCError(code: .scrollBoundsExceeded, details: ["reason": "viewport-too-small"])
        }
        let multiplier = speed.isFinite ? min(max(speed, 0.25), 4) : 1
        let desired = min(viewport / 2 * multiplier, 1600 * pixelsPerPoint)
        return Int(min(max(desired, Double(limits.minNewContentPixels)), available).rounded(.down))
    }
}

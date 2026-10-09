import CoreGraphics
import Foundation

/// Pure pin geometry: restore clamping, nudge steps, and opacity steps.
/// No windows, no settings — the manager and tests share these rules.
public enum PinGeometry {
    /// Arrow-key nudge in points (Shift multiplies by 10).
    public static let nudgeStep: Double = 1
    public static let nudgeLargeMultiplier = 10
    /// Opacity wheel step.
    public static let opacityStep = 0.05
    public static let maxOpacity = 1.0
    /// Minimum visible sliver kept on screen when clamping.
    public static let minVisibleSliver: Double = 48
    public static let minPinSize: Double = 32

    /// Nudges `frame` by one step in `direction`. Shift means ×10.
    public static func nudged(_ frame: CGRect, direction: NudgeDirection, large: Bool) -> CGRect {
        let step = nudgeStep * (large ? Double(nudgeLargeMultiplier) : 1)
        var origin = frame.origin
        switch direction {
        case .arrowLeft: origin.x -= step
        case .arrowRight: origin.x += step
        case .arrowUp: origin.y += step
        case .arrowDown: origin.y -= step
        }
        return CGRect(origin: origin, size: frame.size)
    }

    /// Applies one opacity wheel tick. Positive delta increases.
    public static func steppedOpacity(_ opacity: Double, delta: Double, minimum: Double) -> Double {
        min(maxOpacity, max(minimum, opacity + (delta > 0 ? opacityStep : -opacityStep)))
    }

    /// Clamps a restored frame into the visible display union. Keeps at
    /// least a sliver on screen; when nothing overlaps, the pin moves to
    /// the main visible frame's top-left at a sane size. Size floors at
    /// the minimum; lock state is never part of geometry.
    public static func clampRestoredFrame(_ frame: CGRect, visibleFrames: [CGRect]) -> CGRect {
        var size = frame.size
        size.width = max(minPinSize, size.width)
        size.height = max(minPinSize, size.height)
        guard !visibleFrames.isEmpty else {
            return CGRect(origin: frame.origin, size: size)
        }
        var candidate = CGRect(origin: frame.origin, size: size)
        for visible in visibleFrames {
            let overlap = candidate.intersection(visible)
            if overlap.width >= minVisibleSliver, overlap.height >= minVisibleSliver {
                return candidate
            }
        }
        // Nothing usable overlaps: park on the first visible frame.
        let home = visibleFrames[0]
        let width = min(size.width, home.width)
        let height = min(size.height, home.height)
        candidate = CGRect(
            x: home.minX, y: home.maxY - height,
            width: width, height: height)
        return candidate
    }
}

public enum NudgeDirection: Sendable {
    case arrowLeft
    case arrowRight
    case arrowUp
    case arrowDown
}

import ApplicationServices
import CoreGraphics
import Foundation
import OCCore

/// Posts scroll-wheel events for automatic scrolling captures.
///
/// Posting needs the Accessibility grant; the trust check runs before
/// every burst so a revoked grant surfaces as a driver error instead
/// of a silent no-op. Distances are explicit points: the caller owns
/// calibration, the poster owns delivery.
public protocol ScrollWheelPoster: Sendable {
    func postScroll(points: Int, horizontally: Bool, at point: CGPoint?) throws
}

/// Amount mapping shared by live and fake posters: wheel units are
/// lines, and one line scrolls roughly one line-height of content.
/// The calibration factor converts requested points to wheel units.
public enum ScrollWheelUnits {
    /// Positive capture distances advance down/right. Pixel-unit events
    /// keep the requested overlap independent of AppKit's line height.
    public static func forwardPixelDelta(points: Int, speed: Double) -> Int32 {
        let value = Double(points) * speed
        guard value.isFinite else { return 0 }
        let limit = Double(Int32.max)
        return -Int32(min(max(value.rounded(), -limit), limit))
    }

    /// Wheel units per point at 1x speed. Ten points per wheel unit
    /// approximates AppKit's scroll-line behavior; calibration
    /// refines this per session against observed frame shifts.
    public static let pointsPerWheelUnit = 10

    public static func wheelUnits(points: Int, speed: Double) -> Int32 {
        let units = Double(points) / Double(pointsPerWheelUnit) * speed
        return Int32(units.rounded())
    }
}

public struct LiveScrollWheelPoster: ScrollWheelPoster {
    public var speed: Double
    /// Injected for tests; the live value is `AXIsProcessTrusted()`.
    public var isTrusted: @Sendable () -> Bool
    /// Delivery seam; the live closure posts to the system HID event tap.
    public var postEvent: @Sendable (CGEvent) -> Void

    public init(
        speed: Double = 1,
        isTrusted: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        postEvent: @escaping @Sendable (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    ) {
        self.speed = speed
        self.isTrusted = isTrusted
        self.postEvent = postEvent
    }

    public func postScroll(points: Int, horizontally: Bool, at point: CGPoint? = nil) throws {
        guard isTrusted() else {
            throw OCError(
                code: .scrollDriverUnavailable,
                recovery: .openSettings,
                details: ["reason": "accessibility-untrusted"])
        }
        let units = ScrollWheelUnits.forwardPixelDelta(points: points, speed: speed)
        guard units != 0 else {
            return
        }
        guard
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel,
                wheelCount: 2, wheel1: horizontally ? 0 : units, wheel2: horizontally ? units : 0,
                wheel3: 0)
        else { throw OCError(code: .scrollDriverUnavailable, recovery: .retry) }
        if let point {
            guard point.x.isFinite, point.y.isFinite else { throw OCError(code: .invalidGeometry) }
            event.location = point
        }
        postEvent(event)
    }
}

import CoreGraphics
import Foundation
import OCCore
import OCPlatform
import Testing

/// Synchronous event delivery is captured as plain values under a lock;
/// no CGEvent instance or mutable buffer crosses an executor boundary.
private final class ScrollEventCapture: @unchecked Sendable {
    struct Record: Sendable {
        let location: CGPoint
        let vertical: Int64
        let horizontal: Int64
    }
    private let lock = NSLock()
    private var value: Record?

    func store(_ event: CGEvent) {
        lock.lock()
        defer { lock.unlock() }
        value = Record(
            location: event.location,
            vertical: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            horizontal: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
    }

    func read() -> Record? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@Suite struct ScrollTargetTests {
    @Test(arguments: [false, true])
    func postedEventTargetsSelectedContentAndAdvancesForward(horizontal: Bool) throws {
        let capture = ScrollEventCapture()
        let poster = LiveScrollWheelPoster(isTrusted: { true }, postEvent: { capture.store($0) })
        let target = CGPoint(x: 370, y: 420)
        try poster.postScroll(points: 200, horizontally: horizontal, at: target)
        let event = try #require(capture.read())
        #expect(event.location == target, "CAP-04: setup-button pointer location is not the scroll target")
        #expect(event.vertical == (horizontal ? 0 : -200), "The vertical event must advance down through content")
        #expect(event.horizontal == (horizontal ? -200 : 0), "The horizontal event must advance right")
    }
}

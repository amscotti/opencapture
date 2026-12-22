import CoreGraphics
import Foundation
import OCCore
import OCScroll
import TestSupport
import Testing

actor FakeFrameSource: ScrollFrameSource {
    var frames: [CGImage]
    var index = 0
    var calls = 0

    init(frames: [CGImage]) {
        self.frames = frames
    }

    func captureFrame() async throws -> CGImage {
        calls += 1
        defer { index += 1 }
        return frames[min(index, frames.count - 1)]
    }
}

actor FakeScrollDriver: ScrollDriver {
    struct Call: Sendable, Equatable {
        var axis: ScrollAxis
        var pixels: Int
        var point: CGPoint
    }

    var calls: [Call] = []

    func scrollStep(axis: ScrollAxis, pixels: Int, at point: CGPoint) async throws {
        calls.append(Call(axis: axis, pixels: pixels, point: point))
    }
}

actor BlockingFrameSource: ScrollFrameSource {
    func captureFrame() async throws -> CGImage {
        try await Task.sleep(nanoseconds: 60_000_000_000)
        throw OCError(code: .internalInvariant)
    }
}

/// Lock-guarded progress tap for `@Sendable` callbacks. Every access
/// holds `lock`, so the unchecked conformance is sound: the lock
/// serializes all cross-task mutation.
final class ProgressTap: @unchecked Sendable {
    private let lock = NSLock()
    private var progresses: [ScrollProgress] = []

    func record(_ progress: ScrollProgress) {
        lock.lock()
        defer { lock.unlock() }
        progresses.append(progress)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return progresses.count
    }

    var sawWarning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return progresses.contains { $0.warned }
    }
}

@Suite struct ScrollSessionTests {
    private static let width = 160
    private static let frameLength = 200

    private static func fastLimits() -> ScrollLimits {
        ScrollLimits(baseSettleNanoseconds: 1_000)
    }

    @Test func manualCaptureBuildsResult() async throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 500))
        var served: [CGImage] = []
        for offset in [0, 150, 300] {
            served.append(
                try #require(
                    ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical)))
        }
        let session = ScrollSession(
            configuration: ScrollSession.Configuration(axis: .vertical, limits: Self.fastLimits()),
            frameSource: FakeFrameSource(frames: served))
        for _ in 0..<3 {
            _ = try await session.captureNext()
        }
        let progress = await session.progress
        #expect(progress.frameCount == 3)
        let result = try await session.finish()
        #expect(result.image.height == 500)
        let expected = try #require(
            ScrollFixtures.frame(of: page, offset: 0, length: 500, axis: .vertical))
        let comparison = try #require(TestImageComparator.compare(result.image, expected, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
    }

    @Test func automaticRunFinishesAtContentEnd() async throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 500))
        var served: [CGImage] = []
        for offset in [0, 150, 300] {
            served.append(
                try #require(
                    ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical)))
        }
        // The source repeats its last frame: scrolled-out content
        // reads as end-of-content, not failure.
        let session = ScrollSession(
            configuration: ScrollSession.Configuration(
                axis: .vertical, limits: Self.fastLimits(), stepPixels: 150),
            frameSource: FakeFrameSource(frames: served))
        let driver = FakeScrollDriver()
        let target = CGPoint(x: 100, y: 200)
        let tap = ProgressTap()
        let result = try await session.runAutomatic(
            driver: driver, at: target,
            onProgress: { tap.record($0) })
        #expect(result.frameCount == 3)
        #expect(result.image.height == 500)
        #expect(tap.count == 3)
        let calls = await driver.calls
        #expect(!calls.isEmpty)
        for call in calls {
            #expect(call.axis == .vertical)
            #expect(call.pixels == 150)
            #expect(call.point == target)
        }
    }

    @Test func automaticRunReportsProgressAndWarns() async throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 500))
        var served: [CGImage] = []
        for offset in [0, 150, 300] {
            served.append(
                try #require(
                    ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical)))
        }
        let session = ScrollSession(
            configuration: ScrollSession.Configuration(
                axis: .vertical, limits: Self.fastLimits(), stepPixels: 150,
                warningLengthPixels: 250),
            frameSource: FakeFrameSource(frames: served))
        let tap = ProgressTap()
        _ = try await session.runAutomatic(
            driver: FakeScrollDriver(), at: .zero,
            onProgress: { tap.record($0) })
        #expect(tap.sawWarning)
    }

    @Test func automaticRunAbortsOnBounds() async throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 800))
        var served: [CGImage] = []
        for offset in [0, 150, 300, 450, 600] {
            served.append(
                try #require(
                    ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical)))
        }
        var limits = Self.fastLimits()
        limits.maxLongEdgePixels = 400
        let session = ScrollSession(
            configuration: ScrollSession.Configuration(axis: .vertical, limits: limits, stepPixels: 150),
            frameSource: FakeFrameSource(frames: served))
        do {
            _ = try await session.runAutomatic(driver: FakeScrollDriver(), at: .zero)
            Issue.record("expected scrollBoundsExceeded")
        } catch let error as OCError {
            #expect(error.code == .scrollBoundsExceeded)
        }
    }

    @Test func cancellationAbandonsTheRun() async throws {
        let session = ScrollSession(
            configuration: ScrollSession.Configuration(axis: .vertical, limits: Self.fastLimits()),
            frameSource: BlockingFrameSource())
        let task = Task {
            try await session.runAutomatic(driver: FakeScrollDriver(), at: .zero)
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("expected CancellationError")
        } catch is CancellationError {
        } catch {
            Issue.record("expected CancellationError, got \(error)")
        }
    }

    @Test func automaticRunStopsCleanlyOnSubThresholdTail() async throws {
        let page = try #require(ScrollFixtures.texturedPage(width: Self.width, height: 358))
        let served = try [0, 150, 158].map { offset in
            try #require(
                ScrollFixtures.frame(of: page, offset: offset, length: Self.frameLength, axis: .vertical))
        }
        let session = ScrollSession(
            configuration: ScrollSession.Configuration(
                axis: .vertical, limits: Self.fastLimits(), stepPixels: 150),
            frameSource: FakeFrameSource(frames: served))
        let result = try await session.runAutomatic(driver: FakeScrollDriver(), at: .zero)
        #expect(result.frameCount == 2)
        #expect(result.image.height == 350)
    }
}

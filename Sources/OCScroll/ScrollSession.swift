import CoreGraphics
import Foundation
import OCCore

/// Scroll-capture orchestration over injected frame and driver seams.
/// Manual capture appends one operator-driven frame per call;
/// automatic capture scrolls, settles, grabs, and appends until
/// content ends, a bound trips, or the task is cancelled. Reaching
/// the end of scrollable content finishes successfully with the
/// frames gathered; bounds and alignment failures are typed errors.
public actor ScrollSession {
    public struct Configuration: Sendable {
        public var axis: ScrollAxis
        public var limits: ScrollLimits
        /// Target new content per automatic step, in pixels.
        public var stepPixels: Int
        /// Settle divisor (0.25–2); higher scrolls faster.
        public var speed: Double
        /// Overridable warning length; nil means the limits default.
        public var warningLengthPixels: Int?
        /// Consecutive no-progress steps that mean end-of-content.
        public var endOfContentSteps: Int

        public init(
            axis: ScrollAxis, limits: ScrollLimits = ScrollLimits(), stepPixels: Int = 400,
            speed: Double = 1, warningLengthPixels: Int? = nil, endOfContentSteps: Int = 2
        ) {
            self.axis = axis
            self.limits = limits
            self.stepPixels = stepPixels
            self.speed = speed
            self.warningLengthPixels = warningLengthPixels
            self.endOfContentSteps = endOfContentSteps
        }
    }

    private let configuration: Configuration
    private let frameSource: any ScrollFrameSource
    private var stitcher: ScrollStitcher
    private var lastGrabbed: CGImage?
    private var lastGrabbedPlane: LuminancePlane?

    public init(configuration: Configuration, frameSource: any ScrollFrameSource) {
        self.configuration = configuration
        self.frameSource = frameSource
        self.stitcher = ScrollStitcher(
            axis: configuration.axis, limits: configuration.limits,
            warningLengthPixels: configuration.warningLengthPixels)
    }

    public var progress: ScrollProgress {
        stitcher.progress
    }

    /// Manual capture: grabs one frame and appends it. The caller
    /// drives repetition (one press per frame) and calls `finish()`.
    public func captureNext() async throws -> ScrollProgress {
        try Task.checkCancellation()
        let frame = try await frameSource.captureFrame()
        try Task.checkCancellation()
        let plane = LuminancePlane.make(from: frame)
        lastGrabbed = frame
        lastGrabbedPlane = plane
        return try stitcher.append(frame, plane: plane)
    }

    /// Renders the stitched result from the frames gathered so far.
    public func finish() throws -> ScrollResult {
        try stitcher.render()
    }

    /// Automatic capture: scrolls at `point` until content ends. The
    /// progress callback fires after every accepted frame (and after
    /// the first). Cancellation abandons the session; gathered tiles
    /// are discarded with the session, never partially delivered.
    public func runAutomatic(
        driver: any ScrollDriver, at point: CGPoint,
        onProgress: (@Sendable (ScrollProgress) -> Void)? = nil
    ) async throws -> ScrollResult {
        try Task.checkCancellation()
        let first = try await frameSource.captureFrame()
        try Task.checkCancellation()
        let firstPlane = LuminancePlane.make(from: first)
        lastGrabbed = first
        lastGrabbedPlane = firstPlane
        // The append runs unconditionally: call-site `onProgress?()`
        // short-circuits its argument when the callback is nil, so
        // the mutation must never live inside that argument.
        let firstProgress = try stitcher.append(first, plane: firstPlane)
        onProgress?(firstProgress)
        var stillSteps = 0
        while true {
            try Task.checkCancellation()
            try await driver.scrollStep(
                axis: configuration.axis, pixels: configuration.stepPixels, at: point)
            try Task.checkCancellation()
            guard let (advanced, advancedPlane) = try await grabAdvancedFrame() else {
                stillSteps += 1
                if stillSteps >= configuration.endOfContentSteps {
                    return try finish()
                }
                continue
            }
            lastGrabbed = advanced
            lastGrabbedPlane = advancedPlane
            do {
                let advancedProgress = try stitcher.append(
                    advanced, plane: advancedPlane, expectedShiftPixels: configuration.stepPixels)
                stillSteps = 0
                onProgress?(advancedProgress)
            } catch let error as OCError
                where error.code == .scrollNoProgress && error.details["reason"] == "subThresholdShift"
            {
                stillSteps += 1
                if stillSteps >= configuration.endOfContentSteps {
                    return try finish()
                }
            }
        }
    }

    // MARK: - Private

    /// Polls with adaptive settle delays until the frame differs from
    /// the last accepted one, or returns nil once the per-step budget
    /// is exhausted (end of content). Reuses `lastGrabbedPlane` across
    /// polls and passes the winning frame's plane straight to the
    /// stitcher so each frame converts at most once.
    private func grabAdvancedFrame() async throws -> (CGImage, LuminancePlane?)? {
        let schedule = Self.settleDelays(
            baseNanoseconds: configuration.limits.baseSettleNanoseconds,
            speed: configuration.speed,
            maxRetries: configuration.limits.maxSettleRetries)
        for delay in schedule {
            if delay > 0 {
                try await Task.sleep(nanoseconds: delay)
            }
            try Task.checkCancellation()
            let frame = try await frameSource.captureFrame()
            let candidatePlane = LuminancePlane.make(from: frame)
            guard let last = lastGrabbed else {
                return (frame, candidatePlane)
            }
            let same: Bool
            if let lastPlane = lastGrabbedPlane, let candidatePlane {
                same = FrameComparator.areSameFrame(lastPlane, candidatePlane)
            } else {
                same = FrameComparator.areSameFrame(last, frame)
            }
            if !same {
                return (frame, candidatePlane)
            }
        }
        return nil
    }

    /// Adaptive polling schedule for one scroll step: checks quickly
    /// after the scroll event so fast redraws finish well under the
    /// full base settle delay, then backs off up to `base * max(1, maxRetries)`
    /// (divided by speed) before declaring no progress.
    static func settleDelays(
        baseNanoseconds: UInt64, speed: Double, maxRetries: Int
    ) -> [UInt64] {
        guard baseNanoseconds > 0 else {
            return Array(repeating: 0, count: max(1, maxRetries + 1))
        }
        let effectiveSpeed = max(speed, 0.25)
        let base = Double(baseNanoseconds) / effectiveSpeed
        let initialCap = 40_000_000.0 / effectiveSpeed
        let initial = min(base, min(initialCap, max(base / 6.0, 1.0)))
        if maxRetries <= 0 {
            return [UInt64(initial.rounded(.up))]
        }
        let budget = base * Double(maxRetries)
        var delays: [UInt64] = []
        var spent = 0.0
        var next = initial
        while spent + 0.5 < budget {
            let step = min(next, budget - spent)
            delays.append(UInt64(max(step.rounded(.up), 1.0)))
            spent += step
            next = min(next * 1.5, base)
        }
        return delays
    }
}

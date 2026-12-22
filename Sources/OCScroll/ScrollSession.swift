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
        lastGrabbed = frame
        return try stitcher.append(frame)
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
        lastGrabbed = first
        // The append runs unconditionally: call-site `onProgress?()`
        // short-circuits its argument when the callback is nil, so
        // the mutation must never live inside that argument.
        let firstProgress = try stitcher.append(first)
        onProgress?(firstProgress)
        var stillSteps = 0
        while true {
            try Task.checkCancellation()
            try await driver.scrollStep(
                axis: configuration.axis, pixels: configuration.stepPixels, at: point)
            try await settle(attempt: 0)
            try Task.checkCancellation()
            guard let advanced = try await grabAdvancedFrame() else {
                stillSteps += 1
                if stillSteps >= configuration.endOfContentSteps {
                    return try finish()
                }
                continue
            }
            lastGrabbed = advanced
            do {
                let advancedProgress = try stitcher.append(
                    advanced, expectedShiftPixels: configuration.stepPixels)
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

    /// Grabs until the frame differs from the last accepted one
    /// (slow redraws), or nil when it never does (end of content).
    private func grabAdvancedFrame() async throws -> CGImage? {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            let frame = try await frameSource.captureFrame()
            if let last = lastGrabbed, !FrameComparator.areSameFrame(last, frame) {
                return frame
            }
            if lastGrabbed == nil {
                return frame
            }
            attempt += 1
            if attempt > configuration.limits.maxSettleRetries {
                return nil
            }
            try await settle(attempt: attempt)
        }
    }

    /// Settle delay after a scroll step or a stale grab. Later
    /// attempts wait longer; speed divides the base delay.
    private func settle(attempt: Int) async throws {
        let speed = max(configuration.speed, 0.25)
        let base = Double(configuration.limits.baseSettleNanoseconds) / speed
        let delay = UInt64(base * Double(attempt + 1))
        try await Task.sleep(nanoseconds: delay)
    }
}

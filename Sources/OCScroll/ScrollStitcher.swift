import CoreGraphics
import Foundation
import OCCore

/// Bounded tile accumulator: consecutive frames join along the scroll
/// axis at their detected overlap. Projected bounds are checked before
/// every append and before the final render, so an oversized capture
/// fails without ever allocating its raster.
public struct ScrollStitcher: Sendable {
    private struct PlacedStrip: Sendable {
        /// New-content crop (the full first frame for strip zero).
        var image: CGImage
        /// Lateral offset relative to the first frame, in pixels.
        var offset: Int
    }

    public let axis: ScrollAxis
    public let limits: ScrollLimits
    /// Overridable warning length, already clamped to the hard cap.
    public let warningLengthPixels: Int

    private var strips: [PlacedStrip] = []
    private var lastFrame: CGImage?
    private var lastPlane: LuminancePlane?
    private var lastSignal: [Double]?
    private var frameWidth = 0
    private var frameHeight = 0
    private var minOffset = 0
    private var maxOffset = 0
    private var agreements: [Double] = []
    private var seamScores: [Double] = []
    private var warned = false

    public init(axis: ScrollAxis, limits: ScrollLimits, warningLengthPixels: Int? = nil) {
        self.axis = axis
        self.limits = limits
        self.warningLengthPixels = limits.clampedWarningOverride(warningLengthPixels)
    }

    public var frameCount: Int {
        strips.count
    }

    public var progress: ScrollProgress {
        ScrollProgress(
            frameCount: strips.count,
            lengthPixels: currentLength,
            crossPixels: currentCross,
            warned: warned,
            lastConfidence: agreements.last ?? 0)
    }

    /// Appends one frame, matching it against the previous frame.
    /// The first frame is stored whole; later frames contribute only
    /// their new-content crop. Throws typed scroll errors; failures
    /// leave the accumulator unchanged.
    public mutating func append(_ frame: CGImage, expectedShiftPixels: Int? = nil) throws -> ScrollProgress {
        try append(frame, plane: nil, expectedShiftPixels: expectedShiftPixels)
    }

    mutating func append(
        _ frame: CGImage, plane providedPlane: LuminancePlane?, expectedShiftPixels: Int? = nil
    ) throws -> ScrollProgress {
        try Task.checkCancellation()
        guard strips.count < limits.maxFrames else {
            throw OCError(code: .scrollBoundsExceeded, details: ["tier": "hard", "reason": "frames"])
        }
        if strips.isEmpty {
            storeFirst(frame, plane: providedPlane)
            return progress
        }
        guard frame.width == frameWidth, frame.height == frameHeight else {
            throw OCError(code: .scrollNoOverlap, details: ["reason": "sizeChanged"])
        }
        guard let previous = lastFrame else {
            throw OCError(code: .scrollNoOverlap, details: ["reason": "missingPrevious"])
        }
        guard let prevPlane = lastPlane ?? LuminancePlane.make(from: previous),
            let nextPlane = providedPlane ?? LuminancePlane.make(from: frame)
        else {
            throw OCError(code: .scrollNoOverlap, details: ["reason": "noCandidate"])
        }
        if lastPlane == nil {
            lastPlane = prevPlane
        }
        if FrameComparator.areSameFrame(prevPlane, nextPlane) {
            throw OCError(code: .scrollNoProgress, details: ["reason": "identicalFrame"])
        }
        let prevSignal = lastSignal ?? prevPlane.signal(axis: axis)
        if lastSignal == nil {
            lastSignal = prevSignal
        }
        let nextSignal = nextPlane.signal(axis: axis)
        let match: OverlapMatch
        switch ScrollOverlap.matchOutcome(
            prevPlane: prevPlane, nextPlane: nextPlane,
            prevSignal: prevSignal, nextSignal: nextSignal,
            axis: axis, limits: limits, expectedShiftPixels: expectedShiftPixels)
        {
        case .matched(let found):
            match = found
        case .subThreshold:
            throw OCError(code: .scrollNoProgress, details: ["reason": "subThresholdShift"])
        case .none:
            throw OCError(code: .scrollNoOverlap, details: ["reason": "noCandidate"])
        }
        guard match.halfAgreement >= limits.minSeamHalfAgreement else {
            throw OCError(
                code: .scrollSeamMismatch,
                details: ["reason": "halfDisagreement", "score": format(match.halfAgreement)])
        }
        try storeStrip(frame: frame, plane: nextPlane, signal: nextSignal, match: match)
        return progress
    }

    /// Renders the stitched image. Bounds are re-checked before the
    /// single canvas allocation.
    public func render() throws -> ScrollResult {
        guard !strips.isEmpty else {
            throw OCError(code: .scrollNoProgress, details: ["reason": "noFrames"])
        }
        let length = currentLength
        let cross = currentCross
        guard length * cross <= limits.maxTotalPixels else {
            throw OCError(code: .scrollBoundsExceeded, details: ["tier": "hard", "reason": "pixels"])
        }
        let canvasWidth = axis == .vertical ? cross : length
        let canvasHeight = axis == .vertical ? length : cross
        let firstSpace = strips.first?.image.colorSpace
        let rgbSpace = firstSpace?.model == .rgb ? firstSpace : nil
        let space = rgbSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: canvasWidth, height: canvasHeight,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let rendered = draw(strips: strips, in: context, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
        else {
            throw OCError(code: .scrollNoProgress, details: ["reason": "renderFailed"])
        }
        return ScrollResult(
            image: rendered, axis: axis, frameCount: strips.count,
            meanConfidence: mean(agreements), seamScore: seamScores.min() ?? 1)
    }

    // MARK: - Private

    private var currentLength: Int {
        var length = 0
        for strip in strips {
            length += axis == .vertical ? strip.image.height : strip.image.width
        }
        return length
    }

    private var currentCross: Int {
        let base = axis == .vertical ? frameWidth : frameHeight
        if strips.isEmpty {
            return 0
        }
        return base + (maxOffset - minOffset)
    }

    private mutating func storeFirst(_ frame: CGImage, plane: LuminancePlane?) {
        frameWidth = frame.width
        frameHeight = frame.height
        strips = [PlacedStrip(image: frame, offset: 0)]
        lastFrame = frame
        lastPlane = plane
        lastSignal = nil
        updateWarning()
    }

    private mutating func storeStrip(
        frame: CGImage, plane: LuminancePlane, signal: [Double], match: OverlapMatch
    ) throws {
        let frameLength = axis == .vertical ? frame.height : frame.width
        let newLength = frameLength - match.stickyPixels - match.overlapPixels
        guard newLength >= limits.minNewContentPixels else {
            throw OCError(code: .scrollNoProgress, details: ["reason": "noNewContent"])
        }
        let offset = (strips.last?.offset ?? 0) + match.driftPixels
        let nextMin = min(minOffset, offset)
        let nextMax = max(maxOffset, offset)
        guard nextMax - nextMin <= limits.maxTotalDriftPixels else {
            throw OCError(code: .scrollSeamMismatch, details: ["reason": "driftOverflow"])
        }
        let projectedLength = currentLength + newLength
        let base = axis == .vertical ? frameWidth : frameHeight
        let projectedCross = base + (nextMax - nextMin)
        try checkBounds(length: projectedLength, cross: projectedCross)
        guard let crop = cropNewContent(frame: frame, match: match) else {
            throw OCError(code: .scrollNoProgress, details: ["reason": "cropFailed"])
        }
        strips.append(PlacedStrip(image: crop, offset: offset))
        lastFrame = frame
        lastPlane = plane
        lastSignal = signal
        minOffset = nextMin
        maxOffset = nextMax
        agreements.append(match.agreement)
        seamScores.append(match.halfAgreement)
        updateWarning()
    }

    private func checkBounds(length: Int, cross: Int) throws {
        if length > limits.maxLongEdgePixels {
            throw OCError(code: .scrollBoundsExceeded, details: ["tier": "hard", "reason": "length"])
        }
        if length * cross > limits.maxTotalPixels {
            throw OCError(code: .scrollBoundsExceeded, details: ["tier": "hard", "reason": "pixels"])
        }
    }

    private mutating func updateWarning() {
        if currentLength > warningLengthPixels {
            warned = true
        }
    }

    /// Crops the new-content region (past the sticky prefix and the
    /// overlap) from `frame`. `cropping(to:)` uses a top-left origin;
    /// no flip is applied.
    private func cropNewContent(frame: CGImage, match: OverlapMatch) -> CGImage? {
        let start = match.stickyPixels + match.overlapPixels
        if axis == .vertical {
            return frame.cropping(
                to: CGRect(x: 0, y: start, width: frame.width, height: frame.height - start))
        }
        return frame.cropping(
            to: CGRect(x: start, y: 0, width: frame.width - start, height: frame.height))
    }

    /// Draws strips top-left-origin down (or right) the canvas. The
    /// context grows upward, so each placement converts once.
    private func draw(strips: [PlacedStrip], in context: CGContext, canvasWidth: Int, canvasHeight: Int)
        -> CGImage?
    {
        context.interpolationQuality = .none
        var cursor = 0
        for strip in strips {
            // Lateral placement is relative to the most negative
            // strip, so every strip lands at a non-negative x/y.
            let lateral = strip.offset - minOffset
            if axis == .vertical {
                let rect = CGRect(
                    x: lateral, y: canvasHeight - cursor - strip.image.height,
                    width: strip.image.width, height: strip.image.height)
                context.draw(strip.image, in: rect)
                cursor += strip.image.height
            } else {
                let rect = CGRect(
                    x: cursor, y: canvasHeight - lateral - strip.image.height,
                    width: strip.image.width, height: strip.image.height)
                context.draw(strip.image, in: rect)
                cursor += strip.image.width
            }
        }
        return context.makeImage()
    }

    private func mean(_ values: [Double]) -> Double {
        guard !values.isEmpty else {
            return 1
        }
        return values.reduce(0, +) / Double(values.count)
    }

    private func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }
}

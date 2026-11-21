import Foundation
import OCRecording

/// Cursor-path smoothing as a journal transform: cursor samples are
/// resampled with a Gaussian-weighted moving average, so the existing
/// overlay compositor draws the smoothed path without any pixel
/// erasure. Deterministic: same events and strength, same output.
/// Strength 0 returns the input untouched.
public enum CursorSmoothing {
    /// Maximum smoothing standard deviation (seconds) at full strength.
    public static let maxSigmaSeconds = 0.12
    /// Maximum inter-sample gap (seconds) kept inside one smoothing segment.
    public static let segmentBreakGapSeconds = 0.5

    /// Returns cursor events with timestamp-weighted smoothed positions
    /// inside contiguous movement segments. Non-cursor events pass through
    /// unchanged in their original positions.
    public static func smooth(events: [JournalEvent], strength: Double) -> [JournalEvent] {
        let clamped = min(max(strength, 0), 1)
        guard clamped > 0 else {
            return events
        }
        let sigma = clamped * maxSigmaSeconds
        let cursorIndices = events.indices.filter { events[$0].kind == .cursor && events[$0].x != nil }
        var result = events
        for (position, index) in cursorIndices.enumerated() {
            let center = events[index]
            let neighborhood = SmoothNeighborhood(
                center: center, cursorIndices: cursorIndices, events: events, sigma: sigma)
            var sum = WeightedSum(sumX: center.x ?? 0, sumY: center.y ?? 0, weight: 1.0)
            accumulateDirection(direction: -1, startPosition: position - 1, context: neighborhood, sum: &sum)
            accumulateDirection(direction: 1, startPosition: position + 1, context: neighborhood, sum: &sum)
            result[index].x = sum.sumX / sum.weight
            result[index].y = sum.sumY / sum.weight
        }
        return result
    }

    private struct SmoothNeighborhood {
        let center: JournalEvent
        let cursorIndices: [Int]
        let events: [JournalEvent]
        let sigma: Double
    }

    private struct WeightedSum {
        var sumX: Double
        var sumY: Double
        var weight: Double
    }

    private static func accumulateDirection(
        direction: Int, startPosition: Int, context: SmoothNeighborhood, sum: inout WeightedSum
    ) {
        let maxWindow = context.sigma * 3
        let twoSigmaSq = 2 * context.sigma * context.sigma
        var pos = startPosition
        var prevTime = context.center.outputTime
        while pos >= 0, pos < context.cursorIndices.count {
            let neighbor = context.events[context.cursorIndices[pos]]
            if abs(neighbor.outputTime - prevTime) > segmentBreakGapSeconds {
                break
            }
            let deltaTime = abs(neighbor.outputTime - context.center.outputTime)
            if deltaTime > maxWindow {
                break
            }
            let weight = exp(-(deltaTime * deltaTime) / twoSigmaSq)
            sum.sumX += (neighbor.x ?? 0) * weight
            sum.sumY += (neighbor.y ?? 0) * weight
            sum.weight += weight
            prevTime = neighbor.outputTime
            pos += direction
        }
    }

    /// Smoothed cursor position at `time` from raw samples. Used by
    /// tests and the highlight pass; the render graph smooths the
    /// whole journal once instead of per frame.
    public static func position(at time: Double, samples: [CursorSample], strength: Double) -> CursorPoint? {
        let events = samples.map {
            JournalEvent(kind: .cursor, outputTime: $0.time, x: $0.pointX, y: $0.pointY)
        }
        let smoothed = smooth(events: events, strength: strength)
        guard
            let nearest = smoothed.last(where: { $0.outputTime <= time }),
            let pointX = nearest.x, let pointY = nearest.y
        else {
            return nil
        }
        return CursorPoint(pointX: pointX, pointY: pointY)
    }
}

/// One raw cursor sample for smoothing lookup.
public struct CursorSample: Sendable {
    public var time: Double
    public var pointX: Double
    public var pointY: Double

    public init(time: Double, pointX: Double, pointY: Double) {
        self.time = time
        self.pointX = pointX
        self.pointY = pointY
    }
}

/// One smoothed cursor position.
public struct CursorPoint: Sendable, Equatable {
    public var pointX: Double
    public var pointY: Double

    public init(pointX: Double, pointY: Double) {
        self.pointX = pointX
        self.pointY = pointY
    }
}

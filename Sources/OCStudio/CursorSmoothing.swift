import Foundation
import OCRecording

/// Cursor-path smoothing as a journal transform: cursor samples are
/// resampled with a Gaussian-weighted moving average, so the existing
/// overlay compositor draws the smoothed path without any pixel
/// erasure. Deterministic: same events and strength, same output.
/// Strength 0 returns the input untouched.
public enum CursorSmoothing {
    /// Maximum half-window in samples at full strength.
    public static let maxHalfWindow = 8

    /// Returns cursor events with smoothed positions. Non-cursor
    /// events pass through unchanged in their original positions.
    public static func smooth(events: [JournalEvent], strength: Double) -> [JournalEvent] {
        let clamped = min(max(strength, 0), 1)
        guard clamped > 0 else {
            return events
        }
        let halfWindow = max(Int((clamped * Double(maxHalfWindow)).rounded()), 1)
        let sigma = Double(halfWindow) / 2
        var weights: [Double] = []
        var weightSum = 0.0
        for offset in -halfWindow...halfWindow {
            let weight = exp(-Double(offset * offset) / (2 * sigma * sigma))
            weights.append(weight)
            weightSum += weight
        }
        weights = weights.map { $0 / weightSum }
        let cursorIndices = events.indices.filter { events[$0].kind == .cursor && events[$0].x != nil }
        var result = events
        for (position, index) in cursorIndices.enumerated() {
            var totalX = 0.0
            var totalY = 0.0
            for offset in -halfWindow...halfWindow {
                let neighbor = cursorIndices[min(max(position + offset, 0), cursorIndices.count - 1)]
                let weight = weights[offset + halfWindow]
                totalX += (events[neighbor].x ?? 0) * weight
                totalY += (events[neighbor].y ?? 0) * weight
            }
            result[index].x = totalX
            result[index].y = totalY
        }
        return result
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

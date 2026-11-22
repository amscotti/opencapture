import Foundation

/// Timeline mapping over kept segments (trim/cut model).
///
/// Ripple behavior: the timeline is derived from the ordered segment
/// list, so removing or shortening a segment automatically shifts
/// everything after it — there is no stored timeline offset to drift.
/// Cutting a segment splits it into two kept segments with a gap at
/// the cut range; trimming moves a segment boundary.
///
/// All mapping is exact in `Double` seconds. Edit entry points snap
/// source times to the frame grid (see `quantize`) before
/// trim/cut/split, so stored boundaries are frame-exact, repeated
/// open/save cycles never accumulate drift, and preview and export
/// sample identical frames for identical decisions.
public enum StudioTimeMap {
    /// Total timeline duration: the sum of kept segment durations.
    public static func duration(segments: [StudioSegment]) -> Double {
        segments.reduce(0) { $0 + $1.duration }
    }

    /// Timeline second → source second. Returns nil past the end.
    public static func sourceTime(at timelineTime: Double, segments: [StudioSegment]) -> Double? {
        var cursor = 0.0
        for segment in normalized(segments) {
            let length = segment.duration
            if timelineTime < cursor + length {
                return segment.sourceStart + (timelineTime - cursor)
            }
            cursor += length
        }
        return nil
    }

    /// Source second → timeline second. Returns nil inside a cut gap.
    public static func timelineTime(at sourceTime: Double, segments: [StudioSegment]) -> Double? {
        var cursor = 0.0
        for segment in normalized(segments) {
            if sourceTime >= segment.sourceStart, sourceTime < segment.sourceEnd {
                return cursor + (sourceTime - segment.sourceStart)
            }
            cursor += segment.duration
        }
        return nil
    }

    /// Segments sorted by source start with empty ranges dropped.
    /// Overlaps resolve by clamping each segment's start to the
    /// previous segment's end (first segment wins).
    public static func normalized(_ segments: [StudioSegment]) -> [StudioSegment] {
        let sorted = segments.sorted { $0.sourceStart < $1.sourceStart }
        var result: [StudioSegment] = []
        var end = 0.0
        for segment in sorted {
            let start = max(segment.sourceStart, end)
            let finish = max(segment.sourceEnd, start)
            if finish > start {
                result.append(StudioSegment(id: segment.id, sourceStart: start, sourceEnd: finish))
                end = finish
            }
        }
        return result
    }

    /// Cuts `range` out of the timeline: segments overlapping the
    /// range split around it, segments inside it drop. Returns the new
    /// segment list (ripple is automatic).
    public static func cut(_ segments: [StudioSegment], range: Range<Double>) -> [StudioSegment] {
        guard range.lowerBound < range.upperBound else {
            return segments
        }
        var result: [StudioSegment] = []
        for segment in normalized(segments) {
            let keepStart = segment.sourceStart < range.lowerBound
            let keepEnd = segment.sourceEnd > range.upperBound
            if keepStart {
                result.append(
                    StudioSegment(
                        sourceStart: segment.sourceStart, sourceEnd: min(segment.sourceEnd, range.lowerBound)))
            }
            if keepEnd {
                result.append(
                    StudioSegment(
                        sourceStart: max(segment.sourceStart, range.upperBound), sourceEnd: segment.sourceEnd))
            }
        }
        return normalized(result)
    }

    /// Trims one segment boundary. `edge` selects which boundary;
    /// the new time clamps to the neighbor gap so segments never
    /// overlap. Returns the new segment list, or nil when `id` is
    /// unknown.
    public enum TrimEdge: Sendable {
        case start
        case end
    }

    public static func trim(
        _ segments: [StudioSegment],
        id: UUID,
        edge: TrimEdge,
        to time: Double,
        minDuration: Double = 0,
        maxDuration: Double = Double.greatestFiniteMagnitude
    ) -> [StudioSegment]? {
        let list = normalized(segments)
        guard let index = list.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        var result = list
        var segment = result[index]
        let minimum = min(max(minDuration, 0), segment.duration)
        switch edge {
        case .start:
            let floor = index > 0 ? result[index - 1].sourceEnd : 0
            segment.sourceStart = min(max(time, floor), segment.sourceEnd - minimum)
        case .end:
            let neighbor = index + 1 < result.count ? result[index + 1].sourceStart : maxDuration
            let ceiling = max(min(neighbor, maxDuration), segment.sourceStart + minimum)
            segment.sourceEnd = max(min(time, ceiling), segment.sourceStart + minimum)
        }
        result[index] = segment
        return normalized(result)
    }

    /// Splits the segment containing `time` into two at that point.
    /// Returns the new segment list, or nil when no segment contains
    /// the point.
    public static func split(_ segments: [StudioSegment], at time: Double) -> [StudioSegment]? {
        let list = normalized(segments)
        guard let index = list.firstIndex(where: { $0.sourceStart < time && time < $0.sourceEnd }) else {
            return nil
        }
        var result = list
        let segment = result[index]
        result[index] = StudioSegment(sourceStart: segment.sourceStart, sourceEnd: time)
        result.insert(StudioSegment(sourceStart: time, sourceEnd: segment.sourceEnd), at: index + 1)
        return result
    }

    /// Quantizes `time` down to a frame boundary at `frameRate`.
    /// Edit entry points snap through here so stored segment
    /// boundaries are frame-exact.
    public static func quantize(_ time: Double, frameRate: Double) -> Double {
        guard frameRate > 0 else {
            return time
        }
        return (time * frameRate).rounded(.down) / frameRate
    }
}

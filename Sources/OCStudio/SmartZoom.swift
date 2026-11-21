import Foundation
import OCRecording

/// Smart-zoom heuristics as data (defined before coding, per plan).
/// Generated keyframes are deterministic: the same journal and config
/// always produce the same keys, and every generated key stays
/// editable (the track records `origin` per key).
public struct SmartZoomConfig: Sendable, Hashable, Equatable, Codable {
    /// Clicks and attention dwells are the zoom triggers.
    public var triggerOnClicks: Bool
    public var triggerOnDwell: Bool
    /// A dwell starts a zoom after the cursor stays within
    /// `dwellRadius` pixels for `dwellSeconds`.
    public var dwellSeconds: Double
    public var dwellRadius: Double
    /// Zooms closer than this merge into one continuous zoom.
    public var mergeGapSeconds: Double
    /// Minimum zoom hold before releasing back to full frame.
    public var holdSeconds: Double
    /// Zoom in/out transition length in seconds.
    public var easeSeconds: Double
    /// Maximum zoom scale (1 = full frame).
    public var maxScale: Double
    /// Click zoom scale; dwell uses `dwellScale`.
    public var clickScale: Double
    public var dwellScale: Double

    public init(
        triggerOnClicks: Bool = true,
        triggerOnDwell: Bool = true,
        dwellSeconds: Double = 0.8,
        dwellRadius: Double = 60,
        mergeGapSeconds: Double = 0.6,
        holdSeconds: Double = 0.5,
        easeSeconds: Double = 0.35,
        maxScale: Double = 2.5,
        clickScale: Double = 2,
        dwellScale: Double = 1.6
    ) {
        self.triggerOnClicks = triggerOnClicks
        self.triggerOnDwell = triggerOnDwell
        self.dwellSeconds = dwellSeconds
        self.dwellRadius = dwellRadius
        self.mergeGapSeconds = mergeGapSeconds
        self.holdSeconds = holdSeconds
        self.easeSeconds = easeSeconds
        self.maxScale = maxScale
        self.clickScale = clickScale
        self.dwellScale = dwellScale
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SmartZoomConfig()
        triggerOnClicks = try container.decodeIfPresent(Bool.self, forKey: .triggerOnClicks) ?? defaults.triggerOnClicks
        triggerOnDwell = try container.decodeIfPresent(Bool.self, forKey: .triggerOnDwell) ?? defaults.triggerOnDwell
        dwellSeconds = try container.decodeIfPresent(Double.self, forKey: .dwellSeconds) ?? defaults.dwellSeconds
        dwellRadius = try container.decodeIfPresent(Double.self, forKey: .dwellRadius) ?? defaults.dwellRadius
        mergeGapSeconds =
            try container.decodeIfPresent(Double.self, forKey: .mergeGapSeconds) ?? defaults.mergeGapSeconds
        holdSeconds = try container.decodeIfPresent(Double.self, forKey: .holdSeconds) ?? defaults.holdSeconds
        easeSeconds = try container.decodeIfPresent(Double.self, forKey: .easeSeconds) ?? defaults.easeSeconds
        maxScale = try container.decodeIfPresent(Double.self, forKey: .maxScale) ?? defaults.maxScale
        clickScale = try container.decodeIfPresent(Double.self, forKey: .clickScale) ?? defaults.clickScale
        dwellScale = try container.decodeIfPresent(Double.self, forKey: .dwellScale) ?? defaults.dwellScale
    }
}

/// One zoom keyframe on the timeline. Center is normalized 0–1 over
/// the source frame (top-left origin); scale 1 is the full frame.
public struct StudioZoomKey: Sendable, Hashable, Equatable, Codable {
    public var id: UUID
    public var time: Double
    public var centerX: Double
    public var centerY: Double
    public var scale: Double
    public var origin: ZoomKeyOrigin

    public init(
        id: UUID = UUID(),
        time: Double,
        centerX: Double,
        centerY: Double,
        scale: Double,
        origin: ZoomKeyOrigin = .manual
    ) {
        self.id = id
        self.time = time
        self.centerX = centerX
        self.centerY = centerY
        self.scale = scale
        self.origin = origin
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        time = try container.decodeIfPresent(Double.self, forKey: .time) ?? 0
        centerX = try container.decodeIfPresent(Double.self, forKey: .centerX) ?? 0.5
        centerY = try container.decodeIfPresent(Double.self, forKey: .centerY) ?? 0.5
        scale = try container.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        origin = try container.decodeIfPresent(ZoomKeyOrigin.self, forKey: .origin) ?? .manual
    }
}

public enum ZoomKeyOrigin: String, Sendable, Hashable, Equatable, Codable {
    /// Written by the smart-zoom generator; still fully editable.
    case smart
    case manual
}

/// Evaluated zoom at one timeline time.
public struct StudioZoomValue: Sendable, Equatable {
    public var centerX: Double
    public var centerY: Double
    public var scale: Double

    /// Full-frame zoom (no-op render).
    public static let identity = StudioZoomValue(centerX: 0.5, centerY: 0.5, scale: 1)

    public init(centerX: Double, centerY: Double, scale: Double) {
        self.centerX = centerX
        self.centerY = centerY
        self.scale = scale
    }
}

/// Ordered zoom keyframes with smooth interpolation. Adjacent keys
/// interpolate with cosine easing; the center clamps so the zoomed
/// window never leaves the frame (see `ZoomMath`).
public struct StudioZoomTrack: Sendable, Hashable, Equatable, Codable {
    public var keys: [StudioZoomKey]

    public init(keys: [StudioZoomKey] = []) {
        self.keys = keys
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keys = try container.decodeIfPresent([StudioZoomKey].self, forKey: .keys) ?? []
    }

    /// True when no key zooms above 1 (render may skip the pass).
    public var isIdentity: Bool {
        keys.allSatisfy { $0.scale <= 1 }
    }

    /// Interpolated zoom at `time` with cosine easing between keys.
    public func value(at time: Double) -> StudioZoomValue {
        let sorted = keys.sorted { $0.time < $1.time }
        guard let first = sorted.first else {
            return .identity
        }
        if time <= first.time {
            return StudioZoomValue(centerX: first.centerX, centerY: first.centerY, scale: first.scale)
        }
        for index in sorted.indices.dropFirst() {
            let prev = sorted[index - 1]
            let next = sorted[index]
            if time <= next.time {
                let span = next.time - prev.time
                guard span > 0 else {
                    return StudioZoomValue(centerX: next.centerX, centerY: next.centerY, scale: next.scale)
                }
                let eased = ZoomMath.cosineEase((time - prev.time) / span)
                return StudioZoomValue(
                    centerX: prev.centerX + (next.centerX - prev.centerX) * eased,
                    centerY: prev.centerY + (next.centerY - prev.centerY) * eased,
                    scale: prev.scale + (next.scale - prev.scale) * eased)
            }
        }
        let last = sorted[sorted.count - 1]
        return StudioZoomValue(centerX: last.centerX, centerY: last.centerY, scale: last.scale)
    }
}

/// Zoom math: easing plus the edge clamp that keeps the zoomed
/// window inside the frame.
public enum ZoomMath {
    /// Cosine ease-in-out over unit time.
    public static func cosineEase(_ unitTime: Double) -> Double {
        let clamped = min(max(unitTime, 0), 1)
        return 0.5 - 0.5 * cos(clamped * Double.pi)
    }

    /// Clamps a normalized center so a `1/scale` window stays inside
    /// the unit frame. Scale ≤ 1 always returns 0.5.
    public static func clampCenter(_ center: Double, scale: Double) -> Double {
        guard scale > 1 else {
            return 0.5
        }
        let half = 0.5 / scale
        return min(max(center, half), 1 - half)
    }

    /// Source-pixel crop rect for a zoom value over a W×H frame.
    public static func cropRect(value: StudioZoomValue, width: Double, height: Double) -> CGRect {
        let scale = max(value.scale, 1)
        let cropWidth = width / scale
        let cropHeight = height / scale
        let centerX = clampCenter(value.centerX, scale: scale) * width
        let centerY = clampCenter(value.centerY, scale: scale) * height
        return CGRect(
            x: centerX - cropWidth / 2, y: centerY - cropHeight / 2, width: cropWidth, height: cropHeight)
    }
}

/// Deterministic smart-zoom keyframe generator. Clicks zoom to the
/// click point; cursor dwells zoom to the dwell point. Nearby zooms
/// merge; every key records `.smart` origin and stays editable.
/// Times are timeline seconds; the caller maps source→timeline
/// before generating.
public enum SmartZoomGenerator {
    /// Maps journal events (source seconds) onto the timeline,
    /// dropping events inside cut gaps. Generate from the result so
    /// key times are timeline seconds.
    public static func mapEvents(_ events: [JournalEvent], segments: [StudioSegment]) -> [JournalEvent] {
        let list = StudioTimeMap.normalized(segments)
        return events.compactMap { event in
            guard let mapped = StudioTimeMap.timelineTime(at: event.outputTime, segments: list) else {
                return nil
            }
            var relocated = event
            relocated.outputTime = mapped
            return relocated
        }
    }

    /// Generates keys from timeline-mapped journal events (see
    /// `mapEvents`) over `duration` seconds. Centers normalize by the
    /// source size. Pure and deterministic: same inputs, same keys.
    public static func generate(
        events: [JournalEvent],
        duration: Double,
        sourceWidth: Double,
        sourceHeight: Double,
        config: SmartZoomConfig = SmartZoomConfig()
    ) -> [StudioZoomKey] {
        var spans: [ZoomSpan] = []
        if config.triggerOnClicks {
            spans += clickSpans(events: events, config: config)
        }
        if config.triggerOnDwell {
            spans += dwellSpans(events: events, config: config)
        }
        let merged = merge(spans: spans.sorted { $0.start < $1.start }, gap: config.mergeGapSeconds)
        let pixelKeys = keys(for: merged, duration: duration, config: config)
        return normalize(pixelKeys, width: sourceWidth, height: sourceHeight)
    }

    private struct PanWaypoint: Sendable {
        var time: Double
        var pointX: Double
        var pointY: Double
        var scale: Double
    }

    private struct ZoomSpan: Sendable {
        var start: Double
        var end: Double
        var pointX: Double
        var pointY: Double
        var scale: Double
        var waypoints: [PanWaypoint] = []
    }

    private static func clickSpans(events: [JournalEvent], config: SmartZoomConfig) -> [ZoomSpan] {
        events.compactMap { event -> ZoomSpan? in
            guard event.kind == .click, let pointX = event.x, let pointY = event.y else {
                return nil
            }
            let scale = min(config.clickScale, config.maxScale)
            return ZoomSpan(
                start: event.outputTime - config.easeSeconds,
                end: event.outputTime + config.holdSeconds,
                pointX: pointX, pointY: pointY, scale: scale)
        }
    }

    private static func dwellSpans(events: [JournalEvent], config: SmartZoomConfig) -> [ZoomSpan] {
        let samples = events.filter { $0.kind == .cursor && $0.x != nil && $0.y != nil }
        var spans: [ZoomSpan] = []
        var index = 0
        while index < samples.count {
            let anchor = samples[index]
            let anchorX = anchor.x ?? 0
            let anchorY = anchor.y ?? 0
            var last = index
            while last + 1 < samples.count {
                let next = samples[last + 1]
                let deltaX = (next.x ?? 0) - anchorX
                let deltaY = (next.y ?? 0) - anchorY
                if deltaX * deltaX + deltaY * deltaY > config.dwellRadius * config.dwellRadius {
                    break
                }
                last += 1
            }
            let dwell = samples[last].outputTime - anchor.outputTime
            if dwell >= config.dwellSeconds {
                let scale = min(config.dwellScale, config.maxScale)
                spans.append(
                    ZoomSpan(
                        start: anchor.outputTime - config.easeSeconds,
                        end: samples[last].outputTime + config.holdSeconds,
                        pointX: anchorX, pointY: anchorY, scale: scale))
                index = last + 1
            } else {
                index += 1
            }
        }
        return spans
    }

    private static func merge(spans: [ZoomSpan], gap: Double) -> [ZoomSpan] {
        var result: [ZoomSpan] = []
        for span in spans {
            if let last = result.last, span.start - last.end <= gap {
                result[result.count - 1].end = max(last.end, span.end)
                let previous =
                    last.waypoints.last
                    ?? PanWaypoint(
                        time: last.start, pointX: last.pointX, pointY: last.pointY, scale: last.scale)
                let distance = hypot(span.pointX - previous.pointX, span.pointY - previous.pointY)
                if distance > 1 || abs(span.scale - previous.scale) > 0.01 {
                    result[result.count - 1].waypoints.append(
                        PanWaypoint(
                            time: max(span.start, previous.time),
                            pointX: span.pointX, pointY: span.pointY, scale: span.scale))
                }
            } else {
                result.append(span)
            }
        }
        return result
    }

    private static func keys(for spans: [ZoomSpan], duration: Double, config: SmartZoomConfig) -> [StudioZoomKey] {
        var keys: [StudioZoomKey] = []
        for span in spans {
            let start = max(span.start, 0)
            let end = min(span.end, duration)
            guard end > start else {
                continue
            }
            var currentX = span.pointX
            var currentY = span.pointY
            var currentScale = span.scale
            // Keys carry pixel centers here; the caller normalizes by
            // the source size. Ease-in, optional intermediate pans, hold, ease-out.
            keys.append(
                StudioZoomKey(
                    time: start, centerX: currentX, centerY: currentY, scale: 1, origin: .smart))
            keys.append(
                StudioZoomKey(
                    time: min(start + config.easeSeconds, end), centerX: currentX, centerY: currentY,
                    scale: currentScale, origin: .smart))
            for stop in span.waypoints where stop.time > start && stop.time < end {
                keys.append(
                    StudioZoomKey(
                        time: stop.time, centerX: currentX, centerY: currentY,
                        scale: currentScale, origin: .smart))
                currentX = stop.pointX
                currentY = stop.pointY
                currentScale = stop.scale
                keys.append(
                    StudioZoomKey(
                        time: min(stop.time + config.easeSeconds, end), centerX: currentX, centerY: currentY,
                        scale: currentScale, origin: .smart))
            }
            keys.append(
                StudioZoomKey(
                    time: end, centerX: currentX, centerY: currentY, scale: currentScale, origin: .smart))
            let release = min(end + config.easeSeconds, duration)
            if release > end {
                keys.append(
                    StudioZoomKey(
                        time: release, centerX: currentX, centerY: currentY, scale: 1, origin: .smart))
            }
        }
        return keys.sorted { $0.time < $1.time }
    }

    /// Normalizes pixel-center keys to unit centers for `width`×`height`.
    public static func normalize(_ keys: [StudioZoomKey], width: Double, height: Double) -> [StudioZoomKey] {
        guard width > 0, height > 0 else {
            return keys
        }
        return keys.map { key in
            var normalized = key
            normalized.centerX = key.centerX / width
            normalized.centerY = key.centerY / height
            return normalized
        }
    }
}

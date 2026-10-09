import CoreMedia
import Foundation

/// Shared host-time clock: every source (screen, mic, system audio,
/// camera, events) timestamps in host seconds from `CMClock`, so one
/// pause map retimes them all identically.
public enum RecordingClock {
    /// Current host time in seconds.
    public static func now() -> Double {
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        return Double(time.value) / Double(time.timescale)
    }
}

/// One pause interval in host seconds: `[pausedAt, resumedAt)`.
public struct PauseInterval: Sendable, Hashable, Equatable, Codable {
    public var pausedAt: Double
    public var resumedAt: Double

    public init(pausedAt: Double, resumedAt: Double) {
        self.pausedAt = pausedAt
        self.resumedAt = resumedAt
    }

    public var duration: Double {
        max(resumedAt - pausedAt, 0)
    }

    public func contains(_ hostTime: Double) -> Bool {
        hostTime >= pausedAt && hostTime < resumedAt
    }
}

/// Maps host timestamps to output timestamps by removing paused time
/// from every track and event. Repeated pause/resume cycles compose:
/// output time is host time minus the session start minus all paused
/// time before the sample.
public struct RecordingTimebase: Sendable, Equatable {
    /// Host time of the first recorded sample.
    public var startHostTime: Double
    public private(set) var pauses: [PauseInterval]
    private var openPause: Double?

    public init(startHostTime: Double) {
        self.startHostTime = startHostTime
        pauses = []
        openPause = nil
    }

    public var isPaused: Bool {
        openPause != nil
    }

    public mutating func notePause(at hostTime: Double) {
        guard openPause == nil else {
            return
        }
        openPause = hostTime
    }

    public mutating func noteResume(at hostTime: Double) {
        guard let pausedAt = openPause else {
            return
        }
        openPause = nil
        pauses.append(PauseInterval(pausedAt: pausedAt, resumedAt: hostTime))
    }

    /// Total paused time strictly before `hostTime` (open pauses count
    /// up to `hostTime`, so live HUD math stays correct mid-pause).
    public func pausedDuration(before hostTime: Double) -> Double {
        var total = pauses.reduce(0.0) { partial, pause in
            if hostTime <= pause.pausedAt {
                return partial
            }
            return partial + min(hostTime, pause.resumedAt) - pause.pausedAt
        }
        if let pausedAt = openPause, hostTime > pausedAt {
            total += hostTime - pausedAt
        }
        return total
    }

    /// Output timestamp for a sample taken at `hostTime`. Samples
    /// inside a pause map to the pause start (the service drops them;
    /// the mapping keeps export math total).
    public func outputTime(for hostTime: Double) -> Double {
        max(hostTime - startHostTime - pausedDuration(before: hostTime), 0)
    }

    /// True when a sample at `hostTime` falls inside paused time and
    /// must be dropped from every track and the journal.
    public func isPausedSample(hostTime: Double) -> Bool {
        if let pausedAt = openPause, hostTime >= pausedAt {
            return true
        }
        return pauses.contains { $0.contains(hostTime) }
    }
}

/// A/V synchronization measurement over timestamped flash/tone
/// fixtures: `videoTimes` are flash-frame output times, `audioTimes`
/// are tone-onset output times. The budget is offset ≤40ms and
/// start→end offset change ≤10ms over 10 minutes.
public enum AVOffsetAnalyzer {
    public struct Verdict: Sendable, Equatable {
        /// Median video-minus-audio offset in milliseconds.
        public let offsetMs: Double
        /// Absolute drift from first-half to second-half offset (ms).
        public let driftMs: Double
        public let sampleCount: Int

        public var meetsOffsetBudget: Bool {
            abs(offsetMs) <= 40
        }

        public var meetsDriftBudget: Bool {
            driftMs <= 10
        }
    }

    /// Pairs each flash with its nearest tone and measures offset and
    /// drift. Requires at least two pairs; fewer is unmeasurable.
    public static func analyze(videoTimes: [Double], audioTimes: [Double]) -> Verdict? {
        guard videoTimes.count >= 2, !audioTimes.isEmpty else {
            return nil
        }
        let sortedAudio = audioTimes.sorted()
        var offsets: [Double] = []
        for video in videoTimes.sorted() {
            if let nearest = sortedAudio.min(by: { abs($0 - video) < abs($1 - video) }) {
                offsets.append((video - nearest) * 1000)
            }
        }
        guard offsets.count >= 2 else {
            return nil
        }
        let sorted = offsets.sorted()
        let median = sorted[sorted.count / 2]
        let half = sorted.count / 2
        let first = sorted.prefix(half)
        let second = sorted.suffix(sorted.count - half)
        let mean: ([Double]) -> Double = { values in
            values.reduce(0, +) / Double(max(values.count, 1))
        }
        let drift = abs(mean(Array(second)) - mean(Array(first)))
        return Verdict(offsetMs: median, driftMs: drift, sampleCount: offsets.count)
    }
}

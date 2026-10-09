import Foundation

/// Motion-blur specification as data (defined before coding).
///
/// The blur is a temporal box filter: the render graph samples the
/// fully composited frame (screen + zoom + overlays + background) at
/// sub-frame offsets behind the current time and averages them.
/// Static content is identical across samples, so static text stays
/// sharp while moving content smears naturally. Intensity 0 takes a
/// single sample, reproducing the unblurred render exactly.
public struct MotionBlurSettings: Sendable, Hashable, Equatable, Codable {
    /// Blur strength 0–1. 0 disables the pass (one sample).
    public var intensity: Double
    /// Shutter angle in degrees (180 = half-frame exposure).
    /// Maps to the sample window together with intensity.
    public var shutterAngle: Double
    /// Hard cap on temporal samples per output frame.
    public var maxSamples: Int

    /// Documented upper bound for `maxSamples`. A corrupt or hostile
    /// manifest cannot turn one output frame into an unbounded loop
    /// and allocation.
    public static let maxSamplesBound = 32

    public init(intensity: Double = 0, shutterAngle: Double = 180, maxSamples: Int = 8) {
        self.intensity = min(max(intensity, 0), 1)
        self.shutterAngle = min(max(shutterAngle, 0), 720)
        self.maxSamples = min(max(maxSamples, 1), Self.maxSamplesBound)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = MotionBlurSettings()
        // Clamp decoded values exactly like the memberwise init: a
        /// stored manifest is untrusted input.
        let decodedIntensity =
            try container.decodeIfPresent(Double.self, forKey: .intensity) ?? defaults.intensity
        let decodedAngle =
            try container.decodeIfPresent(Double.self, forKey: .shutterAngle) ?? defaults.shutterAngle
        let decodedSamples =
            try container.decodeIfPresent(Int.self, forKey: .maxSamples) ?? defaults.maxSamples
        self.init(
            intensity: decodedIntensity, shutterAngle: decodedAngle, maxSamples: decodedSamples)
    }
    /// True when the pass can be skipped (identical output).
    public var isIdentity: Bool {
        intensity <= 0
    }
}

/// Temporal sampling plan for one output frame.
public enum MotionBlur {
    /// Sample offsets in seconds behind `time` (the first offset is
    /// always 0 = the current frame). Offsets clamp at the segment
    /// start: samples never cross a cut boundary into an unrelated
    /// moment (see `segmentStart`).
    public static func sampleOffsets(
        time: Double,
        segmentStart: Double,
        frameInterval: Double,
        settings: MotionBlurSettings
    ) -> [Double] {
        guard !settings.isIdentity, settings.maxSamples > 1, frameInterval > 0 else {
            return [0]
        }
        let samples = min(
            max(Int((settings.intensity * Double(settings.maxSamples)).rounded()), 2), settings.maxSamples)
        let window = frameInterval * (settings.shutterAngle / 360) * settings.intensity
        guard window > 0 else {
            return [0]
        }
        var offsets: [Double] = []
        for index in 0..<samples {
            let fraction = samples == 1 ? 0 : Double(index) / Double(samples - 1)
            let candidate = time - window * fraction
            offsets.append(max(candidate, segmentStart) - time)
        }
        return offsets
    }

    /// Per-sample weights (uniform box average).
    public static func weights(sampleCount: Int) -> [Double] {
        guard sampleCount > 0 else {
            return []
        }
        return Array(repeating: 1 / Double(sampleCount), count: sampleCount)
    }

    /// Cache bound: the render graph keeps at most this many
    /// composited frames for temporal reuse.
    public static func cacheBound(settings: MotionBlurSettings) -> Int {
        max(min(settings.maxSamples, 16), 1)
    }
}

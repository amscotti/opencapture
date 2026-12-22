import Foundation

/// Studio audio mix as data. Preview and export honor the same
/// timeline/gain/channel map: per-source mute and volume over the
/// retained tracks, plus a stereo→mono downmix switch. Sources that
/// were disabled at capture time have no controls — editing cannot
/// recover audio that was never recorded.
/// Audio behavior when a segment's playback rate is not 1x.
public enum StudioAudioSpeedMode: String, Sendable, Hashable, Equatable, Codable {
    /// Pitch-preserving time-stretch via `AVAudioUnitTimePitch` for `[0.5x, 4.0x]`;
    /// falls back to silence outside that range.
    case timePitch
    /// Emits exact-length silence for any segment whose rate != 1x.
    case mute
}

public struct StudioAudioMix: Sendable, Hashable, Equatable, Codable {
    public var micMuted: Bool
    public var micGain: Double
    public var systemMuted: Bool
    public var systemGain: Double
    /// Mixed-track (flat import) mute/gain. Ignored for bundles.
    public var mixedMuted: Bool
    public var mixedGain: Double
    /// True downmixes the final mix to one channel.
    public var mono: Bool
    /// How audio adapts for non-1x speed segments (default pitch-preserving).
    public var speedMode: StudioAudioSpeedMode

    public init(
        micMuted: Bool = false,
        micGain: Double = 1,
        systemMuted: Bool = false,
        systemGain: Double = 1,
        mixedMuted: Bool = false,
        mixedGain: Double = 1,
        mono: Bool = false,
        speedMode: StudioAudioSpeedMode = .timePitch
    ) {
        self.micMuted = micMuted
        self.micGain = micGain
        self.systemMuted = systemMuted
        self.systemGain = systemGain
        self.mixedMuted = mixedMuted
        self.mixedGain = mixedGain
        self.mono = mono
        self.speedMode = speedMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = StudioAudioMix()
        micMuted = try container.decodeIfPresent(Bool.self, forKey: .micMuted) ?? defaults.micMuted
        micGain = try container.decodeIfPresent(Double.self, forKey: .micGain) ?? defaults.micGain
        systemMuted = try container.decodeIfPresent(Bool.self, forKey: .systemMuted) ?? defaults.systemMuted
        systemGain = try container.decodeIfPresent(Double.self, forKey: .systemGain) ?? defaults.systemGain
        mixedMuted = try container.decodeIfPresent(Bool.self, forKey: .mixedMuted) ?? defaults.mixedMuted
        mixedGain = try container.decodeIfPresent(Double.self, forKey: .mixedGain) ?? defaults.mixedGain
        mono = try container.decodeIfPresent(Bool.self, forKey: .mono) ?? defaults.mono
        speedMode = try container.decodeIfPresent(StudioAudioSpeedMode.self, forKey: .speedMode) ?? defaults.speedMode
    }
}

/// Retained audio track identity for gain lookup.
public enum StudioAudioTrack: String, Sendable, Hashable, Equatable {
    case mic
    case system
    case mixed
}

/// Gain resolution: per-track mute/gain plus journal mic-mute spans.
/// `micMutedAtSourceTime` answers the journal (`EventJournal.isMicMuted`);
/// injected as a closure so this stays pure and testable.
public enum StudioAudioGains {
    /// Linear gain for `track` at a source time. Mute spans silence
    /// the mic regardless of the mixer's fader: speech deliberately
    /// muted during capture stays muted.
    public static func gain(
        track: StudioAudioTrack,
        sourceTime: Double,
        mix: StudioAudioMix,
        micMutedAtSourceTime: (Double) -> Bool
    ) -> Double {
        switch track {
        case .mic:
            if mix.micMuted || micMutedAtSourceTime(sourceTime) {
                return 0
            }
            return max(mix.micGain, 0)
        case .system:
            return mix.systemMuted ? 0 : max(mix.systemGain, 0)
        case .mixed:
            return mix.mixedMuted ? 0 : max(mix.mixedGain, 0)
        }
    }

    /// Downmixes interleaved stereo `frames` to mono in place by
    /// averaging channel pairs. Non-stereo layouts pass through.
    public static func downmixToMono(interleaved: inout [Float], channels: Int) -> [Float] {
        guard channels == 2 else {
            return interleaved
        }
        var mono: [Float] = []
        mono.reserveCapacity(interleaved.count / 2)
        var index = 0
        while index + 1 < interleaved.count {
            mono.append((interleaved[index] + interleaved[index + 1]) / 2)
            index += 2
        }
        return mono
    }
}

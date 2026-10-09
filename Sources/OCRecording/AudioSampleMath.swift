import Foundation

/// Pure PCM sample math for retained-audio mixing (REC-04/05/09).
/// Channels are separate `[Float]` arrays; every function is total
/// and deterministic so tests pin exact behavior. The flattened mix
/// applies gains, mute-span silence, mono conversion, and
/// resampling — the retained tracks keep device rate and layout.
public enum AudioSampleMath {
    /// Mix-down sample rate for the flattened file.
    public static let mixSampleRate = 48_000.0

    /// Applies mic/system gains and sums two tracks. Shorter tracks
    /// zero-pad; channel counts follow the wider track (mono upmixes
    /// by duplication).
    public static func mix(
        mic: [[Float]], system: [[Float]], micGain: Double, systemGain: Double
    ) -> [[Float]] {
        let channels = max(mic.count, system.count, 1)
        let length = max(mic.first?.count ?? 0, system.first?.count ?? 0)
        guard length > 0 else {
            return Array(repeating: [], count: channels)
        }
        var out = Array(repeating: Array(repeating: Float(0), count: length), count: channels)
        for channel in 0..<channels {
            let micChannel = mic.isEmpty ? [] : mic[min(channel, mic.count - 1)]
            let systemChannel = system.isEmpty ? [] : system[min(channel, system.count - 1)]
            for index in 0..<length {
                let micSample = index < micChannel.count ? Double(micChannel[index]) : 0
                let systemSample = index < systemChannel.count ? Double(systemChannel[index]) : 0
                out[channel][index] = Float(micSample * micGain + systemSample * systemGain)
            }
        }
        return out
    }

    /// Zeroes samples inside mute spans (`(start, end)` seconds at
    /// `sampleRate`). Live mic mute omits retained samples; the export
    /// renders those spans silent, so post-recording gain changes can
    /// never expose muted speech (the retained track has nothing there
    /// to amplify).
    public static func applyMuteSpans(
        _ samples: [[Float]], sampleRate: Double, spans: [(start: Double, end: Double)]
    ) -> [[Float]] {
        guard !spans.isEmpty, sampleRate > 0 else {
            return samples
        }
        return samples.map { channel in
            var muted = channel
            for span in spans {
                let from = max(Int((span.start * sampleRate).rounded()), 0)
                let until = min(Int((span.end * sampleRate).rounded()), muted.count)
                guard from < until else {
                    continue
                }
                for index in from..<until {
                    muted[index] = 0
                }
            }
            return muted
        }
    }

    /// Averages channels to mono.
    public static func toMono(_ samples: [[Float]]) -> [Float] {
        guard !samples.isEmpty else {
            return []
        }
        let length = samples.map { $0.count }.max() ?? 0
        var mono = Array(repeating: Float(0), count: length)
        for index in 0..<length {
            var sum = 0.0
            for channel in samples where index < channel.count {
                sum += Double(channel[index])
            }
            mono[index] = Float(sum / Double(max(samples.count, 1)))
        }
        return mono
    }

    /// Linear resampling to `targetRate`. Explicit and documented;
    /// quality-critical paths stay at device rate until this point.
    public static func resample(_ samples: [Float], fromRate: Double, toRate: Double) -> [Float] {
        guard !samples.isEmpty, fromRate > 0, toRate > 0, fromRate != toRate else {
            return samples
        }
        let ratio = fromRate / toRate
        let count = Int((Double(samples.count) / ratio).rounded())
        guard count > 0 else {
            return []
        }
        var out = Array(repeating: Float(0), count: count)
        for index in 0..<count {
            let position = Double(index) * ratio
            let lower = Int(position)
            let upper = min(lower + 1, samples.count - 1)
            let fraction = Float(position - Double(lower))
            out[index] = samples[lower] * (1 - fraction) + samples[upper] * fraction
        }
        return out
    }

    /// Peak absolute level of one chunk (HUD mic meter, 0–1-ish).
    public static func peak(_ samples: [Float]) -> Float {
        var peak: Float = 0
        for sample in samples {
            let absolute = abs(sample)
            if absolute > peak {
                peak = absolute
            }
        }
        return peak
    }
}

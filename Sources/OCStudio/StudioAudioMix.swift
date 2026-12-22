import AVFoundation
import CoreMedia
import Foundation
import OCCore
import OCRecording

/// Timeline-ordered mix plan: which source ranges land where, with
/// the mixer's gains. Built from the revision; the mixer executes it
/// in bounded chunks.
public struct AudioMixPlan: Sendable {
    /// One input file's timeline placement.
    public struct Input: Sendable {
        public var url: URL
        public var track: StudioAudioTrack
        /// Timeline-ordered (timelineStart, sourceStart, duration).
        public var ranges: [AudioRange]
    }

    public var inputs: [Input]
    public var timelineDuration: Double
    public var mix: StudioAudioMix
    /// Mic-mute spans in source seconds (from the journal).
    public var muteSpans: [(start: Double, end: Double)]

    public init(inputs: [Input], timelineDuration: Double, mix: StudioAudioMix, muteSpans: [(Double, Double)]) {
        self.inputs = inputs
        self.timelineDuration = timelineDuration
        self.mix = mix
        self.muteSpans = muteSpans
    }

    public var hasTracks: Bool {
        !inputs.isEmpty && inputs.contains { !$0.ranges.isEmpty }
    }

    /// Builds the plan from a revision: segments place source ranges
    /// on the timeline; mic segments concatenate at their starts;
    /// mute spans come from the journal.
    public static func build(revision: StudioExportRevision) -> AudioMixPlan {
        let document = revision.document
        let segments = StudioTimeMap.normalized(document.segments)
        let files = document.source.files
        var inputs: [AudioMixPlan.Input] = []
        switch document.source.kind {
        case .bundle:
            let offset = document.source.screenStartOutput
            let outputSegments = segments.map {
                StudioSegment(
                    id: $0.id,
                    sourceStart: $0.sourceStart + offset,
                    sourceEnd: $0.sourceEnd + offset,
                    rate: $0.rate)
            }
            for (index, name) in files.mic.enumerated() {
                let start = index < files.micStarts.count ? files.micStarts[index] : 0
                let end =
                    index + 1 < files.micStarts.count ? files.micStarts[index + 1] : Double.greatestFiniteMagnitude
                let ranges = place(pieceStart: start, pieceEnd: end, pieceOffset: start, segments: outputSegments)
                if !ranges.isEmpty {
                    inputs.append(
                        Input(url: revision.sourceURL(name: name), track: .mic, ranges: ranges))
                }
            }
            if let system = files.system {
                let ranges = place(
                    pieceStart: files.systemStart, pieceEnd: Double.greatestFiniteMagnitude,
                    pieceOffset: files.systemStart, segments: outputSegments)
                if !ranges.isEmpty {
                    inputs.append(Input(url: revision.sourceURL(name: system), track: .system, ranges: ranges))
                }
            }
        case .flatImport:
            let ranges = place(
                pieceStart: 0, pieceEnd: Double.greatestFiniteMagnitude, pieceOffset: 0, segments: segments)
            if !ranges.isEmpty {
                inputs.append(
                    Input(url: revision.sourceURL(name: files.screen), track: .mixed, ranges: ranges))
            }
        }
        let rawMuteSpans = revision.journal.events.compactMap { event -> (Double, Double)? in
            guard event.kind == .micMute else {
                return nil
            }
            return (event.outputTime, event.muteEnd ?? event.outputTime)
        }
        let muteSpans = normalizeMuteSpans(rawMuteSpans)
        return AudioMixPlan(
            inputs: inputs,
            timelineDuration: StudioTimeMap.duration(segments: segments),
            mix: document.audio,
            muteSpans: muteSpans)
    }

    private static func normalizeMuteSpans(_ spans: [(start: Double, end: Double)]) -> [(start: Double, end: Double)] {
        let sorted = spans.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var merged: [(start: Double, end: Double)] = []
        for span in sorted {
            if let last = merged.last, span.start <= last.end {
                merged[merged.count - 1].end = max(last.end, span.end)
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    /// Intersects one source piece [pieceStart, pieceEnd) with the
    /// timeline segments, returning timeline-ordered ranges.
    /// `pieceOffset` converts source time to file time.
    public static func place(
        pieceStart: Double, pieceEnd: Double, pieceOffset: Double, segments: [StudioSegment]
    ) -> [AudioRange] {
        var ranges: [AudioRange] = []
        var timeline = 0.0
        for segment in segments {
            let rate = StudioSegment.clampRate(segment.rate)
            let overlapStart = max(segment.sourceStart, pieceStart)
            let overlapEnd = min(segment.sourceEnd, pieceEnd)
            if overlapEnd > overlapStart {
                ranges.append(
                    AudioRange(
                        timelineStart: timeline + (overlapStart - segment.sourceStart) / rate,
                        sourceStart: overlapStart - pieceOffset,
                        duration: (overlapEnd - overlapStart) / rate,
                        pieceOffset: pieceOffset,
                        rate: rate))
            }
            timeline += segment.duration
        }
        return ranges
    }
}

/// One placed audio range: timeline start, file offset, and the
/// piece offset converting file time back to source time
/// (source = file + pieceOffset; mute spans are source-timed).
/// `timelineStart` and `duration` are in output timeline seconds.
public struct AudioRange: Sendable, Equatable {
    public var timelineStart: Double
    public var sourceStart: Double
    public var duration: Double
    public var pieceOffset: Double
    public var rate: Double

    public init(
        timelineStart: Double,
        sourceStart: Double,
        duration: Double,
        pieceOffset: Double = 0,
        rate: Double = StudioSegment.defaultRate
    ) {
        self.timelineStart = timelineStart
        self.sourceStart = sourceStart
        self.duration = duration
        self.pieceOffset = pieceOffset
        self.rate = StudioSegment.clampRate(rate)
    }
}

public enum AudioMixer {
    public static let sampleRate = 48_000.0
    /// Timeline seconds mixed per chunk (bounded memory).
    public static let chunkSeconds = 10.0

    /// Mixes the full timeline to an AAC `.m4a` file.
    public static func mix(
        plan: AudioMixPlan,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws {
        try await mixWindow(
            plan: plan, start: 0, duration: plan.timelineDuration,
            outputURL: outputURL, progress: progress, isCancelled: isCancelled)
    }

    /// Mixes one timeline window (preview clips and bounded tests
    /// share the export path through here).
    public static func mixWindow(
        plan: AudioMixPlan,
        start: Double,
        duration: Double,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws {
        let channels = plan.mix.mono ? 1 : 2
        let (file, format) = try openMixWriter(outputURL: outputURL, channels: channels)
        let readerPool = AudioReaderPool()
        var cursor = start
        let end = min(start + duration, plan.timelineDuration)
        while cursor < end {
            if isCancelled?() == true {
                throw OCError(code: .studioExportCancelled)
            }
            let length = min(chunkSeconds, end - cursor)
            let frames = Int((length * sampleRate).rounded())
            guard frames > 0 else {
                break
            }
            let mixed = try await mixChunk(
                plan: plan, start: cursor, frames: frames, readerPool: readerPool)
            try writeChunk(file: file, format: format, mixed: mixed, frames: frames, mono: plan.mix.mono)
            cursor += length
            progress?(min((cursor - start) / max(duration, 0.001), 1))
        }
    }

    /// Mixes one chunk to interleaved stereo float pairs.
    static func mixChunk(
        plan: AudioMixPlan, start: Double, frames: Int, readerPool: AudioReaderPool? = nil
    ) async throws -> [(Float, Float)] {
        let pool = readerPool ?? AudioReaderPool()
        var mixed = Array(repeating: (Float(0), Float(0)), count: frames)
        for input in plan.inputs {
            let ranges = input.ranges.filter { range in
                range.timelineStart < start + Double(frames) / sampleRate
                    && range.timelineStart + range.duration > start
            }
            for range in ranges {
                let window = MixAccumulateWindow(
                    input: input, range: range, plan: plan, chunkStart: start)
                try await accumulate(window, readerPool: pool, mixed: &mixed)
            }
        }
        return mixed
    }

    private struct MixAccumulateWindow {
        let input: AudioMixPlan.Input
        let range: AudioRange
        let plan: AudioMixPlan
        let chunkStart: Double
    }

    private static func accumulate(
        _ window: MixAccumulateWindow, readerPool: AudioReaderPool, mixed: inout [(Float, Float)]
    ) async throws {
        let input = window.input
        let range = window.range
        let plan = window.plan
        let chunkStart = window.chunkStart
        let chunkEnd = chunkStart + Double(mixed.count) / sampleRate
        let from = max(range.timelineStart, chunkStart)
        let until = min(range.timelineStart + range.duration, chunkEnd)
        guard until > from else {
            return
        }
        let rate = StudioSegment.clampRate(range.rate)
        let isSpeedChange = abs(rate - 1.0) > 0.000_1
        if isSpeedChange {
            guard plan.mix.speedMode == .timePitch,
                rate >= StudioSegment.timePitchMinRate,
                rate <= StudioSegment.timePitchMaxRate
            else {
                // Exact-length silence fallback for `.mute` or out-of-range rates.
                return
            }
        }
        let rawOffset = range.sourceStart + (from - range.timelineStart) * rate
        let windowStart = rawOffset + range.pieceOffset
        let windowEnd = windowStart + (until - from) * rate

        let windows: [(start: Double, end: Double)] =
            input.track == .mic && !plan.muteSpans.isEmpty
            ? unmutedWindows(from: windowStart, to: windowEnd, muteSpans: plan.muteSpans)
            : [(windowStart, windowEnd)]

        for sub in windows {
            let skipped =
                input.track == .mic
                ? skippedMuteDuration(
                    pieceStart: range.pieceOffset, upTo: sub.start, muteSpans: plan.muteSpans)
                : 0.0
            let fileOffset = max((sub.start - range.pieceOffset) - skipped, 0)
            let sourceSeconds = sub.end - sub.start
            let rawSamples = try await readerPool.readPCM(url: input.url, at: fileOffset, seconds: sourceSeconds)
            let samples: [(Float, Float)]
            if isSpeedChange {
                let targetFrames = max(Int(((sourceSeconds / rate) * sampleRate).rounded()), 0)
                samples = timeStretch(samples: rawSamples, rate: rate, targetFrames: targetFrames)
            } else {
                samples = rawSamples
            }
            let timelineOffset = from + (sub.start - windowStart) / rate - chunkStart
            let baseFrame = Int((timelineOffset * sampleRate).rounded())
            for (index, sample) in samples.enumerated() {
                let frame = baseFrame + index
                guard frame >= 0, frame < mixed.count else {
                    continue
                }
                let sourceTime = sub.start + (Double(index) / sampleRate) * rate
                let gain = Float(
                    StudioAudioGains.gain(
                        track: input.track, sourceTime: sourceTime, mix: plan.mix,
                        micMutedAtSourceTime: { time in isMuted(time, spans: plan.muteSpans) }))
                mixed[frame].0 += sample.0 * gain
                mixed[frame].1 += sample.1 * gain
            }
        }
    }

    /// Pitch-preserving time-stretch over stereo 48 kHz PCM using
    /// `AVAudioEngine` offline manual rendering + `AVAudioUnitTimePitch`.
    static func timeStretch(samples: [(Float, Float)], rate: Double, targetFrames: Int) -> [(Float, Float)] {
        guard !samples.isEmpty, targetFrames > 0 else {
            return []
        }
        guard
            let format = AVAudioFormat(
                standardFormatWithSampleRate: sampleRate, channels: 2),
            let inputBuffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else {
            return Array(repeating: (Float(0), Float(0)), count: targetFrames)
        }
        inputBuffer.frameLength = AVAudioFrameCount(samples.count)
        if let left = inputBuffer.floatChannelData?[0], let right = inputBuffer.floatChannelData?[1] {
            for (index, sample) in samples.enumerated() {
                left[index] = sample.0
                right[index] = sample.1
            }
        }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = Float(rate)
        timePitch.pitch = 0
        engine.attach(player)
        engine.attach(timePitch)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        let maxChunk: AVAudioFrameCount = 4096
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxChunk)
            try engine.start()
        } catch {
            return Array(repeating: (Float(0), Float(0)), count: targetFrames)
        }
        defer {
            player.stop()
            engine.stop()
            engine.disableManualRenderingMode()
        }
        player.scheduleBuffer(inputBuffer, at: nil, options: [])
        player.play()
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxChunk) else {
            return Array(repeating: (Float(0), Float(0)), count: targetFrames)
        }
        var result: [(Float, Float)] = []
        result.reserveCapacity(targetFrames)
        while result.count < targetFrames {
            let remaining = AVAudioFrameCount(min(Int(maxChunk), targetFrames - result.count))
            guard let status = try? engine.renderOffline(remaining, to: outputBuffer) else {
                break
            }
            if status == .success, let left = outputBuffer.floatChannelData?[0],
                let right = outputBuffer.floatChannelData?[1]
            {
                let count = Int(outputBuffer.frameLength)
                for index in 0..<count {
                    result.append((left[index], right[index]))
                }
            } else if status == .insufficientDataFromInputNode {
                continue
            } else {
                break
            }
        }
        if result.count < targetFrames {
            result.append(contentsOf: repeatElement((Float(0), Float(0)), count: targetFrames - result.count))
        }
        return result
    }

    private static func unmutedWindows(
        from start: Double, to end: Double, muteSpans: [(start: Double, end: Double)]
    ) -> [(start: Double, end: Double)] {
        var windows = [(start: start, end: end)]
        for span in muteSpans {
            windows = windows.flatMap { window in
                guard window.end > span.start, window.start < span.end else {
                    return [window]
                }
                var split: [(start: Double, end: Double)] = []
                if window.start < span.start {
                    split.append((window.start, min(span.start, window.end)))
                }
                if window.end > span.end {
                    split.append((max(span.end, window.start), window.end))
                }
                return split
            }
        }
        return windows
    }

    private static func skippedMuteDuration(
        pieceStart: Double, upTo outputTime: Double, muteSpans: [(start: Double, end: Double)]
    ) -> Double {
        muteSpans.reduce(0.0) { total, span in
            let clampedStart = max(span.start, pieceStart)
            let clampedEnd = min(span.end, outputTime)
            return total + max(clampedEnd - clampedStart, 0)
        }
    }

    /// Opens the AAC mix writer plus its PCM render format.
    private static func openMixWriter(outputURL: URL, channels: Int) throws -> (AVAudioFile, AVAudioFormat) {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: 128_000,
        ]
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        guard
            let format = AVAudioFormat(
                standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels))
        else {
            throw OCError(code: .studioExportFailed, details: ["stage": "audio-format"])
        }
        do {
            return (try AVAudioFile(forWriting: outputURL, settings: settings), format)
        } catch {
            throw OCError(code: .studioExportFailed, details: ["stage": "audio-writer"])
        }
    }

    /// Writes one mixed chunk through the PCM render format.
    private static func writeChunk(
        file: AVAudioFile, format: AVAudioFormat, mixed: [(Float, Float)], frames: Int, mono: Bool
    ) throws {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            throw OCError(code: .studioExportFailed, details: ["stage": "audio-buffer"])
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        let channels = Int(format.channelCount)
        for channel in 0..<channels {
            guard let pointer = buffer.floatChannelData?[channel] else {
                continue
            }
            for frame in 0..<frames {
                let stereo = mixed[frame]
                pointer[frame] = mono ? (stereo.0 + stereo.1) / 2 : (channel == 0 ? stereo.0 : stereo.1)
            }
        }
        do {
            try file.write(from: buffer)
        } catch {
            throw OCError(code: .studioExportFailed, details: ["stage": "audio-write"])
        }
    }

    public static func isMuted(_ time: Double, spans: [(start: Double, end: Double)]) -> Bool {
        spans.contains { time >= $0.start && time < $0.end }
    }
}

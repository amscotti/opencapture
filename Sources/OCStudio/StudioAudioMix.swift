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
            for (index, name) in files.mic.enumerated() {
                let start = index < files.micStarts.count ? files.micStarts[index] : 0
                let end =
                    index + 1 < files.micStarts.count ? files.micStarts[index + 1] : Double.greatestFiniteMagnitude
                let ranges = place(pieceStart: start, pieceEnd: end, pieceOffset: start, segments: segments)
                if !ranges.isEmpty {
                    inputs.append(
                        Input(url: revision.sourceURL(name: name), track: .mic, ranges: ranges))
                }
            }
            if let system = files.system {
                let ranges = place(
                    pieceStart: files.systemStart, pieceEnd: Double.greatestFiniteMagnitude,
                    pieceOffset: files.systemStart, segments: segments)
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
        let muteSpans = revision.journal.events.compactMap { event -> (Double, Double)? in
            guard event.kind == .micMute else {
                return nil
            }
            return (event.outputTime, event.muteEnd ?? event.outputTime)
        }
        return AudioMixPlan(
            inputs: inputs,
            timelineDuration: StudioTimeMap.duration(segments: segments),
            mix: document.audio,
            muteSpans: muteSpans)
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
            let overlapStart = max(segment.sourceStart, pieceStart)
            let overlapEnd = min(segment.sourceEnd, pieceEnd)
            if overlapEnd > overlapStart {
                ranges.append(
                    AudioRange(
                        timelineStart: timeline + (overlapStart - segment.sourceStart),
                        sourceStart: overlapStart - pieceOffset,
                        duration: overlapEnd - overlapStart,
                        pieceOffset: pieceOffset))
            }
            timeline += segment.duration
        }
        return ranges
    }
}

/// One placed audio range: timeline start, file offset, and the
/// piece offset converting file time back to source time
/// (source = file + pieceOffset; mute spans are source-timed).
public struct AudioRange: Sendable, Equatable {
    public var timelineStart: Double
    public var sourceStart: Double
    public var duration: Double
    public var pieceOffset: Double

    public init(timelineStart: Double, sourceStart: Double, duration: Double, pieceOffset: Double = 0) {
        self.timelineStart = timelineStart
        self.sourceStart = sourceStart
        self.duration = duration
        self.pieceOffset = pieceOffset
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
            let mixed = try await mixChunk(plan: plan, start: cursor, frames: frames)
            try writeChunk(file: file, format: format, mixed: mixed, frames: frames, mono: plan.mix.mono)
            cursor += length
            progress?(min((cursor - start) / max(duration, 0.001), 1))
        }
    }

    /// Mixes one chunk to interleaved stereo float pairs.
    static func mixChunk(plan: AudioMixPlan, start: Double, frames: Int) async throws -> [(Float, Float)] {
        var mixed = Array(repeating: (Float(0), Float(0)), count: frames)
        for input in plan.inputs {
            let ranges = input.ranges.filter { range in
                range.timelineStart < start + Double(frames) / sampleRate
                    && range.timelineStart + range.duration > start
            }
            for range in ranges {
                try await accumulate(input: input, range: range, plan: plan, chunkStart: start, mixed: &mixed)
            }
        }
        return mixed
    }

    private static func accumulate(
        input: AudioMixPlan.Input, range: AudioRange, plan: AudioMixPlan, chunkStart: Double,
        mixed: inout [(Float, Float)]
    ) async throws {
        let chunkEnd = chunkStart + Double(mixed.count) / sampleRate
        let from = max(range.timelineStart, chunkStart)
        let until = min(range.timelineStart + range.duration, chunkEnd)
        guard until > from else {
            return
        }
        let fileOffset = range.sourceStart + (from - range.timelineStart)
        let seconds = until - from
        let samples = try await readPCM(url: input.url, at: fileOffset, seconds: seconds)
        let baseFrame = Int(((from - chunkStart) * sampleRate).rounded())
        for (index, sample) in samples.enumerated() {
            let frame = baseFrame + index
            guard frame >= 0, frame < mixed.count else {
                continue
            }
            let sourceTime = fileOffset + range.pieceOffset + Double(index) / sampleRate
            let gain = Float(
                StudioAudioGains.gain(
                    track: input.track, sourceTime: sourceTime, mix: plan.mix,
                    micMutedAtSourceTime: { time in isMuted(time, spans: plan.muteSpans) }))
            mixed[frame].0 += sample.0 * gain
            mixed[frame].1 += sample.1 * gain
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

    /// Reads interleaved stereo float samples from `url` at a file
    /// offset. Mono sources duplicate to both channels; layouts past
    /// stereo keep their first two channels.
    static func readPCM(url: URL, at offset: Double, seconds: Double) async throws
        -> [(Float, Float)]
    {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audio = tracks.first else {
            return []
        }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: max(offset, 0), preferredTimescale: 600),
            duration: CMTime(seconds: max(seconds, 0), preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(
            track: audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
            ])
        guard reader.canAdd(output) else {
            throw OCError(code: .studioExportFailed, details: ["stage": "audio-reader"])
        }
        reader.add(output)
        guard reader.startReading() else {
            throw OCError(code: .studioExportFailed, details: ["stage": "audio-start"])
        }
        return drainSamples(output: output, want: Int((seconds * sampleRate).rounded()))
    }

    /// Drains decoded float samples from the reader output.
    private static func drainSamples(output: AVAssetReaderTrackOutput, want: Int) -> [(Float, Float)] {
        var samples: [(Float, Float)] = []
        while samples.count < want, let buffer = output.copyNextSampleBuffer() {
            appendBuffer(buffer, want: want, samples: &samples)
        }
        return samples
    }

    /// Appends one decoded buffer as stereo pairs (mono duplicates,
    /// wider layouts keep their first two channels).
    private static func appendBuffer(
        _ buffer: CMSampleBuffer, want: Int, samples: inout [(Float, Float)]
    ) {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else {
            return
        }
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        guard
            CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
                == noErr,
            let bytes = pointer
        else {
            return
        }
        let format = CMSampleBufferGetFormatDescription(buffer)
        let stream = format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0) }
        let channels = Int(stream?.pointee.mChannelsPerFrame ?? 2)
        let floats = bytes.withMemoryRebound(to: Float.self, capacity: length / 4) { base in
            Array(UnsafeBufferPointer(start: base, count: length / 4))
        }
        appendFloats(floats, channels: channels, want: want, samples: &samples)
    }

    private static func appendFloats(
        _ floats: [Float], channels: Int, want: Int, samples: inout [(Float, Float)]
    ) {
        var index = 0
        if channels == 1 {
            while index < floats.count, samples.count < want {
                samples.append((floats[index], floats[index]))
                index += 1
            }
            return
        }
        while index + 1 < floats.count, samples.count < want {
            samples.append((floats[index], floats[index + 1]))
            index += channels
        }
    }
}

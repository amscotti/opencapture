import AVFoundation
import Foundation
import OCCore

/// One mix input track: ordered segment files on the output timeline,
/// read and converted to 48 kHz float in chunks. Reads are monotonic
/// (the mix cursor never seeks backwards), so converter state stays
/// valid across chunks.
final class TrackMixer {
    private final class OpenSegment {
        let file: AVAudioFile
        let startOutput: Double
        let duration: Double
        /// Mute holes inside this segment, in output seconds. The
        /// retained file contains no samples there (muted speech is
        /// never written), so output time advances while file frame
        /// position does not.
        let holes: [(start: Double, end: Double)]
        let target: AVAudioFormat
        var converter: AVAudioConverter?

        init(
            file: AVAudioFile, startOutput: Double, muteHoles: [(start: Double, end: Double)],
            target: AVAudioFormat
        ) {
            self.file = file
            self.startOutput = startOutput
            self.target = target
            let rawDuration = Double(file.length) / file.processingFormat.sampleRate
            var holes: [(start: Double, end: Double)] = []
            var total = 0.0
            for hole in muteHoles.sorted(by: { $0.start < $1.start }) {
                let start = max(hole.start, startOutput)
                guard start < startOutput + rawDuration + total else {
                    break
                }
                let end = min(hole.end, startOutput + rawDuration + total)
                guard end > start else {
                    continue
                }
                holes.append((start, end))
                total += end - start
            }
            self.holes = holes
            self.duration = rawDuration + total
            if file.processingFormat != target {
                converter = AVAudioConverter(from: file.processingFormat, to: target)
            }
        }

        /// File frame holding the sample for `outputTime`. Only holes
        /// that fully precede the (window-excluded) time are skipped;
        /// callers never ask for times inside a hole.
        func fileFrame(for outputTime: Double, rate: Double) -> Int {
            let skipped =
                holes
                .filter { $0.end <= outputTime }
                .reduce(0.0) { $0 + ($1.end - $1.start) }
            return Int(((outputTime - startOutput - skipped) * rate).rounded())
        }
    }

    private let files: [(url: URL, start: Double)]
    private let muteHoles: [(start: Double, end: Double)]
    private var open: [OpenSegment] = []

    init(
        files: [(url: URL, start: Double)], muteHoles: [(start: Double, end: Double)] = []
    ) {
        self.files = files
        self.muteHoles = muteHoles
    }

    /// Reads `frames` samples at output time `at` (48 kHz float,
    /// device channel layout). Zeros outside segment coverage and
    /// inside mute holes.
    func read(at outputTime: Double, frames: Int) throws -> [[Float]] {
        try ensureOpen()
        guard !open.isEmpty else {
            return []
        }
        let channels = Int(open[0].file.processingFormat.channelCount)
        var out = Array(repeating: Array(repeating: Float(0), count: frames), count: max(channels, 1))
        let chunkEnd = outputTime + Double(frames) / AudioSampleMath.mixSampleRate
        for index in open.indices {
            let segment = open[index]
            let segmentStart = segment.startOutput
            let segmentEnd = segmentStart + segment.duration
            let overlapStart = max(outputTime, segmentStart)
            let overlapEnd = min(chunkEnd, segmentEnd)
            guard overlapEnd > overlapStart else {
                continue
            }
            // Holes punch windows out of the overlap: each remaining
            // window maps linearly onto the file (frame position never
            // advances through a mute span).
            var windows = [(start: overlapStart, end: overlapEnd)]
            for hole in segment.holes {
                windows = windows.flatMap { window in
                    guard window.end > hole.start, window.start < hole.end else {
                        return [window]
                    }
                    var split: [(start: Double, end: Double)] = []
                    if window.start < hole.start {
                        split.append((window.start, min(hole.start, window.end)))
                    }
                    if window.end > hole.end {
                        split.append((max(hole.end, window.start), window.end))
                    }
                    return split
                }
            }
            for window in windows {
                let offset = Int(((window.start - outputTime) * AudioSampleMath.mixSampleRate).rounded())
                let converted = try readSegment(index: index, from: window.start, to: window.end)
                for channel in 0..<min(converted.count, out.count) {
                    for sample in 0..<converted[channel].count where offset + sample < frames {
                        out[channel][offset + sample] = converted[channel][sample]
                    }
                }
            }
        }
        return out
    }

    private func ensureOpen() throws {
        guard open.isEmpty else {
            return
        }
        for entry in files {
            guard
                let file = try? AVAudioFile(forReading: entry.url),
                let target = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: file.processingFormat.sampleRate,
                    channels: file.processingFormat.channelCount,
                    interleaved: false)
            else {
                continue
            }
            open.append(
                OpenSegment(file: file, startOutput: entry.start, muteHoles: muteHoles, target: target))
        }
    }

    private func readSegment(index: Int, from start: Double, to end: Double) throws -> [[Float]] {
        let segment = open[index]
        let file = segment.file
        let rate = file.processingFormat.sampleRate
        let fileStart = max(segment.fileFrame(for: start, rate: rate), 0)
        let fileFrames = max(Int(((end - start) * rate).rounded()), 1)
        file.framePosition = AVAudioFramePosition(max(fileStart, 0))
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(fileFrames))
        else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mix-read"])
        }
        try file.read(into: buffer, frameCount: AVAudioFrameCount(fileFrames))
        let planar = try planarize(buffer, segment: segment)
        let channels = channelsOf(planar, count: Int(planar.frameLength))
        // Convert to the 48 kHz mix rate when the device differs.
        if rate == AudioSampleMath.mixSampleRate {
            return channels
        }
        return channels.map {
            AudioSampleMath.resample($0, fromRate: rate, toRate: AudioSampleMath.mixSampleRate)
        }
    }

    /// Converts one read to planar float32 (guaranteeing
    /// `floatChannelData`), passing through when already planar.
    private func planarize(_ buffer: AVAudioPCMBuffer, segment: OpenSegment) throws -> AVAudioPCMBuffer {
        guard let converter = segment.converter else {
            return buffer
        }
        guard
            let out = AVAudioPCMBuffer(
                pcmFormat: segment.target, frameCapacity: buffer.frameCapacity)
        else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mix-planar"])
        }
        do {
            try converter.convert(to: out, from: buffer)
        } catch {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mix-convert"])
        }
        guard out.frameLength > 0 else {
            throw OCError(code: .recordingFinalizeFailed, details: ["stage": "mix-convert-empty"])
        }
        return out
    }

    private func channelsOf(_ buffer: AVAudioPCMBuffer, count: Int) -> [[Float]] {
        guard let data = buffer.floatChannelData else {
            return []
        }
        let channelCount = Int(buffer.format.channelCount)
        var out: [[Float]] = []
        for channel in 0..<channelCount {
            out.append(Array(UnsafeBufferPointer(start: data[channel], count: count)))
        }
        return out
    }
}

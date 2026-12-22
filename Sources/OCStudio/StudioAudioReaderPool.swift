import AVFoundation
import CoreMedia
import Foundation
import OCCore

private final class AudioReaderCursor {
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    var cursorFrame: Int64
    var residual: [(Float, Float)] = []
    var residualIndex = 0
    var ended = false

    init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, startFrame: Int64) {
        self.reader = reader
        self.output = output
        self.cursorFrame = startFrame
    }
}

/// Reuses an open sequential `AVAssetReader` per audio file across
/// contiguous chunks so AAC decode never pays open/seek overhead or
/// encoder-priming clicks every 10 seconds.
final class AudioReaderPool: @unchecked Sendable {
    private var cursors: [URL: AudioReaderCursor] = [:]
    private var tracklessURLs: Set<URL> = []

    deinit {
        cancelAll()
    }

    func cancelAll() {
        for cursor in cursors.values where cursor.reader.status == .reading {
            cursor.reader.cancelReading()
        }
        cursors.removeAll()
    }

    func readPCM(url: URL, at offset: Double, seconds: Double) async throws -> [(Float, Float)] {
        let want = max(Int((seconds * AudioMixer.sampleRate).rounded()), 0)
        guard want > 0, !tracklessURLs.contains(url) else {
            return []
        }
        let clampedOffset = max(offset, 0)
        let targetFrame = Int64((clampedOffset * AudioMixer.sampleRate).rounded())
        guard let cursor = try await activeCursor(for: url, at: clampedOffset, targetFrame: targetFrame) else {
            tracklessURLs.insert(url)
            return []
        }
        if cursor.cursorFrame < targetFrame {
            let gap = Int(targetFrame - cursor.cursorFrame)
            _ = drainSamples(cursor: cursor, want: gap)
        }
        return drainSamples(cursor: cursor, want: want)
    }

    private func activeCursor(for url: URL, at offset: Double, targetFrame: Int64) async throws -> AudioReaderCursor? {
        if let existing = cursors[url], !existing.ended {
            let delta = targetFrame - existing.cursorFrame
            if delta >= 0, delta <= Int64(AudioMixer.sampleRate) {
                return existing
            }
            existing.reader.cancelReading()
            cursors.removeValue(forKey: url)
        }
        guard let fresh = try await openCursor(url: url, offset: offset, startFrame: targetFrame) else {
            return nil
        }
        cursors[url] = fresh
        return fresh
    }

    private func openCursor(url: URL, offset: Double, startFrame: Int64) async throws -> AudioReaderCursor? {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audio = tracks.first else {
            return nil
        }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: offset, preferredTimescale: 600),
            duration: .positiveInfinity)
        let output = AVAssetReaderTrackOutput(
            track: audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: AudioMixer.sampleRate,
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
        return AudioReaderCursor(reader: reader, output: output, startFrame: startFrame)
    }

    private func drainSamples(cursor: AudioReaderCursor, want: Int) -> [(Float, Float)] {
        var samples: [(Float, Float)] = []
        samples.reserveCapacity(want)
        consumeResidual(cursor: cursor, want: want, into: &samples)
        while samples.count < want {
            guard let buffer = cursor.output.copyNextSampleBuffer() else {
                cursor.ended = true
                break
            }
            var decoded: [(Float, Float)] = []
            AudioMixer.appendBuffer(buffer, want: Int.max, samples: &decoded)
            let needed = want - samples.count
            if decoded.count <= needed {
                samples.append(contentsOf: decoded)
            } else {
                samples.append(contentsOf: decoded[0..<needed])
                cursor.residual = Array(decoded[needed...])
                cursor.residualIndex = 0
            }
        }
        cursor.cursorFrame += Int64(samples.count)
        return samples
    }

    private func consumeResidual(
        cursor: AudioReaderCursor, want: Int, into samples: inout [(Float, Float)]
    ) {
        guard cursor.residualIndex < cursor.residual.count else {
            return
        }
        let take = min(want, cursor.residual.count - cursor.residualIndex)
        samples.append(contentsOf: cursor.residual[cursor.residualIndex..<(cursor.residualIndex + take)])
        cursor.residualIndex += take
        if cursor.residualIndex >= cursor.residual.count {
            cursor.residual.removeAll(keepingCapacity: true)
            cursor.residualIndex = 0
        }
    }
}

extension AudioMixer {
    /// Reads interleaved stereo float samples from `url` at a file
    /// offset. Mono sources duplicate to both channels; layouts past
    /// stereo keep their first two channels.
    static func readPCM(url: URL, at offset: Double, seconds: Double) async throws
        -> [(Float, Float)]
    {
        try await AudioReaderPool().readPCM(url: url, at: offset, seconds: seconds)
    }

    /// Appends one decoded buffer as stereo pairs (mono duplicates,
    /// wider layouts keep their first two channels).
    static func appendBuffer(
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

import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OCCore

/// H.264/HEVC MP4 capability validation and file writing (REC-02).
///
/// The capability matrix uses actual writer/encoder validation — never
/// assumed universal limits. Dimension normalization (even sizes,
/// minimum extents) is explicit and reported, including odd and very
/// small selections.
public enum VideoCapability {
    /// Minimum encodable extent in pixels. Below this, sources pad
    /// up; nothing is silently refused for being small.
    public static let minimumExtent = 16
    /// Maximum validated extent (4K UHD long edge). Larger sources
    /// downscale to the quality preset's cap before this check.
    public static let maximumExtent = 3840

    /// Normalized dimensions plus whether padding was applied.
    public struct NormalizedSize: Sendable, Equatable {
        public let width: Int
        public let height: Int
        /// True when the source was padded (odd or tiny extents).
        public let padded: Bool

        public init(width: Int, height: Int, padded: Bool) {
            self.width = width
            self.height = height
            self.padded = padded
        }
    }

    /// Rounds extents up to even values and enforces the minimum.
    /// Pure and deterministic; the writer pads the source to match.
    public static func normalize(width: Int, height: Int) -> NormalizedSize {
        let evenWidth = width + (width % 2 == 0 ? 0 : 1)
        let evenHeight = height + (height % 2 == 0 ? 0 : 1)
        let clampedWidth = max(evenWidth, minimumExtent)
        let clampedHeight = max(evenHeight, minimumExtent)
        return NormalizedSize(
            width: clampedWidth, height: clampedHeight,
            padded: clampedWidth != width || clampedHeight != height)
    }

    /// One supported configuration row. `reason` is nil when the
    /// writer and encoder both accept the configuration.
    public struct Verdict: Sendable, Equatable {
        public let supported: Bool
        public let reason: String?

        public init(supported: Bool, reason: String? = nil) {
            self.supported = supported
            self.reason = reason
        }
    }

    private static let verdictCache = VerdictCache()

    /// Validates one configuration against the real writer by running
    /// a two-frame probe encode to a temp file with the exact output
    /// settings. Results cache per configuration; call once per
    /// configuration, not per frame.
    public static func validate(
        width: Int, height: Int, frameRate: RecordingFrameRate, codec: RecordingVideoCodec
    ) async -> Verdict {
        let size = normalize(width: width, height: height)
        if size.width > maximumExtent || size.height > maximumExtent {
            return Verdict(supported: false, reason: "exceeds-4k-uhd")
        }
        let key = "\(size.width)x\(size.height)@\(frameRate.rawValue)/\(codec.rawValue)"
        if let cached = verdictCache.get(key) {
            return cached
        }
        let verdict = await runProbe(
            width: size.width, height: size.height, frameRate: frameRate, codec: codec)
        verdictCache.set(key, verdict)
        return verdict
    }

    private static func runProbe(
        width: Int, height: Int, frameRate: RecordingFrameRate, codec: RecordingVideoCodec
    ) async -> Verdict {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "oc-probe-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = MP4FileWriter()
        do {
            try writer.start(
                url: url, width: width, height: height, frameRate: frameRate, codec: codec)
        } catch {
            return Verdict(supported: false, reason: "writer-rejected")
        }
        guard
            let first = ProbeFrames.solid(width: width, height: height, value: 128),
            let second = ProbeFrames.solid(width: width, height: height, value: 64)
        else {
            writer.cancel()
            return Verdict(supported: false, reason: "probe-buffer")
        }
        writer.append(first, at: CMTime(value: 0, timescale: 600))
        writer.append(
            second,
            at: CMTime(value: Int64(600 / frameRate.rawValue), timescale: 600))
        do {
            _ = try await writer.finish()
        } catch {
            return Verdict(supported: false, reason: "encoder-rejected")
        }
        if writer.hasFailed {
            return Verdict(supported: false, reason: "encoder-rejected")
        }
        return Verdict(supported: true)
    }

}

/// Thread-safe probe-verdict cache (one entry per configuration).
private final class VerdictCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: VideoCapability.Verdict] = [:]

    func get(_ key: String) -> VideoCapability.Verdict? {
        lock.withLock { entries[key] }
    }

    func set(_ key: String, _ verdict: VideoCapability.Verdict) {
        lock.withLock { entries[key] = verdict }
    }
}

/// Solid-color probe buffers for validation encodes.
private enum ProbeFrames {
    static func solid(width: Int, height: Int, value: UInt8) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, nil, &buffer)
        guard status == kCVReturnSuccess, let buffer else {
            return nil
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            return nil
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<height {
            let ptr = base.advanced(by: row * bytesPerRow).assumingMemoryBound(to: UInt8.self)
            for column in 0..<width {
                ptr[column * 4] = value
                ptr[column * 4 + 1] = value
                ptr[column * 4 + 2] = value
                ptr[column * 4 + 3] = 255
            }
        }
        return buffer
    }
}

/// H.264/HEVC MP4 file writer over `AVAssetWriter`. One video track;
/// audio tracks use `AudioTrackWriter`. All writer state lives on a
/// private serial queue; the public surface is safe to call from any
/// thread but individual calls must be externally serialized per
/// track (the recording service owns that ordering).
public final class MP4FileWriter: @unchecked Sendable {
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var sessionStarted = false
    private var appendFailed = false
    private let lock = NSLock()

    public init() {}

    /// Video output settings for one configuration. Bitrate follows
    /// pixels × frame rate × 0.12 bits/pixel (≈7.5 Mbps at 1080p30).
    public static func videoSettings(
        width: Int, height: Int, frameRate: RecordingFrameRate, codec: RecordingVideoCodec
    ) -> [String: Any] {
        let pixels = Double(width * height)
        let bitrate = Int(pixels * Double(frameRate.rawValue) * 0.12)
        let codecKey: AVVideoCodecType = codec == .hevc ? .hevc : .h264
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(bitrate, 100_000),
            AVVideoExpectedSourceFrameRateKey: frameRate.rawValue,
            AVVideoMaxKeyFrameIntervalKey: frameRate.rawValue * 2,
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        return [
            AVVideoCodecKey: codecKey,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ]
    }

    /// Starts writing to `url`. The file must not exist; the writer
    /// creates it. Throws `recordingUnsupportedConfig` when the real
    /// writer rejects the settings.
    public func start(
        url: URL, width: Int, height: Int, frameRate: RecordingFrameRate, codec: RecordingVideoCodec,
        optimizeForNetworkUse: Bool = true
    ) throws {
        let settings = Self.videoSettings(width: width, height: height, frameRate: frameRate, codec: codec)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = optimizeForNetworkUse
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw OCError(
                code: .recordingUnsupportedConfig,
                details: [
                    "width": String(width), "height": String(height), "codec": codec.rawValue,
                ])
        }
        writer.add(input)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.startWriting() else {
            throw OCError(
                code: .recordingFailed, recovery: .retry,
                details: ["stage": "writer-start", "underlying": writer.errorSummary])
        }
        lock.withLock {
            self.writer = writer
            self.videoInput = input
            self.adaptor = adaptor
            self.sessionStarted = false
            self.appendFailed = false
        }
    }

    /// Appends one frame at an output-mapped presentation time. The
    /// first append starts the session at that time. Returns false
    /// when the input is not ready (the caller counts backpressure);
    /// records a terminal failure when the writer itself fails.
    @discardableResult
    public func append(_ pixelBuffer: CVPixelBuffer, at presentationTime: CMTime) -> Bool {
        lock.withLock {
            guard let writer, let input = videoInput, let adaptor, !appendFailed else {
                return false
            }
            if !sessionStarted {
                writer.startSession(atSourceTime: presentationTime)
                sessionStarted = true
            }
            guard input.isReadyForMoreMediaData else {
                return false
            }
            if !adaptor.append(pixelBuffer, withPresentationTime: presentationTime) {
                appendFailed = true
                return false
            }
            return true
        }
    }

    /// True after a terminal writer failure (inspect `writerError`).
    public var hasFailed: Bool {
        lock.withLock { appendFailed }
    }

    /// Finishes writing and returns the final file URL. Throws
    /// `recordingFinalizeFailed` when the writer reports an error.
    public func finish() async throws -> URL {
        let state: (writer: AVAssetWriter?, input: AVAssetWriterInput?) = lock.withLock {
            (self.writer, self.videoInput)
        }
        guard let writer = state.writer else {
            throw OCError(code: .internalInvariant, details: ["stage": "finish-without-start"])
        }
        let outputURL = writer.outputURL
        state.input?.markAsFinished()
        await writer.finishWriting()
        if writer.status == .failed {
            throw OCError(
                code: .recordingFinalizeFailed,
                details: ["underlying": writer.errorSummary])
        }
        return outputURL
    }

    /// Cancels writing and removes the partial file. Never throws.
    public func cancel() {
        let writer: AVAssetWriter? = lock.withLock {
            let writer = self.writer
            self.writer = nil
            self.videoInput = nil
            self.adaptor = nil
            return writer
        }
        writer?.cancelWriting()
        if let url = writer?.outputURL {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// AAC audio track writer (`.m4a`) for retained mic/system sources.
/// Mono sources write one channel; stereo sources write two, with the
/// channel layout preserved (both USB-interface channels survive).
public final class AudioTrackWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var writer: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var appendFailed = false

    public init() {}

    public static func audioSettings(sampleRate: Double, channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: 128_000 * max(channels, 1),
        ]
    }

    public func start(url: URL, sampleRate: Double, channels: Int) throws {
        let settings = Self.audioSettings(sampleRate: sampleRate, channels: channels)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw OCError(
                code: .recordingUnsupportedConfig,
                details: [
                    "sampleRate": String(Int(sampleRate)), "channels": String(channels),
                ])
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw OCError(code: .recordingFailed, recovery: .retry, details: ["stage": "audio-start"])
        }
        lock.withLock {
            self.writer = writer
            self.audioInput = input
            self.sessionStarted = false
            self.appendFailed = false
        }
    }

    /// Appends one audio sample buffer at output-mapped time. The
    /// caller performs sample-rate/channel conversion before this
    /// point; the writer records exactly what it receives.
    @discardableResult
    public func append(_ sampleBuffer: CMSampleBuffer) -> Bool {
        lock.withLock {
            guard let writer, let input = audioInput, !appendFailed else {
                return false
            }
            if !sessionStarted {
                writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                sessionStarted = true
            }
            guard input.isReadyForMoreMediaData else {
                return false
            }
            if !input.append(sampleBuffer) {
                appendFailed = true
                return false
            }
            return true
        }
    }

    public var hasFailed: Bool {
        lock.withLock { appendFailed }
    }

    public func finish() async throws {
        let writer: AVAssetWriter? = lock.withLock { self.writer }
        guard let writer else {
            throw OCError(code: .internalInvariant, details: ["stage": "audio-finish-without-start"])
        }
        audioInput?.markAsFinished()
        await writer.finishWriting()
        if writer.status == .failed {
            throw OCError(code: .recordingFinalizeFailed, details: ["track": "audio"])
        }
    }

    public func cancel() {
        let writer: AVAssetWriter? = lock.withLock {
            let writer = self.writer
            self.writer = nil
            self.audioInput = nil
            return writer
        }
        writer?.cancelWriting()
        if let url = writer?.outputURL {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

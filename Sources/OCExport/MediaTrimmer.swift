import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import OCCore

/// Movie and GIF import trimming (REC-14). MP4-family trims run
/// through `AVAssetExportSession` (passthrough when the container
/// allows it, highest-quality re-encode otherwise); GIF trims decode
/// frames with ImageIO timing and re-encode the kept range. Ranges
/// outside the media duration fail cleanly; progress reports 0–1 and
/// cancel releases the partial file.
public enum MediaTrimmer {
    /// Trims a movie file to `[start, end]` seconds. The source is
    /// never modified; output goes to `destination` (must not exist).
    public static func trimMovie(
        source: URL, destination: URL, start: Double, end: Double,
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0, start >= 0, end > start, start < duration else {
            throw OCError(
                code: .trimFailed,
                details: ["reason": "range", "duration": String(format: "%.3f", duration)])
        }
        let clampedEnd = min(end, duration)
        let range = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: clampedEnd - start, preferredTimescale: 600))
        if await isPresetCompatible(AVAssetExportPresetPassthrough, asset: asset, fileType: .mp4),
            let passthrough = AVAssetExportSession(
                asset: asset, presetName: AVAssetExportPresetPassthrough)
        {
            passthrough.outputURL = destination
            passthrough.outputFileType = .mp4
            passthrough.timeRange = range
            do {
                try await runExport(session: passthrough, progress: progress, isCancelled: isCancelled)
                return
            } catch let error as OCError where error.code == .recordingCancelled {
                throw error
            } catch {
                if isCancelled?() == true {
                    throw OCError(code: .recordingCancelled, details: ["stage": "trim"])
                }
                try? FileManager.default.removeItem(at: destination)
            }
        }
        guard
            let session = AVAssetExportSession(
                asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else {
            throw OCError(code: .trimFailed, details: ["reason": "no-export-session"])
        }
        session.outputURL = destination
        session.outputFileType = .mp4
        session.timeRange = range
        try await runExport(session: session, progress: progress, isCancelled: isCancelled)
    }

    private static func isPresetCompatible(
        _ preset: String, asset: AVAsset, fileType: AVFileType
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            AVAssetExportSession.determineCompatibility(
                ofExportPreset: preset, with: asset, outputFileType: fileType
            ) { compatible in
                continuation.resume(returning: compatible)
            }
        }
    }

    private static func runExport(
        session: AVAssetExportSession,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        let boxed = ExportSessionBox(session: session)
        let poll = PollTaskBox()
        defer { poll.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            boxed.session.exportAsynchronously {
                poll.cancel()
                handleExportCompletion(
                    session: boxed.session, progress: progress, continuation: continuation)
            }
            startExportPoll(poll, session: boxed, progress: progress, isCancelled: isCancelled)
        }
    }

    private static func startExportPoll(
        _ poll: PollTaskBox,
        session boxed: ExportSessionBox,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) {
        poll.start {
            while !Task.isCancelled {
                let status = boxed.session.status
                if status == .completed || status == .cancelled || status == .failed {
                    return
                }
                if status == .exporting || status == .waiting {
                    progress?(Double(boxed.session.progress))
                }
                if isCancelled?() == true {
                    boxed.session.cancelExport()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private static func handleExportCompletion(
        session: AVAssetExportSession,
        progress: (@Sendable (Double) -> Void)?,
        continuation: CheckedContinuation<Void, Error>
    ) {
        switch session.status {
        case .completed:
            progress?(1)
            continuation.resume()
        case .cancelled:
            if let url = session.outputURL {
                try? FileManager.default.removeItem(at: url)
            }
            continuation.resume(
                throwing: OCError(code: .recordingCancelled, details: ["stage": "trim"]))
        case .failed, .unknown:
            if let url = session.outputURL {
                try? FileManager.default.removeItem(at: url)
            }
            let code = (session.error as NSError?)?.code ?? 0
            continuation.resume(
                throwing: OCError(
                    code: .trimFailed, recovery: .retry, details: ["code": String(code)]))
        case .exporting, .waiting:
            continuation.resume(
                throwing: OCError(code: .internalInvariant, details: ["stage": "trim-state"]))
        @unknown default:
            continuation.resume(
                throwing: OCError(code: .internalInvariant, details: ["stage": "trim-unknown"]))
        }
    }

    /// Trims a GIF to `[start, end]` seconds, preserving per-frame
    /// timing and the loop count. Frame selection is by presentation
    /// interval overlap: a frame survives when any part of it falls
    /// inside the range.
    public static func trimGIF(
        source: URL, destination: URL, start: Double, end: Double,
        progress: (@Sendable (Double) -> Void)? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) async throws {
        let decoded = try GIFDecoder.decode(url: source)
        let duration = decoded.duration
        guard duration > 0, start >= 0, end > start, start < duration else {
            throw OCError(
                code: .trimFailed,
                details: ["reason": "range", "duration": String(format: "%.3f", duration)])
        }
        let clampedEnd = min(end, duration)
        // Presentation intervals in source time.
        var kept: [(image: CGImage, delay: Double)] = []
        var cursor = 0.0
        for frame in decoded.frames {
            let frameEnd = cursor + frame.delay
            if frameEnd > start, cursor < clampedEnd {
                kept.append((frame.image, frame.delay))
            }
            cursor = frameEnd
        }
        guard !kept.isEmpty else {
            throw OCError(code: .trimFailed, details: ["reason": "no-frames-in-range"])
        }
        let session = try GIFEncodeSession(url: destination, loopCount: decoded.loopCount)
        do {
            for (index, frame) in kept.enumerated() {
                if isCancelled?() == true {
                    session.cancel()
                    throw OCError(code: .recordingCancelled, details: ["stage": "trim"])
                }
                try session.append(frame.image, delay: frame.delay)
                progress?(Double(index + 1) / Double(kept.count))
            }
            try session.finish()
        } catch {
            session.cancel()
            throw error
        }
    }
}

/// Sendable box for export-session polling (see `runExport`).
private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession

    init(session: AVAssetExportSession) {
        self.session = session
    }
}

/// Manages the lifecycle of the export polling task across callback boundaries.
private final class PollTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var cancelled = false

    func start(_ work: @escaping @Sendable () async -> Void) {
        lock.withLock {
            guard !cancelled else { return }
            task = Task { await work() }
        }
    }

    func cancel() {
        let pending: Task<Void, Never>? = lock.withLock {
            cancelled = true
            let current = task
            task = nil
            return current
        }
        pending?.cancel()
    }
}

/// A prepared movie for overlay/history/drag consumers: the file URL
/// plus measured facts. Movies are file-backed (never in-memory
/// blobs), so preparation stages or references a file on disk.
public struct PreparedMovie: Sendable, Equatable {
    public let fileURL: URL
    public let filename: String
    public let info: MovieInfo

    public init(fileURL: URL, filename: String, info: MovieInfo) {
        self.fileURL = fileURL
        self.filename = filename
        self.info = info
    }
}

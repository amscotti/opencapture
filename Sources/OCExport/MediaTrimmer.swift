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
        guard
            let session = AVAssetExportSession(
                asset: asset,
                presetName: AVAssetExportPresetPassthrough)
                ?? AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else {
            throw OCError(code: .trimFailed, details: ["reason": "no-export-session"])
        }
        session.outputURL = destination
        session.outputFileType = .mp4
        session.timeRange = range
        try await runExport(session: session, progress: progress, isCancelled: isCancelled)
    }

    private static func runExport(
        session: AVAssetExportSession,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        // Progress/cancel polling runs in a task loop: Timer-based
        // polling would need a runloop on the calling thread. The
        // box carries the non-Sendable session across the boundary;
        // all access stays on this task plus the session's own queue.
        let boxed = ExportSessionBox(session: session)
        let poll = Task {
            while boxed.session.status == .exporting || boxed.session.status == .waiting {
                progress?(Double(boxed.session.progress))
                if isCancelled?() == true {
                    boxed.session.cancelExport()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { poll.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            boxed.session.exportAsynchronously {
                switch boxed.session.status {
                case .completed:
                    progress?(1)
                    continuation.resume()
                case .cancelled:
                    if let url = boxed.session.outputURL {
                        try? FileManager.default.removeItem(at: url)
                    }
                    continuation.resume(
                        throwing: OCError(code: .recordingCancelled, details: ["stage": "trim"]))
                case .failed, .unknown:
                    if let url = boxed.session.outputURL {
                        try? FileManager.default.removeItem(at: url)
                    }
                    let code = (boxed.session.error as NSError?)?.code ?? 0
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

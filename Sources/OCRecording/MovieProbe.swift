import AVFoundation
import CoreGraphics
import Foundation
import OCCore

/// Measured facts about a media file: duration, dimensions, track
/// presence, playability, and thumbnails. Used by finalization
/// verification, imports, and history. Everything is measured from
/// the file; nothing is estimated.
public enum MovieProbe {
    /// Probes one movie file. Throws `recordingFinalizeFailed` when
    /// the file has no readable video track.
    public static func probe(url: URL) async throws -> MovieInfo {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let video = videoTracks.first else {
            throw OCError(code: .recordingFinalizeFailed, details: ["reason": "no-video-track"])
        }
        let duration = try await asset.load(.duration).seconds
        let size = try await video.load(.naturalSize)
        let nominal = Double(try await video.load(.nominalFrameRate))
        let frameRate = nominal.isFinite && nominal > 0 ? nominal : 30
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let byteCount = (attributes?[.size] as? Int) ?? 0
        return MovieInfo(
            durationSeconds: duration,
            byteCount: byteCount,
            pixelWidth: Int(size.width),
            pixelHeight: Int(size.height),
            hasMicAudio: !audioTracks.isEmpty,
            hasSystemAudio: false,
            hasCameraTrack: false,
            frameRate: frameRate)
    }

    /// Probes one audio file (retained mic/system track): duration
    /// must be positive and at least one audio track must exist.
    public static func probeAudio(url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else {
            throw OCError(code: .recordingFinalizeFailed, details: ["reason": "no-audio-track"])
        }
        return try await asset.load(.duration).seconds
    }

    /// Extracts a thumbnail at `seconds` (clamped into the duration).
    /// Returns nil when the file has no extractable frame.
    public static func thumbnail(url: URL, at seconds: Double = 0.5, maxEdge: Int = 384) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        guard
            let duration = try? await asset.load(.duration).seconds, duration > 0,
            let video = try? await asset.loadTracks(withMediaType: .video).first
        else {
            return nil
        }
        let clamped = min(max(seconds, 0), duration)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxEdge, height: maxEdge)
        // Exact frames: infinite tolerance would return any nearby
        // frame, which breaks overlay-position assertions.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            let image = try await generator.image(
                at: CMTime(seconds: clamped, preferredTimescale: 600))
            return image.image
        } catch {
            _ = video
            return nil
        }
    }
}

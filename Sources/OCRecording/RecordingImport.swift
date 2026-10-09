import CoreGraphics
import Foundation
import OCCore
import OCExport

/// Validated recording import (REC-14): an MP4-family movie or GIF
/// from Finder or the clipboard, probed playable with measured facts
/// before it enters history or the trim sheet. Imported flattened
/// media exposes only its existing tracks: trimming, backgrounds,
/// and manual zoom work, while cursor removal, camera moves, and
/// separate-audio controls stay disabled with an explanation.
public struct ImportedMedia: Sendable {
    public enum Kind: Sendable {
        case movie
        case gif
    }

    public let url: URL
    public let kind: Kind
    public let info: MovieInfo
    public let thumbnail: CGImage?

    public init(url: URL, kind: Kind, info: MovieInfo, thumbnail: CGImage?) {
        self.url = url
        self.kind = kind
        self.info = info
        self.thumbnail = thumbnail
    }
}

public enum RecordingImport {
    /// Validates one file for import. Throws `trimFailed` when the
    /// file is unreadable, empty, or of an unsupported type.
    public static func validate(url: URL) async throws -> ImportedMedia {
        let ext = url.pathExtension.lowercased()
        if ext == "gif" {
            return try await validateGIF(url: url)
        }
        guard SupportedMediaTypes.isMovieFile(url) else {
            throw OCError(code: .trimFailed, details: ["reason": "unsupported-type", "ext": ext])
        }
        let info = try await MovieProbe.probe(url: url)
        guard info.durationSeconds > 0, info.pixelWidth > 0, info.pixelHeight > 0 else {
            throw OCError(code: .trimFailed, details: ["reason": "empty-media"])
        }
        let thumbnail = await MovieProbe.thumbnail(url: url)
        return ImportedMedia(url: url, kind: .movie, info: info, thumbnail: thumbnail)
    }

    private static func validateGIF(url: URL) async throws -> ImportedMedia {
        let decoded: GIFDecoder.DecodedGIF
        do {
            decoded = try GIFDecoder.decode(url: url)
        } catch {
            throw OCError(code: .trimFailed, details: ["reason": "gif-decode"])
        }
        guard decoded.duration > 0, !decoded.frames.isEmpty else {
            throw OCError(code: .trimFailed, details: ["reason": "empty-media"])
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let info = MovieInfo(
            durationSeconds: decoded.duration, byteCount: bytes,
            pixelWidth: decoded.width, pixelHeight: decoded.height)
        return ImportedMedia(
            url: url, kind: .gif, info: info, thumbnail: decoded.frames.first?.image)
    }

    /// Copies an import into staging for trimming. The source file is
    /// never modified; trim output goes to a fresh URL.
    public static func stageForTrim(source: URL, stagingRoot: URL) throws -> URL {
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let staged = stagingRoot.appendingPathComponent(
            "\(UUID().uuidString).\(source.pathExtension.lowercased())")
        do {
            try FileManager.default.copyItem(at: source, to: staged)
            return staged
        } catch {
            throw OCError(
                code: .trimFailed, recovery: .retry,
                details: ["reason": "stage", "underlying": String(describing: error)])
        }
    }
}

import CoreGraphics
import Foundation
import OCCore
import OCSettings

/// Flattened output ready for every consumer: clipboard bytes, file
/// URLs, drag payloads, and the overlay info line all derive from one
/// preparation so they can never disagree.
public struct PreparedImage: Sendable, Equatable {
    public let encoded: EncodedImage
    public let filename: String
    /// Staged file lease. Present when a file representation was
    /// requested (save, copy-file, drag-out).
    public let staged: StagedFile?
    /// Live pixel dimensions of the prepared image.
    public var pixelSize: CGSize {
        CGSize(width: encoded.pixelWidth, height: encoded.pixelHeight)
    }

    public init(encoded: EncodedImage, filename: String, staged: StagedFile? = nil) {
        self.encoded = encoded
        self.filename = filename
        self.staged = staged
    }
}

/// The export pipeline: encode once, then stage/commit through the
/// shared FileStore policy. A failed commit leaves any previous
/// destination file intact and releases the lease.
public struct ExportPipeline: Sendable {
    private let files: any FileStore

    public init(files: any FileStore) {
        self.files = files
    }

    /// Encodes `image` and stages a file representation for save,
    /// copy-file, or drag-out flows.
    public func prepareFile(
        image: CGImage, filename: String, format: ExportImageFormat, quality: Double
    ) async throws -> PreparedImage {
        let encoded = try ImageEncoder.encode(image, format: format, quality: quality)
        return try await stageImage(encoded: encoded, filename: filename)
    }

    /// Stages an already prepared image without re-encoding it. A later
    /// preference change cannot change a retained card's format or bytes.
    public func stageImage(encoded: EncodedImage, filename: String) async throws -> PreparedImage {
        do {
            let staged = try await files.stage(filename: filename, data: encoded.data)
            return PreparedImage(encoded: encoded, filename: filename, staged: staged)
        } catch let ocError as OCError {
            throw ocError
        } catch {
            throw OCError(code: .outputFailed, recovery: .retry, details: ["underlying": String(describing: error)])
        }
    }

    /// Encodes `image` for clipboard flows (no file lease needed).
    public func prepareClipboardBytes(image: CGImage) throws -> EncodedImage {
        try ImageEncoder.encode(image, format: .png, quality: 1)
    }

    /// Stages a flattened movie/GIF file under a commit lease. The
    /// poster is display metadata only (card, dimensions); the lease
    /// carries the movie bytes, so save/commit/discard reuse the
    /// image path without ever loading the movie into memory.
    public func prepareMovieFile(
        sourceURL: URL, filename: String, poster: EncodedImage
    ) async throws -> PreparedImage {
        do {
            let staged = try await files.stageFile(filename: filename, at: sourceURL)
            return PreparedImage(encoded: poster, filename: filename, staged: staged)
        } catch let ocError as OCError {
            throw ocError
        } catch {
            throw OCError(code: .outputFailed, recovery: .retry, details: ["underlying": String(describing: error)])
        }
    }

    /// Commits a staged file to its final destination.
    public func commit(_ prepared: PreparedImage, to destination: URL) async throws {
        guard let staged = prepared.staged else {
            throw OCError(code: .internalInvariant, details: ["stage": "commit-without-staged"])
        }
        try await files.commit(staged, to: destination)
    }

    /// Releases a staged file without publishing it. Never throws.
    public func discard(_ prepared: PreparedImage) async {
        if let staged = prepared.staged {
            await files.cancel(staged)
        }
    }
}

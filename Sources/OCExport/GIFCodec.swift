import CoreGraphics
import Foundation
import ImageIO
import OCCore
import UniformTypeIdentifiers

/// GIF encoding over ImageIO (REC-03, ADR-0008): the approved ImageIO
/// path — no custom quantizer dependency. Frames stream to a file
/// destination (bounded memory regardless of clip length); the caller
/// samples frames per `GIFQualityMap` and reports progress against
/// expected frames when known (re-encode) or frames written when live.
///
/// Documented limitations: 256 colors per frame (ImageIO palette),
/// 1-bit alpha (flattened against black), per-frame delays clamped to
/// a 20ms floor (players ignore shorter delays), loop count 0 means
/// infinite looping.
public enum GIFEncoder {
    /// GIF file properties for `loopCount` (0 = loop forever).
    public static func fileProperties(loopCount: Int) -> [CFString: Any] {
        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]]
    }

    /// Per-frame properties preserving presentation timing. `delay` is
    /// seconds; values under 20ms clamp to 20ms (player floor).
    public static func frameProperties(delay: Double) -> [CFString: Any] {
        let clamped = max(delay, 0.02)
        return [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: clamped]]
    }

    /// Scales one frame to the quality-mapped output size. Nil means
    /// the caller keeps the source size (scale ≥ 1).
    public static func scaled(_ image: CGImage, scale: Double) -> CGImage? {
        guard scale < 1 else {
            return image
        }
        let width = max(Int((Double(image.width) * scale).rounded()), 1)
        let height = max(Int((Double(image.height) * scale).rounded()), 1)
        guard
            let space = image.colorSpace,
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

/// One streaming GIF encode session. Frames append incrementally to a
/// file destination; `finish` finalizes and `cancel` releases the
/// partial file. Not thread-safe: the owner serializes calls.
public final class GIFEncodeSession: @unchecked Sendable {
    private let url: URL
    private var destination: CGImageDestination?
    private var framesWritten = 0
    private var finished = false
    private let lock = NSLock()

    /// Starts a session writing to `url` (must not exist).
    public init(url: URL, loopCount: Int = 0) throws {
        self.url = url
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.gif.identifier as CFString, 0, nil)
        else {
            throw OCError(code: .encodeFailed, recovery: .retry, details: ["format": "gif"])
        }
        CGImageDestinationSetProperties(destination, GIFEncoder.fileProperties(loopCount: loopCount) as CFDictionary)
        self.destination = destination
    }

    /// Appends one frame with its presentation delay in seconds.
    public func append(_ image: CGImage, delay: Double) throws {
        try lock.withLock {
            guard let destination, !finished else {
                throw OCError(code: .internalInvariant, details: ["stage": "gif-append-after-finish"])
            }
            CGImageDestinationAddImage(destination, image, GIFEncoder.frameProperties(delay: delay) as CFDictionary)
            framesWritten += 1
        }
    }

    public var frameCount: Int {
        lock.withLock { framesWritten }
    }

    /// Finalizes the file. Throws `encodeFailed` when ImageIO refuses.
    public func finish() throws {
        try lock.withLock {
            guard let destination, !finished else {
                throw OCError(code: .internalInvariant, details: ["stage": "gif-finish-twice"])
            }
            finished = true
            guard CGImageDestinationFinalize(destination) else {
                self.destination = nil
                throw OCError(code: .encodeFailed, recovery: .retry, details: ["format": "gif"])
            }
            self.destination = nil
        }
    }

    /// Releases the partial file without finalizing. Never throws.
    public func cancel() {
        lock.withLock {
            finished = true
            destination = nil
        }
        try? FileManager.default.removeItem(at: url)
    }
}

/// GIF decoding over ImageIO (never an assumption that AVAsset reads
/// GIF as a movie): canvas size, per-frame images, per-frame delays,
/// and the loop count.
public enum GIFDecoder {
    public struct DecodedFrame: Sendable {
        public let image: CGImage
        /// Presentation delay in seconds.
        public let delay: Double
    }

    public struct DecodedGIF: Sendable {
        public let width: Int
        public let height: Int
        public let loopCount: Int
        public let frames: [DecodedFrame]

        /// Total duration in seconds (sum of frame delays).
        public var duration: Double {
            frames.reduce(0) { $0 + $1.delay }
        }
    }

    public static func decode(url: URL) throws -> DecodedGIF {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-open"])
        }
        return try decode(source: source)
    }

    public static func decode(data: Data) throws -> DecodedGIF {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-open"])
        }
        return try decode(source: source)
    }

    private static func decode(source: CGImageSource) throws -> DecodedGIF {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else {
            throw OCError(code: .encodeFailed, details: ["stage": "gif-empty"])
        }
        // Loop count lives in the file-level properties, not frame 0.
        let fileProps = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gifDict = fileProps?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let loopCount = gifDict?[kCGImagePropertyGIFLoopCount] as? Int ?? 0
        var frames: [GIFDecoder.DecodedFrame] = []
        frames.reserveCapacity(count)
        var width = 0
        var height = 0
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                throw OCError(code: .encodeFailed, details: ["stage": "gif-frame", "index": String(index)])
            }
            width = max(width, image.width)
            height = max(height, image.height)
            let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let frameGIF = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay =
                frameGIF?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                ?? frameGIF?[kCGImagePropertyGIFDelayTime] as? Double
                ?? 0.1
            frames.append(GIFDecoder.DecodedFrame(image: image, delay: delay))
        }
        return DecodedGIF(width: width, height: height, loopCount: loopCount, frames: frames)
    }
}

import CoreGraphics
import Foundation
import ImageIO
import OCCore

/// Bounded image decoding and metadata-stripping PNG normalization shared
/// across the editor, Studio, and `opencapture-mcp`.
public enum GuardedImageLoader {
    /// Maximum encoded file size read into memory (64 MiB).
    public static let defaultMaxEncodedBytes = 64 * 1_024 * 1_024
    /// Maximum single edge length accepted for decoded overlay/background images.
    public static let defaultMaxDimension = 8_192
    /// Maximum decoded pixel count (32 MP, ~128 MB RGBA8).
    public static let defaultMaxPixelCount = 33_554_432

    public struct DecodedImageAsset: Sendable {
        public let image: CGImage
        public let pngData: Data

        public init(image: CGImage, pngData: Data) {
            self.image = image
            self.pngData = pngData
        }
    }

    /// Reads and decodes a still image from `url`, checking encoded byte
    /// size before loading bytes and image dimensions before pixel decode.
    public static func loadImage(
        from url: URL,
        maxEncodedBytes: Int = defaultMaxEncodedBytes,
        maxDimension: Int = defaultMaxDimension,
        maxPixelCount: Int = defaultMaxPixelCount
    ) throws -> CGImage {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        } catch {
            throw OCError(code: .fileNotFound, details: ["reason": "image-unreadable", "file": url.lastPathComponent])
        }
        guard values.isRegularFile == true else {
            throw OCError(
                code: .projectCorrupt,
                details: ["reason": "image-not-regular-file", "file": url.lastPathComponent])
        }
        if let size = values.fileSize, size > maxEncodedBytes {
            throw OCError(
                code: .projectCorrupt,
                details: [
                    "reason": "image-too-large",
                    "file": url.lastPathComponent,
                    "bytes": String(size),
                    "maxBytes": String(maxEncodedBytes),
                ])
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw OCError(code: .fileNotFound, details: ["reason": "image-unreadable", "file": url.lastPathComponent])
        }
        return try decodeImage(
            from: data,
            maxEncodedBytes: maxEncodedBytes,
            maxDimension: maxDimension,
            maxPixelCount: maxPixelCount)
    }

    /// Decodes a still image from `data`, rejecting oversized payloads
    /// before decoding pixels.
    public static func decodeImage(
        from data: Data,
        maxEncodedBytes: Int = defaultMaxEncodedBytes,
        maxDimension: Int = defaultMaxDimension,
        maxPixelCount: Int = defaultMaxPixelCount
    ) throws -> CGImage {
        guard data.count <= maxEncodedBytes else {
            throw OCError(
                code: .projectCorrupt,
                details: [
                    "reason": "image-too-large",
                    "bytes": String(data.count),
                    "maxBytes": String(maxEncodedBytes),
                ])
        }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
            CGImageSourceGetCount(source) >= 1
        else {
            throw OCError(code: .projectCorrupt, details: ["reason": "image-decode-failed"])
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            throw OCError(code: .projectCorrupt, details: ["reason": "image-properties-missing"])
        }
        let headerWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let headerHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        try validateDimensions(
            width: headerWidth, height: headerHeight,
            maxDimension: maxDimension, maxPixelCount: maxPixelCount)
        let decodeOptions = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions) else {
            throw OCError(code: .projectCorrupt, details: ["reason": "image-decode-failed"])
        }
        try validateDimensions(
            width: image.width, height: image.height,
            maxDimension: maxDimension, maxPixelCount: maxPixelCount)
        return image
    }

    /// Validates width/height against edge and overflow-safe pixel caps.
    public static func validateDimensions(
        width: Int,
        height: Int,
        maxDimension: Int = defaultMaxDimension,
        maxPixelCount: Int = defaultMaxPixelCount
    ) throws {
        guard width > 0, height > 0 else {
            throw OCError(code: .projectCorrupt, details: ["reason": "image-dimensions-invalid"])
        }
        guard width <= maxDimension, height <= maxDimension, width <= maxPixelCount / height else {
            throw OCError(
                code: .projectCorrupt,
                details: [
                    "reason": "image-dimensions-too-large",
                    "width": String(width),
                    "height": String(height),
                    "maxDimension": String(maxDimension),
                    "maxPixels": String(maxPixelCount),
                ])
        }
    }

    /// Re-encodes `image` as clean PNG bytes without source EXIF/GPS/XMP metadata.
    public static func normalizeToPNG(_ image: CGImage) throws -> Data {
        try ImageEncoder.encode(image, format: .png, quality: 1).data
    }

    /// Loads, validates, decodes, and re-encodes an image from `url` as clean PNG bytes.
    public static func loadNormalizedPNG(
        from url: URL,
        maxEncodedBytes: Int = defaultMaxEncodedBytes,
        maxDimension: Int = defaultMaxDimension,
        maxPixelCount: Int = defaultMaxPixelCount
    ) throws -> DecodedImageAsset {
        let image = try loadImage(
            from: url,
            maxEncodedBytes: maxEncodedBytes,
            maxDimension: maxDimension,
            maxPixelCount: maxPixelCount)
        let pngData = try normalizeToPNG(image)
        return DecodedImageAsset(image: image, pngData: pngData)
    }
}

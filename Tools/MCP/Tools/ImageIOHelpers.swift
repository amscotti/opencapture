import CoreGraphics
import Foundation
import ImageIO
import OCCore
import OCExport
import OCSettings

enum ImageIOHelpers {
    static func loadCGImage(from url: URL) throws -> CGImage {
        try GuardedImageLoader.loadImage(from: url)
    }

    static func parseFormat(_ raw: String?) throws -> ExportImageFormat {
        guard let raw else { return .png }
        switch raw.lowercased() {
        case "png":
            return .png
        case "jpg", "jpeg":
            return .jpeg
        case "heic":
            return .heic
        case "webp":
            return .webP
        default:
            throw MCPProtocolError.invalidParams("Unsupported format: \(raw) (expected png, jpeg, heic, or webp)")
        }
    }

    static func validateQuality(_ quality: Double?) throws -> Double {
        let value = quality ?? 0.9
        guard value.isFinite, value >= 0, value <= 1 else {
            throw MCPProtocolError.invalidParams("quality must be between 0 and 1")
        }
        return value
    }

    static func encodeAndWrite(
        _ image: CGImage,
        to destination: URL,
        format: ExportImageFormat,
        quality: Double,
        overwrite: Bool
    ) throws -> EncodedImage {
        let encoded = try ImageEncoder.encode(image, format: format, quality: quality)
        try TempWorkspace.writeAtomically(encoded.data, to: destination, overwrite: overwrite)
        return encoded
    }
}

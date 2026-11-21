import CoreGraphics
import Foundation
import ImageIO
import OCCore
import OCSettings
import UniformTypeIdentifiers

/// Encoded image bytes plus the measured size (never an estimate).
public struct EncodedImage: Sendable, Equatable {
    public let data: Data
    public let format: ExportImageFormat
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(data: Data, format: ExportImageFormat, pixelWidth: Int, pixelHeight: Int) {
        self.data = data
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var byteCount: Int {
        data.count
    }
}

/// Image encoding over ImageIO (IO-01). PNG/JPEG/HEIC encode with
/// actual format/alpha/profile validation; WebP honestly refuses until
/// the encoder decision resolves. Transparency composites onto white
/// for formats that cannot preserve it — never a renamed mismatch.
public enum ImageEncoder {
    public static func encode(_ image: CGImage, format: ExportImageFormat, quality: Double) throws -> EncodedImage {
        guard format.encoderAvailable else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let flattened = flattenIfNeeded(image, format: format)
        guard let type = imageIOType(for: format) else {
            throw OCError(code: .encoderUnavailable, details: ["format": format.rawValue])
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else {
            throw OCError(code: .encodeFailed, recovery: .retry, details: ["format": format.rawValue])
        }
        CGImageDestinationAddImage(destination, flattened, properties(for: format, quality: quality) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw OCError(code: .encodeFailed, recovery: .retry, details: ["format": format.rawValue])
        }
        return EncodedImage(
            data: Data(data), format: format,
            pixelWidth: flattened.width, pixelHeight: flattened.height)
    }

    /// Decodes encoded bytes back to pixels. Used by round-trip tests
    /// and the integration harness to validate real output.
    public static func decode(_ encoded: EncodedImage) -> CGImage? {
        guard
            let source = CGImageSourceCreateWithData(encoded.data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return nil
        }
        return image
    }

    // MARK: - Private

    private static func imageIOType(for format: ExportImageFormat) -> CFString? {
        switch format {
        case .png: return UTType.png.identifier as CFString
        case .jpeg: return UTType.jpeg.identifier as CFString
        case .heic: return UTType.heic.identifier as CFString
        case .webP: return nil
        }
    }

    private static func properties(for format: ExportImageFormat, quality: Double) -> [CFString: Any] {
        let clamped = min(max(quality, 0), 1)
        switch format {
        case .jpeg, .heic:
            return [kCGImageDestinationLossyCompressionQuality: clamped]
        case .png, .webP:
            return [:]
        }
    }

    private static func flattenIfNeeded(_ image: CGImage, format: ExportImageFormat) -> CGImage {
        if format.preservesTransparency || !hasAlpha(image) {
            return image
        }
        return compositeOverWhite(image) ?? image
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            return true
        }
    }

    private static func compositeOverWhite(_ image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard
            let context = RGBBitmapContext.make(
                width: width, height: height, preferring: image.colorSpace)
        else {
            return nil
        }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

/// Builds an 8-bit opaque RGB context preserving an RGB color space and
/// falling back to sRGB for nil or non-RGB spaces.
enum RGBBitmapContext {
    static func make(width: Int, height: Int, preferring space: CGColorSpace?) -> CGContext? {
        guard width > 0, height > 0 else {
            return nil
        }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let preferred = space?.model == .rgb ? space : nil
        if let preferred,
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: preferred, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        {
            return context
        }
        return CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }
}

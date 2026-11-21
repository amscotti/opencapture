import CoreGraphics
import Foundation
import ImageIO
import OCCore

/// Renders history thumbnails: aspect-preserving downscale of the source
/// image to the layout long edge, encoded as PNG. Pure Core Graphics and
/// ImageIO — no display, no app state.
public enum HistoryThumbnail {
    /// Renders thumbnail PNG bytes for `image`. Throws
    /// `historyAssetTooLarge` when the source has no pixels.
    public static func pngData(for image: CGImage) throws -> Data {
        guard image.width > 0, image.height > 0 else {
            throw OCError(code: .historyAssetTooLarge, details: ["reason": "empty-image"])
        }
        let longEdge = HistoryLayout.thumbnailLongEdge
        let scale = min(1, CGFloat(longEdge) / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let space =
            (image.colorSpace?.model == .rgb ? image.colorSpace : nil)
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            throw OCError(code: .historyCorrupt, details: ["reason": "thumbnail-render"])
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else {
            throw OCError(code: .historyCorrupt, details: ["reason": "thumbnail-render"])
        }
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else {
            throw OCError(code: .historyCorrupt, details: ["reason": "thumbnail-encode"])
        }
        CGImageDestinationAddImage(destination, scaled, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw OCError(code: .historyCorrupt, details: ["reason": "thumbnail-finalize"])
        }
        return data as Data
    }
}

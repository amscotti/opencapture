import CoreGraphics
import Foundation

/// Result of a pixel comparison between two images.
public struct ImageComparison: Sendable {
    public let maxChannelDelta: UInt8
    /// Fraction of pixels whose channels differ by more than the tolerance.
    public let differingPixelFraction: Double
    public let pixelCount: Int

    public init(maxChannelDelta: UInt8, differingPixelFraction: Double, pixelCount: Int) {
        self.maxChannelDelta = maxChannelDelta
        self.differingPixelFraction = differingPixelFraction
        self.pixelCount = pixelCount
    }
}

/// Tolerance-based image comparison for golden tests.
///
/// Both images are decoded to 8-bit RGBA; comparison is per channel.
/// Size mismatch returns nil (a hard failure, never a fuzzy pass).
public enum TestImageComparator {
    public static func compare(_ actual: CGImage, _ expected: CGImage, tolerance: UInt8) -> ImageComparison? {
        guard actual.width == expected.width && actual.height == expected.height else {
            return nil
        }
        guard let actualPixels = rgba8Pixels(of: actual), let expectedPixels = rgba8Pixels(of: expected) else {
            return nil
        }
        guard actualPixels.count == expectedPixels.count else {
            return nil
        }
        var maxDelta: UInt8 = 0
        var differingPixels = 0
        let pixelCount = actual.width * actual.height
        for pixel in 0..<pixelCount {
            var pixelDiffers = false
            for channel in 0..<4 {
                let index = pixel * 4 + channel
                let first = actualPixels[index]
                let second = expectedPixels[index]
                let delta = first > second ? first - second : second - first
                if delta > maxDelta {
                    maxDelta = delta
                }
                if delta > tolerance {
                    pixelDiffers = true
                }
            }
            if pixelDiffers {
                differingPixels += 1
            }
        }
        return ImageComparison(
            maxChannelDelta: maxDelta,
            differingPixelFraction: Double(differingPixels) / Double(pixelCount),
            pixelCount: pixelCount
        )
    }

    private static func rgba8Pixels(of image: CGImage) -> [UInt8]? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let status = pixels.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress,
                    width: image.width,
                    height: image.height,
                    bitsPerComponent: 8,
                    bytesPerRow: image.width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return status ? pixels : nil
    }
}

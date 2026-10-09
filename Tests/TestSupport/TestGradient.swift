import CoreGraphics
import Foundation
import ImageIO

/// Deterministic synthetic image rendering for golden tests.
///
/// Fixed color space, fixed size, no text, no system materials: output must
/// be byte-comparable across runs on the same OS build.
public enum TestGradient {
    /// Renders a diagonal red-to-blue gradient at the exact pixel size.
    public static func render(pixelWidth: Int, pixelHeight: Int) -> CGImage? {
        guard pixelWidth > 0 && pixelHeight > 0 else {
            return nil
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        guard
            let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: pixelWidth * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }
        guard
            let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    CGColor(red: 0.18, green: 0.42, blue: 1, alpha: 1),
                    CGColor(red: 1, green: 0.32, blue: 0.24, alpha: 1),
                ] as CFArray,
                locations: [0, 1]
            )
        else {
            return nil
        }
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: CGFloat(pixelWidth), y: CGFloat(pixelHeight)),
            options: []
        )
        return context.makeImage()
    }

    /// Encodes an image as PNG data.
    public static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data as CFMutableData,
                "public.png" as CFString,
                1,
                nil
            )
        else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }

    /// Decodes the first image from PNG data.
    public static func image(fromPNG data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

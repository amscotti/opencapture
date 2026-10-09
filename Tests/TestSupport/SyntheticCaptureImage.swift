import CoreGraphics
import Foundation

/// Deterministic synthetic images for capture/export tests. Every image
/// is drawn in code — no bundled assets, no display needed.
public enum SyntheticCaptureImage {
    /// Four-quadrant test card (top-left red, top-right green,
    /// bottom-left blue, bottom-right white) in Quartz pixel space.
    /// Quadrant order pins the crop-orientation contract.
    public static func quadrantCard(width: Int = 64, height: Int = 64, space: CGColorSpace? = nil) -> CGImage? {
        let colorSpace = space ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        let halfW = CGFloat(width) / 2
        let halfH = CGFloat(height) / 2
        // Bitmap contexts draw bottom-left origin; the card is defined
        // top-left, so rows are flipped here, once, by construction.
        // Fill colors are built in the context space for exact roundtrips.
        let fills: [(rect: CGRect, components: [CGFloat])] = [
            (CGRect(x: 0, y: 0, width: halfW, height: halfH), [0, 0, 1, 1]),
            (CGRect(x: halfW, y: 0, width: halfW, height: halfH), [1, 1, 1, 1]),
            (CGRect(x: 0, y: halfH, width: halfW, height: halfH), [1, 0, 0, 1]),
            (CGRect(x: halfW, y: halfH, width: halfW, height: halfH), [0, 1, 0, 1]),
        ]
        for fill in fills {
            guard let color = CGColor(colorSpace: colorSpace, components: fill.components) else {
                return nil
            }
            context.setFillColor(color)
            context.fill(fill.rect)
        }
        return context.makeImage()
    }

    /// Solid-color image with optional alpha.
    public static func solid(
        width: Int = 32, height: Int = 32,
        red: CGFloat = 0.2, green: CGFloat = 0.4, blue: CGFloat = 0.8, alpha: CGFloat = 1,
        space: CGColorSpace? = nil
    ) -> CGImage? {
        let colorSpace = space ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        guard let fill = CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha]) else {
            return nil
        }
        context.setFillColor(fill)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Reads one pixel (top-left-origin coordinates) as 8-bit RGBA.
    /// Returns nil for unsupported layouts or out-of-bounds reads.
    public static func pixel(_ image: CGImage, pointX: Int, pointY: Int) -> TestPixel? {
        guard pointX >= 0, pointY >= 0, pointX < image.width, pointY < image.height,
            let provider = image.dataProvider,
            let data = provider.data as Data?,
            image.bitsPerComponent == 8, image.bitsPerPixel == 32
        else {
            return nil
        }
        // Data row 0 is the top row for these constructed images.
        let offset = pointY * image.bytesPerRow + pointX * 4
        guard offset + 3 < data.count else {
            return nil
        }
        return data.withUnsafeBytes { raw in
            TestPixel(
                red: raw.load(fromByteOffset: offset, as: UInt8.self),
                green: raw.load(fromByteOffset: offset + 1, as: UInt8.self),
                blue: raw.load(fromByteOffset: offset + 2, as: UInt8.self),
                alpha: raw.load(fromByteOffset: offset + 3, as: UInt8.self)
            )
        }
    }
}

/// One 8-bit RGBA pixel read back from a synthetic image.
public struct TestPixel: Sendable, Equatable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    public let alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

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

    /// Reads one pixel (top-left-origin coordinates) normalized to 8-bit
    /// premultiplied sRGB RGBA. Returns nil for out-of-bounds reads or
    /// unreadable images.
    public static func pixel(_ image: CGImage, pointX: Int, pointY: Int) -> TestPixel? {
        guard pointX >= 0, pointY >= 0, pointX < image.width, pointY < image.height,
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let cropped = image.cropping(to: CGRect(x: pointX, y: pointY, width: 1, height: 1))
        else {
            return nil
        }
        var rgba = [UInt8](repeating: 0, count: 4)
        let rendered = rgba.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress,
                    width: 1,
                    height: 1,
                    bitsPerComponent: 8,
                    bytesPerRow: 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else {
                return false
            }
            context.interpolationQuality = .none
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard rendered else {
            return nil
        }
        return TestPixel(red: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3])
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

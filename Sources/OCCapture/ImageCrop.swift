import CoreGraphics
import Foundation

/// Pixel-geometry helpers over Quartz conventions: image pixel space
/// uses a top-left origin with y growing downward (proven by the
/// orientation-contract tests, not assumed). Crops go through
/// `cropping(to:)`; scaled draws go through plain contexts, which
/// preserve orientation.
public enum ImageCrop {
    /// Crops `rect` (top-left-origin pixels, clipped to the image)
    /// from `image`. Returns nil for empty intersections.
    public static func crop(_ image: CGImage, toQuartzPixels rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clipped = rect.intersection(bounds).integral
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else {
            return nil
        }
        return image.cropping(to: clipped)
    }

    /// Draws `image` into a canvas of `size` (top-left-origin pixels),
    /// scaling with high quality. Used for Retina-to-1x downscaling and
    /// spanning resamples.
    public static func drawScaled(_ image: CGImage, size: CGSize, space: CGColorSpace?) -> CGImage? {
        let width = Int(size.width.rounded(.up))
        let height = Int(size.height.rounded(.up))
        guard width > 0, height > 0 else {
            return nil
        }
        guard let context = PlainContext.make(width: width, height: height, space: space ?? image.colorSpace) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Converts a top-left-origin placement rect to plain-context user
    /// space (bottom-left origin) for a canvas of `canvasHeight`.
    public static func plainRect(_ placed: CGRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(
            x: placed.minX, y: canvasHeight - placed.maxY,
            width: placed.width, height: placed.height)
    }
}

/// A plain (bottom-left-origin) bitmap context. Drawing an image into a
/// same-size plain context is an orientation-preserving identity.
public enum PlainContext {
    public static func make(width: Int, height: Int, space: CGColorSpace?) -> CGContext? {
        guard width > 0, height > 0 else {
            return nil
        }
        return CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: space ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}

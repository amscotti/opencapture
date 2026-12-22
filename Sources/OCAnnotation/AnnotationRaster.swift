import CoreGraphics
import Foundation
import ImageIO

/// Raster helpers shared by resize/reorient commands and project IO.
/// Kept in one place so resampling policy never drifts between the
/// interactive command and the saved bytes.
public enum AnnotationRaster {
    /// Returns `image`'s RGB color space, falling back to sRGB for grayscale,
    /// indexed, CMYK, or missing color spaces so bitmap contexts support RGBA drawing.
    public static func workingColorSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// Scales `image` to `size` with high-quality interpolation.
    public static func resample(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width >= 1, height >= 1 else {
            return nil
        }
        let space = workingColorSpace(for: image)
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: CGSize(width: width, height: height)))
        return context.makeImage()
    }

    /// Reorients base pixels. Rotation swaps dimensions; flips mirror.
    public static func reorient(_ image: CGImage, _ orientation: ObjectTransforms.Orientation) -> CGImage? {
        let width = image.width
        let height = image.height
        let swapped: Bool
        switch orientation {
        case .rotate90CW, .rotate90CCW:
            swapped = true
        case .flipHorizontal, .flipVertical:
            swapped = false
        }
        let outWidth = swapped ? height : width
        let outHeight = swapped ? width : height
        let space = workingColorSpace(for: image)
        guard
            let context = CGContext(
                data: nil, width: outWidth, height: outHeight,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.interpolationQuality = .high
        // Bitmap contexts grow upward while the orientation contract is
        // top-left-origin: the translate/rotate recipes below are the
        // y-up spellings of visual CW/CCW (pinned against the quadrant
        // card and the geometry kernel by ReorientAgreementTests).
        switch orientation {
        case .rotate90CW:
            context.translateBy(x: 0, y: CGFloat(outHeight))
            context.rotate(by: -.pi / 2)
        case .rotate90CCW:
            context.translateBy(x: CGFloat(outWidth), y: 0)
            context.rotate(by: .pi / 2)
        case .flipHorizontal:
            context.translateBy(x: CGFloat(outWidth), y: 0)
            context.scaleBy(x: -1, y: 1)
        case .flipVertical:
            context.translateBy(x: 0, y: CGFloat(outHeight))
            context.scaleBy(x: 1, y: -1)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Encodes lossless PNG bytes for project assets.
    public static func pngData(_ image: CGImage) -> Data? {
        let data = CFDataCreateMutable(nil, 0)
        guard
            let mutable = data,
            let destination = CGImageDestinationCreateWithData(
                mutable, "public.png" as CFString, 1, nil)
        else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutable as Data
    }

    /// Decodes project asset bytes. Only still-image types the OS
    /// reports are accepted; dimensions are validated before decode.
    public static func image(from data: Data) -> CGImage? {
        let maxDimension = 8_192
        let maxPixels = 33_554_432
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
            CGImageSourceGetCount(source) >= 1,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return nil
        }
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard width > 0, height > 0, width <= maxDimension, height <= maxDimension,
            width <= maxPixels / height
        else {
            return nil
        }
        guard
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            image.width <= maxDimension, image.height <= maxDimension,
            image.width <= maxPixels / max(image.height, 1)
        else {
            return nil
        }
        return image
    }
}

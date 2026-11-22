import CoreGraphics
import Foundation

/// Magnifier loupe sampling (CAP-01). The loupe crops zoomed pixels
/// from the frozen frame captured before the overlay appeared, so the
/// magnified pixels can never include our own chrome.
public enum LoupeSampler {
    /// Samples a loupe image centered on `centerPixels` (top-left-origin
    /// pixels in `frozen`). The sampled box (`diameter / zoom` pixels)
    /// is scaled up to `diameter` output pixels. Returns nil when the
    /// frozen frame is missing or the sample falls fully outside it.
    public static func sample(
        frozen: CGImage?, centerPixels: CGPoint, diameter: CGFloat, zoom: CGFloat
    ) -> CGImage? {
        guard let frozen, diameter >= 1, zoom >= 1 else {
            return nil
        }
        let box = diameter / zoom
        let origin = CGPoint(x: centerPixels.x - box / 2, y: centerPixels.y - box / 2)
        let bounds = CGRect(x: 0, y: 0, width: frozen.width, height: frozen.height)
        let clipped = CGRect(origin: origin, size: CGSize(width: box, height: box)).intersection(bounds)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else {
            return nil
        }
        let cropRect = clipped.integral
        guard let tile = frozen.cropping(to: cropRect) else {
            return nil
        }
        let size = Int(diameter.rounded(.up))
        let space =
            (frozen.colorSpace?.model == .rgb ? frozen.colorSpace : nil)
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: size, height: size,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        // Out-of-bounds areas near display edges stay black rather than
        // stretching the clipped crop across the whole loupe diameter.
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let scale = CGFloat(size) / box
        let destX = (cropRect.minX - origin.x) * scale
        let destTopY = (cropRect.minY - origin.y) * scale
        let destWidth = cropRect.width * scale
        let destHeight = cropRect.height * scale
        let destRect = CGRect(
            x: destX,
            y: CGFloat(size) - destTopY - destHeight,
            width: destWidth,
            height: destHeight)
        // Nearest-neighbor keeps individual pixels crisp under magnification.
        context.interpolationQuality = .none
        context.draw(tile, in: destRect)
        return context.makeImage()
    }
}

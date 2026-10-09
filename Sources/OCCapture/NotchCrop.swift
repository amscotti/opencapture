import CoreGraphics
import Foundation

/// Fullscreen notch/safe-area handling (CAP-02): crops the documented
/// top safe-area strip when the display reports one. The strip height
/// comes from the platform layer (the display's safe-area insets), never
/// from inferred dark pixels, and no content hidden by hardware or the
/// system is reconstructed. Displays without a strip pass through.
public enum NotchPolicy {
    /// Crops `stripPoints * scale` pixels from the top of `image`.
    /// Returns the input when the strip is zero or covers the image.
    public static func cropTopStrip(_ image: CGImage, stripPoints: CGFloat, scale: Double) -> CGImage {
        let stripPixels = (stripPoints * scale).rounded(.up)
        guard stripPixels >= 1, stripPixels < CGFloat(image.height) else {
            return image
        }
        let rect = CGRect(
            x: 0, y: stripPixels,
            width: CGFloat(image.width), height: CGFloat(image.height) - stripPixels)
        return ImageCrop.crop(image, toQuartzPixels: rect) ?? image
    }
}

import CoreGraphics
import CoreImage
import Foundation
import OCCore

/// Capture-side normalization: single-output color space, SDR tone
/// mapping, Retina downscaling, and cursor compositing. Export encoding
/// (format/quality/alpha flattening) lives in the export pipeline.
public enum CaptureColor {
    /// Converts `image` into `space`, preserving pixels when the image
    /// already uses an equal space. Returns the input on failure so a
    /// conversion problem never loses the capture.
    public static func convert(_ image: CGImage, to space: CGColorSpace) -> CGImage {
        if let current = image.colorSpace, CFEqual(current, space) {
            return image
        }
        let size = CGSize(width: image.width, height: image.height)
        return ImageCrop.drawScaled(image, size: size, space: space) ?? image
    }

    /// Applies the export color policy. `.preserve` is identity;
    /// `.convertToSRGB` redraws into the sRGB color space.
    public static func applyPolicy(_ image: CGImage, policy: ColorExportPolicy) -> CGImage {
        switch policy {
        case .preserve:
            return image
        case .convertToSRGB:
            guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
                return image
            }
            return convert(image, to: sRGB)
        }
    }

    /// Downscales a Retina source to 1x logical pixels with high-quality
    /// resampling. Output dimensions are exact: source pixels divided by
    /// the source scale. Unit-scale sources pass through unchanged.
    public static func downscaleTo1x(_ image: CGImage, sourceScale: OCScale) -> CGImage {
        let factor = sourceScale.pixelsPerPoint
        guard factor > 1 else {
            return image
        }
        let size = CGSize(width: Double(image.width) / factor, height: Double(image.height) / factor)
        return ImageCrop.drawScaled(image, size: size, space: image.colorSpace) ?? image
    }

    /// Tone-maps extended-range sources to SDR. 8-bit integer sources
    /// pass through bit-identical; float-component sources render
    /// through Core Image with an explicit tone-mapping pass into an
    /// 8-bit image preserving RGB gamut when possible. True HDR fixtures
    /// need HDR-capable reviewer hardware; until then the float path is
    /// covered by a synthetic float fixture asserting valid bounded output.
    public static func tonemapToSDR(_ image: CGImage) -> CGImage {
        guard usesFloatComponents(image) else {
            return image
        }
        let input = CIImage(cgImage: image)
        let mapped = tonemap(input: input) ?? input
        let context = SharedCIContext.shared.context
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let outputSpace = sdrOutputSpace(for: image.colorSpace, fallback: sRGB)
        if let output = context.createCGImage(
            mapped, from: mapped.extent, format: .RGBA8, colorSpace: outputSpace)
        {
            return output
        }
        if let fallback = context.createCGImage(
            mapped, from: mapped.extent, format: .RGBA8, colorSpace: sRGB)
        {
            return fallback
        }
        return image
    }

    private static func sdrOutputSpace(
        for source: CGColorSpace?, fallback: CGColorSpace
    ) -> CGColorSpace {
        guard let source, source.model == .rgb else {
            return fallback
        }
        let displayP3Spaces: [CFString] = [
            CGColorSpace.displayP3,
            CGColorSpace.extendedDisplayP3,
            CGColorSpace.extendedLinearDisplayP3,
            CGColorSpace.displayP3_PQ,
            CGColorSpace.displayP3_HLG,
        ]
        if let name = source.name, displayP3Spaces.contains(name),
            let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)
        {
            return displayP3
        }
        if !CGColorSpaceUsesExtendedRange(source), source.name != CGColorSpace.linearSRGB {
            return source
        }
        return fallback
    }

    /// Composites a cursor stamp onto `base`. `outputOriginQuartzPoints`
    /// is the base image's top-left in Quartz desktop points; the stamp
    /// position is a hotspot in the same space. Reports whether the
    /// stamp landed inside the image; a fully outside stamp leaves the
    /// base pixels untouched.
    public static func compositeCursor(
        base: CGImage, stamp: CursorStamp, outputScale: OCScale, outputOriginQuartzPoints: CGPoint
    ) -> (image: CGImage, applied: Bool) {
        let pixelsPerPoint = CGFloat(outputScale.pixelsPerPoint)
        let stampScale = CGFloat(stamp.scale.pixelsPerPoint)
        let topLeftPoints = CGPoint(
            x: stamp.positionQuartzPoints.x - stamp.hotspot.x / stampScale,
            y: stamp.positionQuartzPoints.y - stamp.hotspot.y / stampScale)
        let topLeftPixels = CGPoint(
            x: (topLeftPoints.x - outputOriginQuartzPoints.x) * pixelsPerPoint,
            y: (topLeftPoints.y - outputOriginQuartzPoints.y) * pixelsPerPoint)
        let stampSize = CGSize(
            width: CGFloat(stamp.image.width) / stampScale * pixelsPerPoint,
            height: CGFloat(stamp.image.height) / stampScale * pixelsPerPoint)
        let bounds = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let placed = CGRect(origin: topLeftPixels, size: stampSize)
        guard placed.intersects(bounds) else {
            return (base, false)
        }
        guard let context = PlainContext.make(width: base.width, height: base.height, space: base.colorSpace) else {
            return (base, false)
        }
        context.draw(base, in: bounds)
        context.interpolationQuality = .high
        context.draw(stamp.image, in: ImageCrop.plainRect(placed, canvasHeight: CGFloat(base.height)))
        guard let composited = context.makeImage() else {
            return (base, false)
        }
        return (composited, true)
    }

    // MARK: - Private

    private static func usesFloatComponents(_ image: CGImage) -> Bool {
        let info = image.bitmapInfo
        return info.contains(.floatComponents) || image.bitsPerComponent > 16
    }

    private static func tonemap(input: CIImage) -> CIImage? {
        guard let filter = CIFilter(name: "CIToneMapHeadroom") else {
            return nil
        }
        filter.setValue(input, forKey: kCIInputImageKey)
        // Keys mirror the SDK filter's declared properties
        // (sourceHeadroom/targetHeadroom). Setting a key the filter
        // does not define raises NSUnknownKeyException, which Swift
        // cannot catch — pinning the correct names is load-bearing.
        filter.setValue(NSNumber(value: 2.0), forKey: "inputSourceHeadroom")
        filter.setValue(NSNumber(value: 1.0), forKey: "inputTargetHeadroom")
        return filter.outputImage
    }
}

/// Thread-safe shared Core Image context for HDR tone mapping.
private final class SharedCIContext: @unchecked Sendable {
    static let shared = SharedCIContext()
    let context: CIContext

    private init() {
        let working =
            CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
            ?? CGColorSpaceCreateDeviceRGB()
        self.context = CIContext(options: [.workingColorSpace: working])
    }
}

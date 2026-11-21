import CoreGraphics
import Foundation
import OCCore

/// Screen-wide color sampling for the annotation eyedropper. Captures
/// the display containing the point through the standard capture path
/// (Screen Recording permission applies; failures propagate as capture
/// errors) and reads one pixel. Canvas-internal sampling needs no
/// permission and lives in the editor model instead.
public struct ScreenPixelSampler: Sendable {
    private let capture: CaptureService

    public init(capture: CaptureService) {
        self.capture = capture
    }

    /// Samples the pixel under an AppKit screen point (bottom-left
    /// origin, points). `displays` are AppKit `OCDisplayFrame`s;
    /// converts to Quartz only for `grabDisplayRaw` when
    /// `mainHeightPoints` is supplied.
    public func sample(
        at point: CGPoint, displays: [OCDisplayFrame],
        mainHeightPoints: CGFloat? = nil, excludingWindowIDs: [UInt32] = []
    ) async throws -> SampledColor {
        guard let display = displays.first(where: { $0.framePoints.contains(point) }) else {
            throw OCError(code: .displayUnavailable, details: ["reason": "no-display-at-point"])
        }
        let captureDisplay: OCDisplayFrame
        if let mainHeightPoints {
            captureDisplay = OCDisplayFrame(
                displayID: display.displayID,
                framePoints: OCGeometry.appKitToQuartz(display.framePoints, mainHeightPoints: mainHeightPoints),
                scale: display.scale)
        } else {
            captureDisplay = display
        }
        let source = try await capture.grabDisplayRaw(
            display: captureDisplay, excludingWindowIDs: excludingWindowIDs)
        let normalized = CaptureColor.applyPolicy(
            CaptureColor.tonemapToSDR(source.image), policy: .convertToSRGB)
        guard
            let color = SampledColor.read(
                from: normalized, at: point, displayFramePoints: display.framePoints,
                scale: display.scale.pixelsPerPoint)
        else {
            throw OCError(code: .captureFailed, details: ["reason": "pixel-unreadable"])
        }
        return color
    }
}

/// One sampled sRGB pixel, 0…1 per channel.
public struct SampledColor: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads one pixel from a captured display image. Pure and covered
    /// by fixture tests.
    public static func read(
        from image: CGImage, at point: CGPoint, displayFramePoints: CGRect, scale: Double
    ) -> SampledColor? {
        let readable = readable8BitImage(image)
        let factor = CGFloat(scale)
        let column = Int(((point.x - displayFramePoints.minX) * factor).rounded())
        // AppKit points grow upward; memory row 0 is the top row.
        let fromTop = Int(((displayFramePoints.maxY - point.y) * factor).rounded())
        guard
            column >= 0, fromTop >= 0, column < readable.width, fromTop < readable.height,
            let data = readable.dataProvider?.data as Data?,
            readable.bitsPerComponent == 8, readable.bitsPerPixel == 32
        else {
            return nil
        }
        guard
            let offsets = BitmapByteLayout.rgba32(
                alphaInfo: readable.alphaInfo, bitmapInfo: readable.bitmapInfo)
        else {
            return nil
        }
        let offset = fromTop * readable.bytesPerRow + column * 4
        guard offset + 3 < data.count else {
            return nil
        }
        return data.withUnsafeBytes { raw -> SampledColor? in
            guard let base = raw.baseAddress else {
                return nil
            }
            let address = base.advanced(by: offset)
            let red = address.advanced(by: offsets.red).load(as: UInt8.self)
            let green = address.advanced(by: offsets.green).load(as: UInt8.self)
            let blue = address.advanced(by: offsets.blue).load(as: UInt8.self)
            return SampledColor(
                red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
        }
    }

    private static func readable8BitImage(_ image: CGImage) -> CGImage {
        let sdr = CaptureColor.tonemapToSDR(image)
        if sdr.bitsPerComponent == 8, sdr.bitsPerPixel == 32 {
            return sdr
        }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
        return ImageCrop.drawScaled(
            sdr, size: CGSize(width: sdr.width, height: sdr.height), space: sRGB) ?? sdr
    }
}

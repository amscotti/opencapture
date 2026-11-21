import CoreGraphics
import CoreVideo
import Foundation
import OCCore
import OCExport

/// Output geometry for one recording: how source pixels become output
/// pixels and how desktop-point events map into the output frame.
public struct OutputGeometry: Sendable, Equatable {
    /// Expected source size in pixels (0 when unknown until the first
    /// frame, e.g. window targets).
    public var sourceWidth: Int
    public var sourceHeight: Int
    /// Desktop-point origin of the source (top-left) for event mapping.
    public var desktopOriginX: Double
    public var desktopOriginY: Double
    /// Source pixels per desktop point.
    public var pixelsPerPoint: Double
    /// Area sub-rect in source pixels for software cropping (used when
    /// the delivered frames cover more than the target).
    public var cropPixels: CGRect?

    public init(
        sourceWidth: Int = 0,
        sourceHeight: Int = 0,
        desktopOriginX: Double = 0,
        desktopOriginY: Double = 0,
        pixelsPerPoint: Double = 1,
        cropPixels: CGRect? = nil
    ) {
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
        self.desktopOriginX = desktopOriginX
        self.desktopOriginY = desktopOriginY
        self.pixelsPerPoint = pixelsPerPoint
        self.cropPixels = cropPixels
    }

    /// Maps a desktop point to output pixels given the output scale
    /// factor (output pixels per source pixel). Nil when the point
    /// falls outside the source.
    public func mapToOutput(desktopX: Double, desktopY: Double, factor: Double) -> (x: Double, y: Double)? {
        let sourceX = (desktopX - desktopOriginX) * pixelsPerPoint
        let sourceY = (desktopY - desktopOriginY) * pixelsPerPoint
        var localX = sourceX
        var localY = sourceY
        if let crop = cropPixels {
            guard crop.contains(CGPoint(x: sourceX, y: sourceY)) else {
                return nil
            }
            localX -= crop.minX
            localY -= crop.minY
        }
        return (localX * factor, localY * factor)
    }
}

/// Output sizing: preset height caps plus the Retina policy, then
/// explicit even/minimum normalization (odd and tiny sizes pad).
public enum OutputSizer {
    /// Output size for a source. Unknown sources (0) fall back to the
    /// preset's nominal size until the first frame arrives.
    public static func outputSize(
        sourceWidth: Int, sourceHeight: Int,
        preset: RecordingQualityPreset, retinaDownscale: Bool
    ) -> (width: Int, height: Int) {
        let cap = Double(preset.heightCap)
        var scale = 1.0
        if sourceHeight > 0 {
            scale = min(1.0, cap / Double(sourceHeight))
        }
        if retinaDownscale {
            scale = min(scale, 0.5)
        }
        let rawWidth = sourceWidth > 0 ? Int((Double(sourceWidth) * scale).rounded()) : preset.heightCap * 16 / 9
        let rawHeight = sourceHeight > 0 ? Int((Double(sourceHeight) * scale).rounded()) : preset.heightCap
        let normalized = VideoCapability.normalize(width: max(rawWidth, 1), height: max(rawHeight, 1))
        return (normalized.width, normalized.height)
    }
}

/// Software frame scaler: crops (when delivered frames exceed the
/// target) and scales to the output size. SCK framing is requested
/// correctly up front; this stage self-corrects any mismatch so area
/// recordings always frame exactly the confirmed region.
public struct FrameScaler: Sendable {
    public let cropPixels: CGRect?
    public let targetWidth: Int
    public let targetHeight: Int

    public init(cropPixels: CGRect? = nil, targetWidth: Int, targetHeight: Int) {
        self.cropPixels = cropPixels
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
    }

    /// Scales one BGRA frame to the output size. Returns nil when the
    /// frame cannot convert (the caller drops and counts it). When no
    /// crop is requested and the frame already matches the target,
    /// the buffer passes through untouched — the previous always-copy
    /// path spent ~1 GB/s of CPU traffic on unchanged 1080p60 frames.
    public func scale(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        if cropPixels == nil,
            CVPixelBufferGetWidth(pixelBuffer) == targetWidth,
            CVPixelBufferGetHeight(pixelBuffer) == targetHeight
        {
            return pixelBuffer
        }
        guard
            let source = PixelBufferConvert.toCGImage(pixelBuffer),
            let cropped = crop(source),
            let scaled = scaleImage(cropped),
            let output = PixelBufferConvert.toPixelBuffer(scaled)
        else {
            return nil
        }
        return output
    }

    private func crop(_ image: CGImage) -> CGImage? {
        guard let crop = cropPixels else {
            return image
        }
        let integral = CGRect(
            x: max(crop.minX, 0), y: max(crop.minY, 0),
            width: min(crop.width, CGFloat(image.width) - max(crop.minX, 0)),
            height: min(crop.height, CGFloat(image.height) - max(crop.minY, 0)))
        guard integral.width >= 1, integral.height >= 1 else {
            return nil
        }
        return image.cropping(to: integral)
    }

    private func scaleImage(_ image: CGImage) -> CGImage? {
        if image.width == targetWidth, image.height == targetHeight {
            return image
        }
        guard
            let space = image.colorSpace,
            let context = CGContext(
                data: nil, width: targetWidth, height: targetHeight,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
        else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage()
    }
}

/// BGRA pixel-buffer ↔ CGImage conversion over CoreGraphics (no
/// extra framework imports). Buffers use 32BGRA (little-endian,
/// premultiplied-first byte order).
public enum PixelBufferConvert {
    public static func toCGImage(_ pixelBuffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        // Copy under the lock: the provider outlives the lock (and
        // possibly the buffer), so borrowed memory would dangle.
        let bytes = Data(bytes: base, count: height * bytesPerRow)
        guard
            let provider = CGDataProvider(data: bytes as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else {
            return nil
        }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    public static func toPixelBuffer(_ image: CGImage, pool: CVPixelBufferPool? = nil) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        } else {
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            status = CVPixelBufferCreate(
                kCFAllocatorDefault, image.width, image.height,
                kCVPixelFormatType_32BGRA, attributes, &buffer)
        }
        guard status == kCVReturnSuccess, let buffer else {
            return nil
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard
            let base = CVPixelBufferGetBaseAddress(buffer),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: base, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)
        else {
            return nil
        }
        // CGImage and pixel buffers share top-left origin here (no
        // flip: the buffer is a raw BGRA backing store).
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }

    /// Creates a solid-color BGRA test buffer (synthetic fixtures).
    public static func solid(
        width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8
    ) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, nil, &buffer)
        guard status == kCVReturnSuccess, let buffer else {
            return nil
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            return nil
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<height {
            let ptr = base.advanced(by: row * bytesPerRow).assumingMemoryBound(to: UInt8.self)
            for column in 0..<width {
                ptr[column * 4] = blue
                ptr[column * 4 + 1] = green
                ptr[column * 4 + 2] = red
                ptr[column * 4 + 3] = 255
            }
        }
        return buffer
    }
}

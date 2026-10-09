import CoreGraphics
import Foundation
import OCRecording

extension StudioRenderGraph {
    // MARK: - Passes

    static func applyZoom(_ frame: CGImage, value: StudioZoomValue) -> CGImage {
        guard value.scale > 1 else {
            return frame
        }
        let width = Double(frame.width)
        let height = Double(frame.height)
        let crop = ZoomMath.cropRect(value: value, width: width, height: height).integral
        let clamped = crop.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1,
            let cropped = frame.cropping(to: clamped)
        else {
            return frame
        }
        let space = frame.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: frame.width, height: frame.height,
                bitsPerComponent: max(frame.bitsPerComponent, 8), bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return frame
        }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        return context.makeImage() ?? frame
    }

    static func applyHighlight(_ frame: CGImage, highlight: CursorHighlight?, journal: EventJournal, at time: Double)
        -> CGImage
    {
        guard let highlight, let cursor = journal.cursor(at: time),
            let pointX = cursor.x, let pointY = cursor.y, cursor.cursorVisible != false
        else {
            return frame
        }
        let width = frame.width
        let height = frame.height
        let space = frame.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: max(frame.bitsPerComponent, 8), bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return frame
        }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Journal coordinates are top-left origin source pixels; this
        // pass runs before zoom, so no transform applies.
        let center = CGPoint(x: pointX, y: CGFloat(height) - pointY)
        let radius = CGFloat(highlight.radius)
        context.setStrokeColor(
            CGColor(red: highlight.red, green: highlight.green, blue: highlight.blue, alpha: 0.9))
        context.setLineWidth(CGFloat(highlight.lineWidth))
        context.strokeEllipse(
            in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        return context.makeImage() ?? frame
    }

    /// Uniform average of composited samples (the blur blend).
    /// Additive blending at 1/N alpha is a true mean; sequential
    /// source-over would overweight the last sample.
    public static func average(frames: [CGImage]) -> CGImage? {
        guard let first = frames.first else {
            return nil
        }
        if frames.count == 1 {
            return first
        }
        let width = first.width
        let height = first.height
        let space = first.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: max(first.bitsPerComponent, 8), bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.setBlendMode(.plusLighter)
        context.setAlpha(1 / CGFloat(frames.count))
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        for frame in frames {
            context.draw(frame, in: rect)
        }
        return context.makeImage()
    }

    static func downscale(_ frame: CGImage, scale: Double) -> CGImage? {
        let width = max(Int((Double(frame.width) * scale).rounded()), 1)
        let height = max(Int((Double(frame.height) * scale).rounded()), 1)
        let space = frame.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: max(frame.bitsPerComponent, 8), bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.interpolationQuality = .medium
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

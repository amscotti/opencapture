import CoreGraphics
import CoreImage
import Foundation
import OCBackground
import OCRecording

extension StudioRenderGraph {
    // MARK: - Passes

    static func applyBackground(
        _ foreground: CGImage, style: BackgroundStyle?, assets: [String: CGImage] = [:]
    ) -> CGImage? {
        guard let style else {
            return foreground
        }
        guard
            let entry = BackgroundLayerCache.shared.layer(
                contentWidth: foreground.width, contentHeight: foreground.height,
                style: style, assets: assets)
        else {
            return BackgroundRenderer.compose(
                content: foreground, style: style, assets: { assets[$0] })
        }
        let space =
            foreground.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: entry.canvasWidth, height: entry.canvasHeight,
                bitsPerComponent: max(foreground.bitsPerComponent, 8), bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        context.draw(entry.staticCG, in: CGRect(x: 0, y: 0, width: entry.canvasWidth, height: entry.canvasHeight))
        let contentRect = CGRect(
            origin: entry.layout.contentOrigin,
            size: CGSize(width: foreground.width, height: foreground.height))
        let flipped = CGRect(
            x: contentRect.minX, y: entry.layout.canvasSize.height - contentRect.maxY,
            width: contentRect.width, height: contentRect.height)
        context.saveGState()
        if style.contentCornerRadius > 0 {
            let path = CGPath(
                roundedRect: flipped,
                cornerWidth: CGFloat(style.contentCornerRadius),
                cornerHeight: CGFloat(style.contentCornerRadius), transform: nil)
            context.addPath(path)
            context.clip()
        }
        context.draw(foreground, in: flipped)
        context.restoreGState()
        return context.makeImage()
    }

    static func applyZoomCI(_ frame: CIImage, value: StudioZoomValue, extent: CGRect) -> CIImage {
        guard value.scale > 1 else {
            return frame
        }
        let cropTL = ZoomMath.cropRect(
            value: value, width: Double(extent.width), height: Double(extent.height)
        ).integral
        let clampedTL = cropTL.intersection(CGRect(origin: .zero, size: extent.size))
        guard !clampedTL.isNull, clampedTL.width >= 1, clampedTL.height >= 1 else {
            return frame
        }
        let cropCI = CGRect(
            x: clampedTL.minX,
            y: extent.height - clampedTL.maxY,
            width: clampedTL.width,
            height: clampedTL.height)
        let cropped = frame.cropped(to: cropCI)
        let scaleX = extent.width / cropCI.width
        let scaleY = extent.height / cropCI.height
        let transform = CGAffineTransform(scaleX: scaleX, y: scaleY)
            .translatedBy(x: -cropCI.minX, y: -cropCI.minY)
        return cropped.transformed(by: transform).cropped(to: extent)
    }

    static func averageCI(_ frames: [CIImage]) -> CIImage? {
        guard let first = frames.first else {
            return nil
        }
        if frames.count == 1 {
            return first
        }
        // CIColorMatrix runs on unpremultiplied channels; scaling only alpha
        // by 1/N multiplies premultiplied RGB by 1/N for CIAdditionCompositing.
        let weight = CGFloat(1.0 / Double(frames.count))
        var accumulated: CIImage?
        for frame in frames {
            let scaled = frame.applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: weight),
                ])
            if let current = accumulated {
                accumulated = scaled.applyingFilter(
                    "CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: current])
            } else {
                accumulated = scaled
            }
        }
        return accumulated
    }

    static func applyBackgroundCI(
        _ foreground: CIImage,
        contentWidth: Int,
        contentHeight: Int,
        style: BackgroundStyle?,
        assets: [String: CGImage] = [:]
    ) -> (image: CIImage, size: (Int, Int))? {
        guard let style,
            let entry = BackgroundLayerCache.shared.layer(
                contentWidth: contentWidth, contentHeight: contentHeight,
                style: style, assets: assets)
        else {
            return (foreground, (contentWidth, contentHeight))
        }
        let masked: CIImage
        if let mask = entry.cornerMaskCI {
            masked = foreground.applyingFilter(
                "CISourceInCompositing",
                parameters: [kCIInputBackgroundImageKey: mask])
        } else {
            masked = foreground
        }
        let ciY = entry.layout.canvasSize.height - entry.layout.contentOrigin.y - Double(contentHeight)
        let placed = masked.transformed(
            by: CGAffineTransform(translationX: entry.layout.contentOrigin.x, y: ciY))
        let composited = placed.composited(over: entry.staticCI)
            .cropped(to: CGRect(x: 0, y: 0, width: entry.canvasWidth, height: entry.canvasHeight))
        return (composited, (entry.canvasWidth, entry.canvasHeight))
    }

    static func placeOnCanvasCI(
        _ image: CIImage, sourceSize: CGSize, preset: StudioExportPreset, canvas: (Int, Int)
    ) -> CIImage {
        let sourceWidth = Int(sourceSize.width)
        let sourceHeight = Int(sourceSize.height)
        let canvasWidth = canvas.0
        let canvasHeight = canvas.1
        if case .none = preset.fit, sourceWidth == canvasWidth, sourceHeight == canvasHeight {
            return image
        }
        let rect = StudioExportSizing.drawRect(
            preset: preset, sourceWidth: sourceSize.width, sourceHeight: sourceSize.height,
            canvasWidth: Double(canvasWidth), canvasHeight: Double(canvasHeight))
        let ciY = Double(canvasHeight) - rect.maxY
        let scaleX = rect.width / max(sourceSize.width, 1)
        let scaleY = rect.height / max(sourceSize.height, 1)
        let placed = image.transformed(
            by: CGAffineTransform(scaleX: scaleX, y: scaleY)
                .translatedBy(x: rect.minX / scaleX, y: ciY / scaleY))
        let canvasBounds = CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        let black = CIImage(color: CIColor.black).cropped(to: canvasBounds)
        return placed.composited(over: black).cropped(to: canvasBounds)
    }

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

    static func applyCallouts(
        _ frame: CGImage, document: StudioProjectDocument, at timelineTime: Double
    ) -> CGImage {
        let items = StudioCallout.activeDrawItems(in: document.callouts, at: timelineTime)
        guard !items.isEmpty else {
            return frame
        }
        return CalloutDrawing.render(
            items: items, onto: frame, size: CGSize(width: frame.width, height: frame.height)) ?? frame
    }

    static func applyCallouts(
        _ overlay: CGImage?, document: StudioProjectDocument, at timelineTime: Double, size: CGSize
    ) -> CGImage? {
        let items = StudioCallout.activeDrawItems(in: document.callouts, at: timelineTime)
        guard !items.isEmpty else {
            return overlay
        }
        return CalloutDrawing.render(items: items, onto: overlay, size: size)
    }

    static func hasActiveOverlays(
        document: StudioProjectDocument,
        journal: EventJournal,
        cameraImage: CGImage?,
        at overlayTime: Double,
        timelineTime: Double? = nil
    ) -> Bool {
        if let timelineTime, !StudioCallout.activeDrawItems(in: document.callouts, at: timelineTime).isEmpty {
            return true
        }
        if let camera = document.camera, camera.visible, cameraImage != nil {
            return true
        }
        if document.clicks.enabled,
            !journal.clicks(before: overlayTime, window: RecordingCompositor.clickWindow).isEmpty
        {
            return true
        }
        if document.cursor.mode == .show || document.cursor.highlight != nil,
            let cursor = journal.cursor(at: overlayTime), cursor.cursorVisible != false
        {
            return true
        }
        if document.keys.visible {
            let events = journal.keyEvents(before: overlayTime, window: RecordingCompositor.keyWindow)
            let kept = document.keys.shortcutsOnly ? events.filter { $0.keyIsShortcut == true } : events
            if kept.contains(where: { $0.keyLabel != nil }) {
                return true
            }
        }
        return false
    }

    static func overlaySignature(
        document: StudioProjectDocument,
        journal: EventJournal,
        cameraImage: CGImage?,
        at overlayTime: Double,
        timelineTime: Double? = nil
    ) -> OverlaySignature? {
        if let timelineTime, !StudioCallout.activeDrawItems(in: document.callouts, at: timelineTime).isEmpty {
            return nil
        }
        if let camera = document.camera, camera.visible, cameraImage != nil {
            return nil
        }
        if document.clicks.enabled,
            !journal.clicks(before: overlayTime, window: RecordingCompositor.clickWindow).isEmpty
        {
            return nil
        }
        if document.keys.visible {
            let events = journal.keyEvents(before: overlayTime, window: RecordingCompositor.keyWindow)
            let kept = document.keys.shortcutsOnly ? events.filter { $0.keyIsShortcut == true } : events
            if kept.contains(where: { $0.keyLabel != nil }) {
                return nil
            }
        }
        guard document.cursor.mode == .show || document.cursor.highlight != nil,
            let cursor = journal.cursor(at: overlayTime), cursor.cursorVisible != false
        else {
            return .empty
        }
        return .cursorOnly(
            x: cursor.x ?? 0, y: cursor.y ?? 0,
            hotspotX: cursor.hotspotX ?? 0, hotspotY: cursor.hotspotY ?? 0)
    }

    enum OverlaySignature: Equatable {
        case empty
        case cursorOnly(x: Double, y: Double, hotspotX: Double, hotspotY: Double)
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
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return autoreleasepool {
            if let averaged = averageCI(frames.map { CIImage(cgImage: $0) }),
                let rendered = StudioRenderer.gpuContext.createCGImage(
                    averaged, from: bounds, format: .RGBA8, colorSpace: srgb)
            {
                return rendered
            }
            let space = first.colorSpace ?? srgb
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
            for frame in frames {
                context.draw(frame, in: bounds)
            }
            return context.makeImage()
        }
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

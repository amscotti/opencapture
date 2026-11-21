import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport
import OCRecording

extension StudioRenderer {
    static func renderTickToPool(
        tick: ExportTick, timeline: Double, sourceTime: Double
    ) throws -> CVPixelBuffer? {
        let document = tick.revision.document
        guard let segment = tick.segments.first(where: { sourceTime >= $0.sourceStart && sourceTime < $0.sourceEnd })
        else {
            return nil
        }
        let frameRate = max(document.source.frameRate, 1)
        let segmentTimeline = StudioTimeMap.timelineTime(at: segment.sourceStart, segments: tick.segments) ?? 0
        let offsets = MotionBlur.sampleOffsets(
            time: timeline, segmentStart: segmentTimeline,
            frameInterval: 1 / frameRate, settings: document.blur)
        return try autoreleasepool {
            guard let firstScreen = tick.sources.screen.currentBuffer else {
                return nil
            }
            let srcW = CVPixelBufferGetWidth(firstScreen)
            let srcH = CVPixelBufferGetHeight(firstScreen)
            let sampleImages = collectSampleImagesCI(
                tick: tick, timeline: timeline, sourceTime: sourceTime,
                offsets: offsets, firstScreen: firstScreen)
            guard let averaged = StudioRenderGraph.averageCI(sampleImages) else {
                return nil
            }
            let wrapped =
                StudioRenderGraph.applyBackgroundCI(
                    averaged, contentWidth: srcW, contentHeight: srcH, style: document.background.style)
                ?? (image: averaged, size: (srcW, srcH))
            let sourceSize = CGSize(width: wrapped.size.0, height: wrapped.size.1)
            let finalCI = StudioRenderGraph.placeOnCanvasCI(
                wrapped.image, sourceSize: sourceSize, preset: tick.preset, canvas: tick.canvas)
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, tick.pool, &buffer)
            guard status == kCVReturnSuccess, let outputBuffer = buffer else {
                throw OCError(code: .studioRenderFailed, details: ["reason": "pixel-buffer"])
            }
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            gpuContext.render(
                finalCI, to: outputBuffer,
                bounds: CGRect(x: 0, y: 0, width: tick.canvas.0, height: tick.canvas.1),
                colorSpace: colorSpace)
            return outputBuffer
        }
    }

    private static func collectSampleImagesCI(
        tick: ExportTick, timeline: Double, sourceTime: Double,
        offsets: [Double], firstScreen: CVPixelBuffer
    ) -> [CIImage] {
        let document = tick.revision.document
        let extent = CGRect(
            x: 0, y: 0,
            width: CVPixelBufferGetWidth(firstScreen),
            height: CVPixelBufferGetHeight(firstScreen))
        if offsets.count <= 1 {
            return [
                composeForegroundCI(
                    ForegroundSampleRequest(
                        screenBuffer: firstScreen,
                        cameraImage: tick.sources.camera?.current,
                        document: document,
                        journal: tick.revision.journal,
                        sourceTime: sourceTime,
                        timelineTime: timeline,
                        extent: extent))
            ]
        }
        return offsets.compactMap { offset in
            let sampleTimeline = timeline + offset
            guard
                let sampleSource = StudioTimeMap.sourceTime(at: sampleTimeline, segments: tick.segments),
                let buffer = tick.cache.nearest(atOrBefore: sampleSource)
                    ?? tick.sources.screen.currentBuffer
            else {
                return nil
            }
            return composeForegroundCI(
                ForegroundSampleRequest(
                    screenBuffer: buffer,
                    cameraImage: tick.sources.camera?.current,
                    document: document,
                    journal: tick.revision.journal,
                    sourceTime: sampleSource,
                    timelineTime: sampleTimeline,
                    extent: extent))
        }
    }

    private struct ForegroundSampleRequest {
        let screenBuffer: CVPixelBuffer
        let cameraImage: CGImage?
        let document: StudioProjectDocument
        let journal: EventJournal
        let sourceTime: Double
        let timelineTime: Double
        let extent: CGRect
    }

    private static func composeForegroundCI(_ request: ForegroundSampleRequest) -> CIImage {
        let document = request.document
        var current = CIImage(cvPixelBuffer: request.screenBuffer)
        let overlayTime =
            request.sourceTime + (document.source.kind == .bundle ? document.source.screenStartOutput : 0)
        if hasActiveOverlays(
            document: document, journal: request.journal,
            cameraImage: request.cameraImage, at: overlayTime)
        {
            let moment = FrameMoment(journal: request.journal, time: overlayTime)
            let decisions = FlattenedDecisions(
                cursor: document.cursor.mode,
                cursorScale: document.cursor.scale,
                clicks: document.clicks.enabled ? document.clicks.style : nil,
                keysVisible: document.keys.visible,
                keysShortcutsOnly: document.keys.shortcutsOnly,
                camera: document.camera)
            if var overlayCG = RecordingCompositor.compositeOverlays(
                moment: moment, cameraFrame: request.cameraImage,
                decisions: decisions, outputSize: request.extent.size)
            {
                if let highlight = document.cursor.highlight {
                    overlayCG = StudioRenderGraph.applyHighlight(
                        overlayCG, highlight: highlight, journal: request.journal, at: overlayTime)
                }
                current = CIImage(cgImage: overlayCG).composited(over: current)
            }
        }
        let zoom = document.zoom.value(at: request.timelineTime)
        return StudioRenderGraph.applyZoomCI(current, value: zoom, extent: request.extent)
    }

    private static func hasActiveOverlays(
        document: StudioProjectDocument,
        journal: EventJournal,
        cameraImage: CGImage?,
        at overlayTime: Double
    ) -> Bool {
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

    /// Renders one export tick through the graph, serving blur
    /// samples from the decoded ring.
    static func renderTick(
        inputs: StudioFrameInputs, cache: FrameRing, timeline: Double, segments: [StudioSegment]
    ) -> CGImage? {
        let document = inputs.document
        guard
            let sourceTime = StudioTimeMap.sourceTime(at: timeline, segments: segments),
            let segment = segments.first(where: { sourceTime >= $0.sourceStart && sourceTime < $0.sourceEnd })
        else {
            return nil
        }
        let frameRate = max(document.source.frameRate, 1)
        let segmentTimeline = StudioTimeMap.timelineTime(at: segment.sourceStart, segments: segments) ?? 0
        let offsets = MotionBlur.sampleOffsets(
            time: timeline, segmentStart: segmentTimeline,
            frameInterval: 1 / frameRate, settings: document.blur)
        if offsets.count <= 1 {
            return StudioRenderGraph.composeSingle(
                inputs: inputs, sourceTime: sourceTime, timelineTime: timeline)
        }
        let samples = collectBlurSamples(
            inputs: inputs, cache: cache, timeline: timeline, segments: segments, offsets: offsets)
        if samples.isEmpty {
            return StudioRenderGraph.composeSingle(
                inputs: inputs, sourceTime: sourceTime, timelineTime: timeline)
        }
        guard let averaged = StudioRenderGraph.average(frames: samples) else {
            return nil
        }
        return StudioRenderGraph.applyBackground(averaged, style: document.background.style)
    }

    private static func collectBlurSamples(
        inputs: StudioFrameInputs, cache: FrameRing, timeline: Double,
        segments: [StudioSegment], offsets: [Double]
    ) -> [CGImage] {
        var samples: [CGImage] = []
        for offset in offsets {
            let sampleTimeline = timeline + offset
            guard
                let sampleSource = StudioTimeMap.sourceTime(at: sampleTimeline, segments: segments),
                let cached = cache.nearest(atOrBefore: sampleSource)
            else {
                continue
            }
            var sampleInputs = inputs
            sampleInputs.screenFrame = { _ in cached }
            if let composed = StudioRenderGraph.composeForeground(
                inputs: sampleInputs, sourceTime: sampleSource, timelineTime: sampleTimeline)
            {
                samples.append(composed)
            }
        }
        return samples
    }

    /// Places a rendered frame on the preset canvas (fit letterboxes
    /// with padding, fill center-crops, none passes through).
    public static func placeOnCanvas(
        _ frame: CGImage, preset: StudioExportPreset, canvasWidth: Int, canvasHeight: Int
    ) -> CGImage {
        if case .none = preset.fit, frame.width == canvasWidth, frame.height == canvasHeight {
            return frame
        }
        let space = frame.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: canvasWidth, height: canvasHeight,
                bitsPerComponent: max(frame.bitsPerComponent, 8), bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return frame
        }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
        let rect = StudioExportSizing.drawRect(
            preset: preset, sourceWidth: Double(frame.width), sourceHeight: Double(frame.height),
            canvasWidth: Double(canvasWidth), canvasHeight: Double(canvasHeight))
        // Sizing uses top-left origin; the context grows upward.
        let flipped = CGRect(
            x: rect.minX, y: Double(canvasHeight) - rect.maxY, width: rect.width, height: rect.height)
        context.interpolationQuality = .high
        context.draw(frame, in: flipped)
        return context.makeImage() ?? frame
    }
}

/// Mutable per-export tick state, bundled so the tick renderer
/// stays within the parameter-count rule.
struct ExportTick {
    var sources: (screen: VideoFrameCursor, camera: VideoFrameCursor?)
    var revision: StudioExportRevision
    var preset: StudioExportPreset
    var writer: MP4FileWriter
    var pool: CVPixelBufferPool
    var tick: Double
    var segments: [StudioSegment]
    var canvas: (Int, Int)
    var duration: Double
    var progress: (@Sendable (Double) -> Void)?
    var cache = BufferRing(capacity: 1)
}

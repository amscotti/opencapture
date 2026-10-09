import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OCCore
import OCExport
import OCRecording

extension StudioRenderer {
    static func renderVideo(
        revision: StudioExportRevision,
        preset: StudioExportPreset,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)?,
        isCancelled: (@Sendable () -> Bool)?
    ) async throws {
        let document = revision.document
        let segments = StudioTimeMap.normalized(document.segments)
        let duration = StudioTimeMap.duration(segments: segments)
        let tick = 1 / Double(preset.frameRate.rawValue)
        let sources = try await openSources(revision: revision, document: document)
        var canvas = StudioExportSizing.canvasSize(
            preset: preset, sourceWidth: document.source.width, sourceHeight: document.source.height)
        if case .none = preset.fit, duration > 0 {
            // The rendered frame can be larger than document.source
            // (background padding, zoom): sizing the source-size canvas
            // from the source used to squash the frame anisotropically.
            // Compose one probe frame to learn the true output size.
            if let probe = await composeProbeFrame(
                revision: revision, sources: sources, segments: segments)
            {
                canvas = (probe.width, probe.height)
            }
        }
        let writer = MP4FileWriter()
        try writer.start(
            url: outputURL, width: canvas.0, height: canvas.1, frameRate: preset.frameRate, codec: preset.codec)
        do {
            var tick = ExportTick(
                sources: sources, revision: revision, preset: preset, writer: writer,
                tick: tick, segments: segments, canvas: canvas, duration: duration, progress: progress,
                cache: FrameRing(capacity: MotionBlur.cacheBound(settings: document.blur)))
            var timeline = 0.0
            while timeline < duration {
                if isCancelled?() == true {
                    throw OCError(code: .studioExportCancelled)
                }
                timeline = try await renderOneTick(tick: &tick, timeline: timeline)
            }
            _ = try await writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
    }

    /// Decoded source cursors for one export: screen is required,
    /// camera is best-effort (missing camera still exports).
    private static func openSources(
        revision: StudioExportRevision, document: StudioProjectDocument
    ) async throws -> (screen: VideoFrameCursor, camera: VideoFrameCursor?) {
        let screenURL = revision.sourceURL(name: document.source.files.screen)
        let screen = try await VideoFrameCursor(url: screenURL)
        var camera: VideoFrameCursor?
        if let name = document.source.files.camera {
            camera = try? await VideoFrameCursor(url: revision.sourceURL(name: name))
        }
        return (screen, camera)
    }

    /// One composed frame at the first kept moment, advanced from
    /// fresh cursors. Used to size the source-size canvas (background
    /// padding/zoom change the output past `document.source`).
    private static func composeProbeFrame(
        revision: StudioExportRevision,
        sources: (screen: VideoFrameCursor, camera: VideoFrameCursor?),
        segments: [StudioSegment]
    ) async -> CGImage? {
        let timeline = 0.0
        guard let sourceTime = StudioTimeMap.sourceTime(at: timeline, segments: segments) else {
            return nil
        }
        let probe = advanceProbe(sources: sources, to: sourceTime)
        let inputs = StudioFrameInputs(
            document: revision.document, timelineTime: timeline, journal: revision.journal,
            screenFrame: { _ in probe.0 }, cameraFrame: { _ in probe.1 })
        return renderTick(inputs: inputs, cache: FrameRing(capacity: 1), timeline: timeline, segments: segments)
    }

    private static func advanceProbe(
        sources: (screen: VideoFrameCursor, camera: VideoFrameCursor?), to time: Double
    ) -> (CGImage?, CGImage?) {
        let screen = sources.screen
        let camera = sources.camera
        try? screen.advance(to: time)
        try? camera?.advance(to: time)
        return (screen.current, camera?.current)
    }

    /// Renders and appends one export tick; returns the next timeline.
    private static func renderOneTick(tick: inout ExportTick, timeline: Double) async throws -> Double {
        guard let sourceTime = StudioTimeMap.sourceTime(at: timeline, segments: tick.segments) else {
            return tick.duration
        }
        try tick.sources.screen.advance(to: sourceTime)
        if let cached = tick.sources.screen.current {
            tick.cache.insert(time: tick.sources.screen.currentTime, image: cached)
        }
        try tick.sources.camera?.advance(to: sourceTime)
        let screen = tick.sources.screen
        let camera = tick.sources.camera
        let inputs = StudioFrameInputs(
            document: tick.revision.document, timelineTime: timeline, journal: tick.revision.journal,
            screenFrame: { _ in screen.current },
            cameraFrame: { _ in camera?.current })
        // Blur samples reuse the decoded ring instead of
        // re-seeking: each offset maps to its cached frame.
        let frame = renderTick(inputs: inputs, cache: tick.cache, timeline: timeline, segments: tick.segments)
        guard let frame else {
            return timeline + tick.tick
        }
        let placed = placeOnCanvas(
            frame, preset: tick.preset, canvasWidth: tick.canvas.0, canvasHeight: tick.canvas.1)
        guard let pixels = PixelBufferConvert.toPixelBuffer(placed) else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "pixel-buffer"])
        }
        let presentation = CMTime(seconds: timeline, preferredTimescale: 600)
        try await appendWithRetry(writer: tick.writer, pixels: pixels, at: presentation)
        let next = timeline + tick.tick
        tick.progress?(min(next / tick.duration, 1))
        return next
    }

    /// Appends one frame, waiting while the writer applies
    /// backpressure instead of dropping the frame.
    private static func appendWithRetry(
        writer: MP4FileWriter, pixels: CVPixelBuffer, at presentation: CMTime
    ) async throws {
        for _ in 0..<120 {
            if writer.append(pixels, at: presentation) {
                return
            }
            if writer.hasFailed {
                break
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw OCError(code: .studioRenderFailed, details: ["reason": "writer-append"])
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
        return StudioRenderGraph.average(frames: samples)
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
            if let composed = StudioRenderGraph.composeSingle(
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
    var tick: Double
    var segments: [StudioSegment]
    var canvas: (Int, Int)
    var duration: Double
    var progress: (@Sendable (Double) -> Void)?
    var cache = FrameRing(capacity: 1)
}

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
    static let gpuContext: CIContext = {
        CIContext(options: [
            .cacheIntermediates: false,
            .workingColorSpace: NSNull(),
        ])
    }()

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
        let copyBlurFrames = document.blur.intensity > 0 && document.blur.maxSamples > 1
        let sources = try await openSources(
            revision: revision, document: document, copyFrames: copyBlurFrames)
        defer {
            sources.screen.cancel()
            sources.camera?.cancel()
        }
        var canvas = StudioExportSizing.canvasSize(
            preset: preset, sourceWidth: document.source.width, sourceHeight: document.source.height)
        if case .none = preset.fit, duration > 0 {
            if let probe = await composeProbeFrame(
                revision: revision, sources: sources, segments: segments)
            {
                canvas = (probe.width, probe.height)
            }
        }
        let normalized = VideoCapability.normalize(width: canvas.0, height: canvas.1)
        canvas = (normalized.width, normalized.height)
        let pool = try makePixelBufferPool(width: canvas.0, height: canvas.1)
        let writer = MP4FileWriter()
        try writer.start(
            url: outputURL, width: canvas.0, height: canvas.1, frameRate: preset.frameRate, codec: preset.codec)
        do {
            var tick = ExportTick(
                sources: sources, revision: revision, preset: preset, writer: writer, pool: pool,
                tick: tick, segments: segments, canvas: canvas, duration: duration, progress: progress,
                cache: BufferRing(capacity: MotionBlur.cacheBound(settings: document.blur)))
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

    private static func makePixelBufferPool(width: Int, height: Int) throws -> CVPixelBufferPool {
        var pool: CVPixelBufferPool?
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:],
        ]
        let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        guard status == kCVReturnSuccess, let pool else {
            throw OCError(code: .studioRenderFailed, details: ["reason": "pixel-buffer-pool"])
        }
        return pool
    }

    /// Decoded source cursors for one export: screen is required,
    /// camera is best-effort (missing camera still exports).
    private static func openSources(
        revision: StudioExportRevision, document: StudioProjectDocument, copyFrames: Bool
    ) async throws -> (screen: VideoFrameCursor, camera: VideoFrameCursor?) {
        let screenURL = revision.sourceURL(name: document.source.files.screen)
        let screen = try await VideoFrameCursor(url: screenURL, copyFrames: copyFrames)
        var camera: VideoFrameCursor?
        if let name = document.source.files.camera {
            camera = try? await VideoFrameCursor(url: revision.sourceURL(name: name), copyFrames: copyFrames)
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
            screenFrame: { _ in probe.0 }, cameraFrame: { _ in probe.1 },
            backgroundAssets: revision.backgroundAssets)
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
        if let cached = tick.sources.screen.currentBuffer {
            tick.cache.insert(time: tick.sources.screen.currentTime, buffer: cached)
        }
        try tick.sources.camera?.advance(to: sourceTime)
        let pixels = try renderTickToPool(tick: tick, timeline: timeline, sourceTime: sourceTime)
        guard let pixels else {
            return timeline + tick.tick
        }
        let presentation = CMTime(seconds: timeline, preferredTimescale: 600)
        try await appendWithRetry(writer: tick.writer, pixels: pixels, at: presentation)
        let next = timeline + tick.tick
        tick.progress?(min(next / tick.duration, 1))
        return next
    }

    /// Appends one frame, waiting up to 3000ms while the writer applies
    /// backpressure instead of dropping the frame.
    private static func appendWithRetry(
        writer: MP4FileWriter, pixels: CVPixelBuffer, at presentation: CMTime
    ) async throws {
        for _ in 0..<600 {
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
}

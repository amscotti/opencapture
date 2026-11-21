import CoreGraphics
import Foundation
import OCBackground
import OCCore
import OCRecording

/// One frame's inputs to the common render graph. Frame providers are
/// closures so preview (proxy reader), export (full reader), and
/// tests (synthetic frames) share the identical graph.
public struct StudioFrameInputs: Sendable {
    /// Project decisions (zoom/blur/audio/overlays/background).
    public var document: StudioProjectDocument
    /// Timeline time in seconds.
    public var timelineTime: Double
    /// Effective journal (smoothed cursor when enabled; empty for
    /// flat imports). Times are source seconds.
    public var journal: EventJournal
    /// Screen frame at a source time (exact frame).
    public var screenFrame: @Sendable (Double) -> CGImage?
    /// Camera frame at a source time, or nil when unavailable.
    public var cameraFrame: @Sendable (Double) -> CGImage?
    /// Proxy scale for preview (1 = full resolution export).
    public var proxyScale: Double

    public init(
        document: StudioProjectDocument,
        timelineTime: Double,
        journal: EventJournal,
        screenFrame: @escaping @Sendable (Double) -> CGImage?,
        cameraFrame: @escaping @Sendable (Double) -> CGImage? = { _ in nil },
        proxyScale: Double = 1
    ) {
        self.document = document
        self.timelineTime = timelineTime
        self.journal = journal
        self.screenFrame = screenFrame
        self.cameraFrame = cameraFrame
        self.proxyScale = proxyScale
    }
}

/// The common Studio render graph (one graph for preview and export;
/// proxies change resolution, never decisions):
///
/// screen frame → overlay composite (cursor/clicks/keys/camera) →
/// cursor highlight → zoom crop/scale → background wrap → temporal
/// motion-blur average → optional proxy downscale.
///
/// Zoom applies after the overlay passes, so zooms magnify the cursor
/// and effects along with the content. Blur samples the fully
/// composited frame at sub-frame offsets and averages.
public enum StudioRenderGraph {
    /// Maximum temporal blur samples for proxy renders (bounded
    /// preview work; export renders the full count).
    public static let maxProxyBlurSamples = 2

    /// Renders one timeline frame, or nil when the source frame is
    /// unavailable or the time falls in a cut gap. Proxy scales (< 1)
    /// render at the reduced resolution (same decisions, cheaper
    /// sampling); full scale renders at source resolution.
    public static func render(_ inputs: StudioFrameInputs) -> CGImage? {
        if inputs.proxyScale < 1, inputs.proxyScale > 0 {
            return renderProxy(inputs)
        }
        return renderFull(inputs, postScale: nil)
    }

    /// Full-resolution render with an optional post downscale (used
    /// only when the caller needs an exact full-res frame sampled
    /// down, e.g. thumbnails; interactive preview uses `renderProxy`).
    public static func renderFull(_ inputs: StudioFrameInputs, postScale: Double?) -> CGImage? {
        let segments = StudioTimeMap.normalized(inputs.document.segments)
        guard
            let sourceTime = StudioTimeMap.sourceTime(at: inputs.timelineTime, segments: segments),
            let segment = segments.first(where: { sourceTime >= $0.sourceStart && sourceTime < $0.sourceEnd })
        else {
            return nil
        }
        let frameRate = max(inputs.document.source.frameRate, 1)
        let offsets = MotionBlur.sampleOffsets(
            time: inputs.timelineTime,
            segmentStart: StudioTimeMap.timelineTime(at: segment.sourceStart, segments: segments) ?? 0,
            frameInterval: 1 / frameRate,
            settings: inputs.document.blur)
        let firstSampleOffsets = offsets
        var samples: [CGImage] = []
        for offset in firstSampleOffsets {
            let sampleTimeline = inputs.timelineTime + offset
            guard
                let sampleSource = StudioTimeMap.sourceTime(at: sampleTimeline, segments: segments),
                let composed = composeForeground(
                    inputs: inputs, sourceTime: sampleSource, timelineTime: sampleTimeline)
            else {
                continue
            }
            samples.append(composed)
        }
        guard let first = samples.first else {
            return nil
        }
        let blurred = samples.count == 1 ? first : (average(frames: samples) ?? first)
        guard let wrapped = applyBackground(blurred, style: inputs.document.background.style) else {
            return nil
        }
        guard let scale = postScale, scale < 1, scale > 0 else {
            return wrapped
        }
        return downscale(wrapped, scale: scale) ?? wrapped
    }

    /// Proxy-first render: source frames downscale before the overlay
    /// passes, and every pixel-denominated decision (journal
    /// coordinates, click diameter, cursor scale, highlight, background
    /// metrics) scales with them. Normalized decisions (zoom, camera
    /// rect) pass through unchanged. Same decisions, cheaper sampling.
    /// Only the journal slice around the frame scales, so long
    /// projects stay bounded.
    static func renderProxy(_ inputs: StudioFrameInputs) -> CGImage? {
        let scale = inputs.proxyScale
        let document = proxyDocument(inputs.document, scale: scale)
        let segments = StudioTimeMap.normalized(document.segments)
        guard let sourceTime = StudioTimeMap.sourceTime(at: inputs.timelineTime, segments: segments) else {
            return nil
        }
        let slice = windowedEvents(inputs.journal.events, at: sourceTime + document.source.screenStartOutput)
            .map { event -> JournalEvent in
                var scaled = event
                if let pointX = event.x {
                    scaled.x = pointX * scale
                }
                if let pointY = event.y {
                    scaled.y = pointY * scale
                }
                if let hotspotX = event.hotspotX {
                    scaled.hotspotX = hotspotX * scale
                }
                if let hotspotY = event.hotspotY {
                    scaled.hotspotY = hotspotY * scale
                }
                return scaled
            }
        var proxy = inputs
        proxy.document = document
        proxy.journal = EventJournal(document: EventJournalDocument(events: slice))
        let screenProvider = inputs.screenFrame
        let cameraProvider = inputs.cameraFrame
        let expectedWidth =
            document.source.width > 0
            ? max(Int((Double(document.source.width) * scale).rounded()), 1) : 0
        proxy.screenFrame = { time in
            guard let frame = screenProvider(time) else { return nil }
            if expectedWidth > 0, frame.width != document.source.width,
                abs(frame.width - expectedWidth) <= 2
            {
                return frame
            }
            return downscale(frame, scale: scale)
        }
        proxy.cameraFrame = { time in
            cameraProvider(time).flatMap { downscale($0, scale: scale) }
        }
        proxy.proxyScale = 1
        return renderFull(proxy, postScale: nil)
    }

    /// Proxy-scaled decisions: pixel-denominated values scale with the
    /// downscaled frames; normalized decisions pass through unchanged.
    /// Proxy renders also cap temporal samples (bounded preview work;
    /// export always renders the full count).
    static func proxyDocument(_ document: StudioProjectDocument, scale: Double) -> StudioProjectDocument {
        var scaled = document
        scaled.blur.maxSamples = min(scaled.blur.maxSamples, StudioRenderGraph.maxProxyBlurSamples)
        var clicks = scaled.clicks.style
        clicks.diameter *= scale
        scaled.clicks.style = clicks
        scaled.cursor.scale *= scale
        if var highlight = scaled.cursor.highlight {
            highlight.radius *= scale
            highlight.lineWidth *= scale
            scaled.cursor.highlight = highlight
        }
        if var style = scaled.background.style {
            style.padding *= scale
            style.contentCornerRadius *= scale
            style.shadowRadius *= scale
            style.shadowOffsetY *= scale
            scaled.background.style = style
        }
        return scaled
    }

    /// Bounded journal slice for one frame: events within the overlay
    /// lookback plus the latest cursor/camera samples before it, so
    /// `cursor(at:)`/`camera(at:)` resolve identically. Scans back
    /// from the frame (journals append in time order); long projects
    /// never pay for their full length here.
    public static func windowedEvents(_ events: [JournalEvent], at time: Double) -> [JournalEvent] {
        // Lookback covers the key caption (2s), click animation
        // (0.3s), and any blur sub-sample offset behind the frame.
        let lookback = 2.5
        var slice: [JournalEvent] = []
        var cursorFound = false
        var cameraFound = false
        for event in events.reversed() {
            if event.outputTime > time {
                continue
            }
            if event.outputTime >= time - lookback {
                slice.append(event)
                if event.kind == .cursor {
                    cursorFound = true
                }
                if event.kind == .camera {
                    cameraFound = true
                }
                continue
            }
            if event.kind == .cursor, !cursorFound {
                slice.append(event)
                cursorFound = true
            } else if event.kind == .camera, !cameraFound {
                slice.append(event)
                cameraFound = true
            }
            if cursorFound, cameraFound {
                break
            }
        }
        return slice.reversed()
    }

    /// Single-sample composite at one source/timeline time pair.
    public static func composeSingle(inputs: StudioFrameInputs, sourceTime: Double, timelineTime: Double) -> CGImage? {
        guard let foreground = composeForeground(inputs: inputs, sourceTime: sourceTime, timelineTime: timelineTime)
        else {
            return nil
        }
        return applyBackground(foreground, style: inputs.document.background.style)
    }

    /// Foreground composite (overlays, highlight, zoom) without background wrap
    /// so motion blur never re-renders the static background layer per sample.
    static func composeForeground(
        inputs: StudioFrameInputs, sourceTime: Double, timelineTime: Double
    ) -> CGImage? {
        guard let screen = inputs.screenFrame(sourceTime) else {
            return nil
        }
        let document = inputs.document
        let overlayTime =
            sourceTime + (document.source.kind == .bundle ? document.source.screenStartOutput : 0)
        let moment = FrameMoment(journal: inputs.journal, time: overlayTime)
        let decisions = FlattenedDecisions(
            cursor: document.cursor.mode,
            cursorScale: document.cursor.scale,
            clicks: document.clicks.enabled ? document.clicks.style : nil,
            keysVisible: document.keys.visible,
            keysShortcutsOnly: document.keys.shortcutsOnly,
            camera: document.camera)
        let outputSize = CGSize(width: screen.width, height: screen.height)
        guard
            let overlaid = RecordingCompositor.composite(
                screen: screen, moment: moment,
                cameraFrame: inputs.cameraFrame(sourceTime),
                decisions: decisions, outputSize: outputSize)
        else {
            return nil
        }
        let highlighted = applyHighlight(
            overlaid, highlight: document.cursor.highlight, journal: inputs.journal, at: overlayTime)
        return applyZoom(highlighted, value: document.zoom.value(at: timelineTime))
    }

}

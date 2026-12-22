import CoreGraphics
import CoreImage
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
    /// Decoded custom background image assets referenced by `document.background`.
    public var backgroundAssets: [String: CGImage]

    public init(
        document: StudioProjectDocument,
        timelineTime: Double,
        journal: EventJournal,
        screenFrame: @escaping @Sendable (Double) -> CGImage?,
        cameraFrame: @escaping @Sendable (Double) -> CGImage? = { _ in nil },
        proxyScale: Double = 1,
        backgroundAssets: [String: CGImage] = [:]
    ) {
        self.document = document
        self.timelineTime = timelineTime
        self.journal = journal
        self.screenFrame = screenFrame
        self.cameraFrame = cameraFrame
        self.proxyScale = proxyScale
        self.backgroundAssets = backgroundAssets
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
        // Motion-blur shutter window stays in source time so playback
        // speed changes never distort physical exposure.
        let offsets = MotionBlur.sampleOffsets(
            time: sourceTime,
            segmentStart: segment.sourceStart,
            frameInterval: 1 / frameRate,
            settings: inputs.document.blur)
        let needsPostScale = postScale.map { $0 < 1 && $0 > 0 } ?? false
        if offsets.count == 1, inputs.document.background.style == nil, !needsPostScale {
            let zoom = inputs.document.zoom.value(at: inputs.timelineTime)
            if zoom.scale <= 1 {
                guard let screen = inputs.screenFrame(sourceTime) else {
                    return nil
                }
                let camera = inputs.cameraFrame(sourceTime)
                let overlayTime =
                    sourceTime
                    + (inputs.document.source.kind == .bundle ? inputs.document.source.screenStartOutput : 0)
                if !hasActiveOverlays(
                    document: inputs.document, journal: inputs.journal,
                    cameraImage: camera, at: overlayTime, timelineTime: inputs.timelineTime)
                {
                    return screen
                }
                let moment = FrameMoment(journal: inputs.journal, time: overlayTime)
                let decisions = FlattenedDecisions(
                    cursor: inputs.document.cursor.mode,
                    cursorScale: inputs.document.cursor.scale,
                    clicks: inputs.document.clicks.enabled ? inputs.document.clicks.style : nil,
                    keysVisible: inputs.document.keys.visible,
                    keysShortcutsOnly: inputs.document.keys.shortcutsOnly,
                    camera: inputs.document.camera)
                guard
                    let overlaid = RecordingCompositor.composite(
                        screen: screen, moment: moment, cameraFrame: camera,
                        decisions: decisions, outputSize: CGSize(width: screen.width, height: screen.height))
                else {
                    return nil
                }
                let highlighted = applyHighlight(
                    overlaid,
                    highlight: inputs.document.cursor.mode == .show ? inputs.document.cursor.highlight : nil,
                    journal: inputs.journal, at: overlayTime)
                return applyCallouts(highlighted, document: inputs.document, at: inputs.timelineTime)
            }
        }
        return renderFullCI(
            inputs: inputs, sourceTime: sourceTime, segments: segments, offsets: offsets, postScale: postScale)
    }

    private static func renderFullCI(
        inputs: StudioFrameInputs,
        sourceTime: Double,
        segments: [StudioSegment],
        offsets: [Double],
        postScale: Double?
    ) -> CGImage? {
        let document = inputs.document
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return autoreleasepool {
            var sampleImages: [CIImage] = []
            sampleImages.reserveCapacity(offsets.count)
            var allIdentical = true
            var contentWidth = 0
            var contentHeight = 0
            var lastSample:
                (
                    screen: CGImage, zoom: StudioZoomValue,
                    signature: OverlaySignature, image: CIImage
                )?
            for offset in offsets {
                let sampleSource = sourceTime + offset
                let sampleTimeline =
                    StudioTimeMap.timelineTime(at: sampleSource, segments: segments) ?? inputs.timelineTime
                guard let screen = inputs.screenFrame(sampleSource) else {
                    continue
                }
                if contentWidth == 0 {
                    contentWidth = screen.width
                    contentHeight = screen.height
                }
                let zoom = document.zoom.value(at: sampleTimeline)
                let camera = inputs.cameraFrame(sampleSource)
                let overlayTime =
                    sampleSource + (document.source.kind == .bundle ? document.source.screenStartOutput : 0)
                let signature = overlaySignature(
                    document: document, journal: inputs.journal,
                    cameraImage: camera, at: overlayTime, timelineTime: sampleTimeline)
                if let last = lastSample, let signature,
                    last.screen === screen, last.zoom == zoom, last.signature == signature
                {
                    sampleImages.append(last.image)
                    continue
                }
                if !sampleImages.isEmpty {
                    allIdentical = false
                }
                let extent = CGRect(x: 0, y: 0, width: screen.width, height: screen.height)
                var current = CIImage(cgImage: screen)
                if signature != .empty {
                    let moment = FrameMoment(journal: inputs.journal, time: overlayTime)
                    let decisions = FlattenedDecisions(
                        cursor: document.cursor.mode,
                        cursorScale: document.cursor.scale,
                        clicks: document.clicks.enabled ? document.clicks.style : nil,
                        keysVisible: document.keys.visible,
                        keysShortcutsOnly: document.keys.shortcutsOnly,
                        camera: document.camera)
                    var overlayCG = RecordingCompositor.compositeOverlays(
                        moment: moment, cameraFrame: camera,
                        decisions: decisions, outputSize: extent.size)
                    if document.cursor.mode == .show, let highlight = document.cursor.highlight,
                        let existing = overlayCG
                    {
                        overlayCG = applyHighlight(
                            existing, highlight: highlight,
                            journal: inputs.journal, at: overlayTime)
                    }
                    overlayCG = applyCallouts(
                        overlayCG, document: document, at: sampleTimeline, size: extent.size)
                    if let overlayCG {
                        current = CIImage(cgImage: overlayCG).composited(over: current)
                    }
                }
                let zoomed = applyZoomCI(current, value: zoom, extent: extent)
                sampleImages.append(zoomed)
                if let signature {
                    lastSample = (screen: screen, zoom: zoom, signature: signature, image: zoomed)
                } else {
                    allIdentical = false
                }
            }
            guard let firstSample = sampleImages.first else {
                return nil
            }
            guard let averaged = allIdentical ? firstSample : averageCI(sampleImages) else {
                return nil
            }
            let wrapped: (image: CIImage, size: (Int, Int))
            if let style = document.background.style {
                if let applied = applyBackgroundCI(
                    averaged, contentWidth: contentWidth, contentHeight: contentHeight,
                    style: style, assets: inputs.backgroundAssets)
                {
                    wrapped = applied
                } else {
                    wrapped = (averaged, (contentWidth, contentHeight))
                }
            } else {
                wrapped = (averaged, (contentWidth, contentHeight))
            }
            let finalImage: CIImage
            let outputWidth: Int
            let outputHeight: Int
            if let scale = postScale, scale < 1, scale > 0 {
                outputWidth = max(Int((Double(wrapped.size.0) * scale).rounded()), 1)
                outputHeight = max(Int((Double(wrapped.size.1) * scale).rounded()), 1)
                finalImage = wrapped.image.transformed(
                    by: CGAffineTransform(
                        scaleX: CGFloat(outputWidth) / CGFloat(max(wrapped.size.0, 1)),
                        y: CGFloat(outputHeight) / CGFloat(max(wrapped.size.1, 1))))
            } else {
                outputWidth = wrapped.size.0
                outputHeight = wrapped.size.1
                finalImage = wrapped.image
            }
            let bounds = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
            return StudioRenderer.gpuContext.createCGImage(
                finalImage, from: bounds, format: .RGBA8, colorSpace: srgb)
        }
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
        let screenCache = ScaledFrameCache()
        let cameraCache = ScaledFrameCache()
        proxy.screenFrame = { time in
            guard let frame = screenProvider(time) else { return nil }
            if expectedWidth > 0, frame.width != document.source.width,
                abs(frame.width - expectedWidth) <= 2
            {
                return frame
            }
            return screenCache.scaled(frame, scale: scale)
        }
        proxy.cameraFrame = { time in
            cameraProvider(time).flatMap { cameraCache.scaled($0, scale: scale) }
        }
        proxy.proxyScale = 1
        return renderFull(proxy, postScale: nil)
    }

    private final class ScaledFrameCache: @unchecked Sendable {
        private let lock = NSLock()
        private var last: (source: CGImage, scaled: CGImage)?

        func scaled(_ frame: CGImage, scale: Double) -> CGImage? {
            if let hit = lock.withLock({ () -> CGImage? in
                guard let last, last.source === frame else { return nil }
                return last.scaled
            }) {
                return hit
            }
            guard let downscaled = StudioRenderGraph.downscale(frame, scale: scale) else {
                return nil
            }
            lock.withLock {
                last = (source: frame, scaled: downscaled)
            }
            return downscaled
        }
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
        if !scaled.callouts.isEmpty {
            scaled.callouts = scaled.callouts.map { callout in
                var copy = callout
                copy.fontSize = max(callout.fontSize * scale, 1)
                copy.strokeWidth = max(callout.strokeWidth * scale, 0.5)
                copy.cornerRadius = max(callout.cornerRadius * scale, 0)
                return copy
            }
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
        return applyBackground(
            foreground, style: inputs.document.background.style, assets: inputs.backgroundAssets)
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
            overlaid,
            highlight: document.cursor.mode == .show ? document.cursor.highlight : nil,
            journal: inputs.journal, at: overlayTime)
        let annotated = applyCallouts(highlighted, document: document, at: timelineTime)
        return applyZoom(annotated, value: document.zoom.value(at: timelineTime))
    }

}

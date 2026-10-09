import CoreGraphics
import Foundation
import OCCore

/// The capture facade: area/display/window screenshots plus the shared
/// normalization pipeline (single-output color, SDR tone mapping,
/// Retina policy, cursor compositing). Full-display captures and frozen
/// crops flow through the same assembly so outputs agree pixel for pixel.
public actor CaptureService {
    private let gateway: any SCKGateway

    public init(gateway: any SCKGateway) {
        self.gateway = gateway
    }

    public func shareableContent() async throws -> ShareableContentSnapshot {
        try await gateway.shareableContent()
    }

    // MARK: - Area

    public func captureArea(_ request: AreaCaptureRequest) async throws -> CaptureResult {
        try Task.checkCancellation()
        var sources: [CapturedSource] = []
        for display in try touchedDisplays(request) {
            let shareable = try await shareableDisplay(matching: display)
            let image = try await gateway.captureDisplay(shareable, excludingWindowIDs: request.excludingWindowIDs)
            try Task.checkCancellation()
            sources.append(
                CapturedSource(
                    origin: .display(displayID: display.displayID),
                    image: image,
                    capturedAt: CFAbsoluteTimeGetCurrent(),
                    coveragePoints: display.framePoints,
                    scale: display.scale))
        }
        return try assembleArea(kind: .area, sources: sources, selection: request.selection, options: request.options)
    }

    /// Crops an area from stored frozen frames (CAP-08). The sources
    /// carry their own provenance; missing coverage is a clean failure,
    /// never a silent recapture.
    public func frozenArea(sources: [CapturedSource], selection: SpanningSelection, options: CaptureOptions) throws
        -> CaptureResult
    {
        try assembleArea(kind: .area, sources: sources, selection: selection, options: options)
    }

    /// Raw display grab for frozen frames: no normalization. The final
    /// assembly applies tone mapping, color policy, Retina scaling, and
    /// the cursor exactly once.
    public func grabDisplayRaw(display: OCDisplayFrame, excludingWindowIDs: [UInt32]) async throws -> CapturedSource {
        try Task.checkCancellation()
        let shareable = try await shareableDisplay(matching: display)
        let image = try await gateway.captureDisplay(shareable, excludingWindowIDs: excludingWindowIDs)
        try Task.checkCancellation()
        return CapturedSource(
            origin: .display(displayID: display.displayID),
            image: image,
            capturedAt: CFAbsoluteTimeGetCurrent(),
            coveragePoints: display.framePoints,
            scale: display.scale)
    }

    /// Assembles a display capture from one stored frozen frame (CAP-08).
    public func frozenDisplay(
        source: CapturedSource, options: CaptureOptions, notchStripPoints: CGFloat = 0
    ) throws -> CaptureResult {
        try assembleSingle(
            kind: .display, source: croppedDisplaySource(source, stripPoints: notchStripPoints), options: options)
    }

    // MARK: - Display

    public func captureDisplay(_ request: DisplayCaptureRequest) async throws -> CaptureResult {
        try Task.checkCancellation()
        let shareable = try await shareableDisplay(matching: request.display)
        let image = try await gateway.captureDisplay(shareable, excludingWindowIDs: request.excludingWindowIDs)
        try Task.checkCancellation()
        let source = CapturedSource(
            origin: .display(displayID: request.display.displayID),
            image: image,
            capturedAt: CFAbsoluteTimeGetCurrent(),
            coveragePoints: request.display.framePoints,
            scale: request.display.scale)
        let cropped = croppedDisplaySource(source, stripPoints: request.cropNotch ? request.notchStripPoints : 0)
        return try assembleSingle(kind: .display, source: cropped, options: request.options)
    }

    // MARK: - Window

    public func captureWindow(_ request: WindowCaptureRequest, window: ShareableWindow) async throws -> CaptureResult {
        try Task.checkCancellation()
        guard request.windowID == window.windowID else {
            throw OCError(code: .captureTargetGone, details: ["window": String(request.windowID)])
        }
        let factor = CGFloat(request.scale.pixelsPerPoint)
        let pixelSize = CGSize(
            width: (window.frameQuartzPoints.width * factor).rounded(.up),
            height: (window.frameQuartzPoints.height * factor).rounded(.up))
        let image = try await gateway.captureWindow(window, pixelSize: pixelSize)
        try Task.checkCancellation()
        let source = CapturedSource(
            origin: .window(windowID: window.windowID),
            image: image,
            capturedAt: CFAbsoluteTimeGetCurrent(),
            coveragePoints: window.frameQuartzPoints,
            scale: request.scale)
        return try assembleSingle(kind: .window, source: source, options: request.options)
    }

    // MARK: - Assembly

    private func touchedDisplays(_ request: AreaCaptureRequest) throws -> [OCDisplayFrame] {
        let wanted = Set(request.selection.displayIDs)
        let touched = request.displays.filter { wanted.contains($0.displayID) }
        if let missing = wanted.subtracting(touched.map(\.displayID)).first {
            throw OCError(code: .captureTargetGone, details: ["display": String(missing)])
        }
        return touched
    }

    private func shareableDisplay(matching display: OCDisplayFrame) async throws -> ShareableDisplay {
        let snapshot = try await gateway.shareableContent()
        guard let match = snapshot.displays.first(where: { $0.displayID == display.displayID }) else {
            throw OCError(code: .captureTargetGone, details: ["display": String(display.displayID)])
        }
        return match
    }

    private func assembleArea(
        kind: CaptureKind,
        sources: [CapturedSource],
        selection: SpanningSelection,
        options: CaptureOptions
    ) throws -> CaptureResult {
        let covered = Set(
            sources.compactMap { source -> UInt32? in
                if case .display(let id) = source.origin { return id }
                return nil
            })
        if let missing = Set(selection.displayIDs).subtracting(covered).first {
            throw OCError(code: .captureTargetGone, details: ["display": String(missing)])
        }
        let stitchSources = sources.map {
            StitchSource(image: $0.image, frameQuartzPoints: $0.coveragePoints, scale: $0.scale)
        }
        guard let stitched = AreaStitch.stitch(sources: stitchSources, selection: selection) else {
            throw OCError(code: .captureFailed, recovery: .retry, details: ["stage": "stitch"])
        }
        return try finish(
            FinishRequest(
                kind: kind, image: stitched, scale: selection.outputScale,
                originQuartzPoints: selection.rectPoints.origin,
                sources: sources, options: options))
    }

    private func assembleSingle(kind: CaptureKind, source: CapturedSource, options: CaptureOptions) throws
        -> CaptureResult
    {
        try finish(
            FinishRequest(
                kind: kind, image: source.image, scale: source.scale,
                originQuartzPoints: source.coveragePoints.origin,
                sources: [source], options: options))
    }

    private func finish(_ request: FinishRequest) throws -> CaptureResult {
        try Task.checkCancellation()
        var pixels = CaptureColor.tonemapToSDR(request.image)
        pixels = CaptureColor.applyPolicy(pixels, policy: request.options.color)
        var downscaled = false
        var finalScale = request.scale
        if request.options.retina == .scaled1x, request.scale.pixelsPerPoint > 1 {
            pixels = CaptureColor.downscaleTo1x(pixels, sourceScale: request.scale)
            downscaled = true
            finalScale = OCScale(pixelsPerPoint: 1)
        }
        let cursor = applyCursor(pixels: pixels, scale: finalScale, request: request)
        try Task.checkCancellation()
        return CaptureResult(
            kind: request.kind, image: cursor.image, scale: finalScale,
            profile: OCColorPolicy.classify(cursor.image.colorSpace),
            cursorApplied: cursor.applied, downscaledTo1x: downscaled, sources: request.sources)
    }

    /// Cropped pixels carry their actual desktop coverage, so cursor
    /// coordinates and frozen/live provenance describe the same region.
    private func croppedDisplaySource(_ source: CapturedSource, stripPoints: CGFloat) -> CapturedSource {
        let image = NotchPolicy.cropTopStrip(source.image, stripPoints: stripPoints, scale: source.scale.pixelsPerPoint)
        let removed = CGFloat(source.image.height - image.height) / source.scale.pixelsPerPoint
        let coverage = CGRect(
            x: source.coveragePoints.minX, y: source.coveragePoints.minY + removed,
            width: source.coveragePoints.width, height: source.coveragePoints.height - removed)
        return CapturedSource(
            origin: source.origin, image: image, capturedAt: source.capturedAt,
            coveragePoints: coverage, scale: source.scale)
    }

    private func applyCursor(pixels: CGImage, scale: OCScale, request: FinishRequest) -> (image: CGImage, applied: Bool)
    {
        guard request.options.cursor == .include, let stamp = request.options.cursorStamp else {
            return (pixels, false)
        }
        return CaptureColor.compositeCursor(
            base: pixels, stamp: stamp, outputScale: scale, outputOriginQuartzPoints: request.originQuartzPoints)
    }
}

/// Normalization input for one assembled capture.
private struct FinishRequest {
    let kind: CaptureKind
    let image: CGImage
    let scale: OCScale
    let originQuartzPoints: CGPoint
    let sources: [CapturedSource]
    let options: CaptureOptions
}
